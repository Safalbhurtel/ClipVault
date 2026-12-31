#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include <chrono>
#include <cstdint>
#include <cstring>
#include <future>
#include <optional>
#include <thread>
#include <utility>
#include <variant>
#include <vector>

#include "flutter/generated_plugin_registrant.h"
#include "png_ocr.h"
#include "resource.h"

namespace {
constexpr int kQuickHotkey = 1;
constexpr UINT kTrayMessage = WM_APP + 0x431;
constexpr UINT kTrayIcon = 1;
constexpr UINT_PTR kOcrTimer = 0x4356;

void ShowClipVault(HWND window) {
  ShowWindow(window, IsIconic(window) ? SW_RESTORE : SW_SHOW);
  SetForegroundWindow(window);
}

bool UpdateTrayIcon(HWND window, bool add) {
  NOTIFYICONDATAW icon{};
  icon.cbSize = sizeof(icon);
  icon.hWnd = window;
  icon.uID = kTrayIcon;
  if (!add) {
    return Shell_NotifyIconW(NIM_DELETE, &icon) != FALSE;
  }
  icon.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  icon.uCallbackMessage = kTrayMessage;
  icon.hIcon =
      LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  wcscpy_s(icon.szTip, L"ClipVault");
  return icon.hIcon && (Shell_NotifyIconW(NIM_ADD, &icon) ||
                        Shell_NotifyIconW(NIM_MODIFY, &icon));
}

void ShowTrayMenu(HWND window) {
  constexpr UINT kShow = 1;
  constexpr UINT kQuit = 2;
  POINT point{};
  if (!GetCursorPos(&point)) {
    return;
  }
  HMENU menu = CreatePopupMenu();
  if (!menu) {
    return;
  }
  AppendMenuW(menu, MF_STRING, kShow, L"&Show ClipVault");
  AppendMenuW(menu, MF_STRING, kQuit, L"&Quit");
  SetForegroundWindow(window);
  const auto command = TrackPopupMenu(
      menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON,
      point.x, point.y, 0, window, nullptr);
  DestroyMenu(menu);
  // Let the shell dismiss the menu before showing it again.
  PostMessageW(window, WM_NULL, 0, 0);
  if (command == kShow) {
    ShowClipVault(window);
  } else if (command == kQuit) {
    PostMessageW(window, WM_CLOSE, 0, 0);
  }
}

constexpr SIZE_T kMaxPngBytes = 4 * 1024 * 1024;
using NativeResult = flutter::MethodResult<flutter::EncodableValue>;

// The registered PNG format carries an encoded stream, not a bitmap handle.
void ReadPicture(UINT format, NativeResult* result) {
  if (!IsClipboardFormatAvailable(format)) {
    result->Success();
    return;
  }
  const auto memory = GetClipboardData(format);
  const SIZE_T size = memory ? GlobalSize(memory) : 0;
  if (size > kMaxPngBytes) {
    result->Error("too_large", "PNG exceeds 4 MiB.");
    return;
  }
  const auto* bytes = size ? static_cast<const uint8_t*>(GlobalLock(memory))
                           : nullptr;
  if (!bytes) {
    result->Error("read", "Cannot read PNG.");
    return;
  }
  std::vector<uint8_t> png(bytes, bytes + size);
  GlobalUnlock(memory);
  result->Success(flutter::EncodableValue(std::move(png)));
}

bool WritePicture(UINT format, const std::vector<uint8_t>& png) {
  if (png.empty() || png.size() > kMaxPngBytes) {
    return false;
  }
  // Ask Windows not to include this entry in clipboard history or cloud sync.
  const UINT exclude = RegisterClipboardFormatW(
      L"ExcludeClipboardContentFromMonitorProcessing");
  if (!exclude) {
    return false;
  }
  const auto memory = GlobalAlloc(GHND, png.size());
  void* bytes = memory ? GlobalLock(memory) : nullptr;
  if (!bytes) {
    if (memory) {
      GlobalFree(memory);
    }
    return false;
  }
  std::memcpy(bytes, png.data(), png.size());
  GlobalUnlock(memory);
  const auto marker = GlobalAlloc(GHND, sizeof(DWORD));
  // Each successful SetClipboardData transfers ownership of its own block.
  if (!marker || !EmptyClipboard() || !SetClipboardData(exclude, marker)) {
    if (marker) {
      GlobalFree(marker);
    }
    GlobalFree(memory);
    return false;
  }
  if (!SetClipboardData(format, memory)) {
    GlobalFree(memory);
    return false;
  }
  return true;
}

void PictureCall(HWND window,
                 const flutter::MethodCall<flutter::EncodableValue>& call,
                 NativeResult* result) {
  if (call.method_name() != "read" && call.method_name() != "write") {
    result->NotImplemented();
    return;
  }
  const UINT format = RegisterClipboardFormatW(L"PNG");
  if (!window || !format || !OpenClipboard(window)) {
    result->Error("unavailable", "Cannot open clipboard.");
    return;
  }
  if (call.method_name() == "read") {
    ReadPicture(format, result);
  } else {
    const auto* png = std::get_if<std::vector<uint8_t>>(call.arguments());
    if (png && WritePicture(format, *png)) {
      result->Success();
    } else {
      result->Error("write", "Cannot copy PNG.");
    }
  }
  CloseClipboard();
}
}  // namespace

// Only the platform thread owns the Flutter reply. A packaged_task future
// (unlike std::async) can be dropped on close without waiting on WinRT.
struct FlutterWindow::OcrRequest {
  std::unique_ptr<NativeResult> result;
  std::future<png_ocr::Response> response;
};

void FlutterWindow::StartOcr(const flutter::EncodableValue* argument,
                             std::unique_ptr<NativeResult> result) {
  const auto* png = std::get_if<std::vector<uint8_t>>(argument);
  if (!png || png->empty()) {
    result->Error("invalid_png", "Expected PNG bytes.");
    return;
  }
  if (png->size() > kMaxPngBytes) {
    result->Error("too_large", "PNG exceeds 4 MiB.");
    return;
  }
  if (ocr_) {
    result->Error("busy", "OCR is already running.");
    return;
  }
  HWND window = GetHandle();
  if (!window || !SetTimer(window, kOcrTimer, 30, nullptr)) {
    result->Error("ocr_failed", "Cannot start OCR.");
    return;
  }
  try {
    auto request = std::make_unique<OcrRequest>();
    std::packaged_task<png_ocr::Response(const std::vector<uint8_t>&)> task(
        png_ocr::Recognize);
    request->response = task.get_future();
    std::thread(std::move(task), *png).detach();
    request->result = std::move(result);
    ocr_ = std::move(request);
  } catch (...) {
    KillTimer(window, kOcrTimer);
    result->Error("ocr_failed", "Cannot start OCR.");
  }
}

void FlutterWindow::FinishOcr(HWND window, bool shutting_down) {
  if (!ocr_ || (!shutting_down &&
                ocr_->response.wait_for(std::chrono::seconds(0)) !=
                    std::future_status::ready)) {
    return;
  }
  KillTimer(window, kOcrTimer);
  auto request = std::move(ocr_);
  if (shutting_down) {
    request->result->Error("ocr_failed", "Window closed.");
    return;
  }
  png_ocr::Response response{};
  try {
    response = request->response.get();
  } catch (...) {
    request->result->Error("ocr_failed", "Windows OCR failed.");
    return;
  }
  if (response.code) {
    request->result->Error(response.code, response.message);
  } else {
    request->result->Success(flutter::EncodableValue(std::move(response.text)));
  }
}

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::SetWatching(HWND window, bool enable) {
  if (enable == watching_) {
    return true;
  }
  if (enable) {
    exclude_format_ = RegisterClipboardFormatW(
        L"ExcludeClipboardContentFromMonitorProcessing");
    if (!exclude_format_) {
      return false;
    }
  }
  if (enable ? AddClipboardFormatListener(window)
             : RemoveClipboardFormatListener(window)) {
    watching_ = enable;
    return true;
  }
  return false;
}

bool FlutterWindow::SetHotkey(HWND window, bool enable) {
  if (enable == hotkey_) {
    return true;
  }
  if (enable ? RegisterHotKey(window, kQuickHotkey,
                              MOD_CONTROL | MOD_ALT | MOD_NOREPEAT, 'V')
             : UnregisterHotKey(window, kQuickHotkey)) {
    hotkey_ = enable;
    return true;
  }
  return false;
}

bool FlutterWindow::SetTray(HWND window, bool enable) {
  if (enable == tray_) {
    return true;
  }
  if (enable) {
    taskbar_created_ = RegisterWindowMessageW(L"TaskbarCreated");
    tray_ = taskbar_created_ && UpdateTrayIcon(window, true);
    return tray_;
  }
  tray_ = false;
  if (!IsWindowVisible(window)) {
    ShowClipVault(window);
  }
  return UpdateTrayIcon(window, false);
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "clipvault/native",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    const bool* enable = std::get_if<bool>(call.arguments());
    if (call.method_name() == "watch") {
      result->Success(flutter::EncodableValue(
          enable && SetWatching(GetHandle(), *enable)));
    } else if (call.method_name() == "tray") {
      result->Success(flutter::EncodableValue(
          enable && SetTray(GetHandle(), *enable)));
    } else if (call.method_name() == "ocr") {
      StartOcr(call.arguments(), std::move(result));
    } else if (call.method_name() == "hotkey") {
      result->Success(flutter::EncodableValue(
          enable && SetHotkey(GetHandle(), *enable)));
    } else {
      result->NotImplemented();
    }
  });

  picture_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "clipvault/picture",
          &flutter::StandardMethodCodec::GetInstance());
  picture_channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    PictureCall(GetHandle(), call, result.get());
  });

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (picture_channel_) {
    picture_channel_->SetMethodCallHandler(nullptr);
    picture_channel_.reset();
  }
  if (channel_) {
    channel_->SetMethodCallHandler(nullptr);
    channel_.reset();
  }
  flutter_controller_.reset();
  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // The base class clears its HWND before calling OnDestroy.
  if (message == WM_DESTROY) {
    SetWatching(hwnd, false);
    SetHotkey(hwnd, false);
    if (tray_) {
      tray_ = false;
      UpdateTrayIcon(hwnd, false);
    }
    FinishOcr(hwnd, true);
  }
  if (message == WM_TIMER && wparam == kOcrTimer) {
    FinishOcr(hwnd, false);
    return 0;
  }
  if (tray_ && message == taskbar_created_) {
    // Explorer restarted. Never strand a hidden window without an icon.
    if (!UpdateTrayIcon(hwnd, true)) {
      tray_ = false;
      if (!IsWindowVisible(hwnd)) {
        ShowClipVault(hwnd);
      }
    }
    return 0;
  }
  if (tray_ && message == kTrayMessage && wparam == kTrayIcon) {
    if (lparam == WM_LBUTTONUP || lparam == NIN_SELECT ||
        lparam == NIN_KEYSELECT) {
      ShowClipVault(hwnd);
    } else if (lparam == WM_RBUTTONUP || lparam == WM_CONTEXTMENU) {
      ShowTrayMenu(hwnd);
    }
    return 0;
  }
  if (tray_ && message == WM_SIZE && wparam == SIZE_MINIMIZED) {
    ShowWindow(hwnd, SW_HIDE);
  }
  if (message == WM_CLIPBOARDUPDATE && watching_ && channel_) {
    // Format presence only; never open or read the clipboard from the watcher.
    if (!IsClipboardFormatAvailable(exclude_format_)) {
      channel_->InvokeMethod("changed", nullptr);
    }
    return 0;
  }
  if (message == WM_HOTKEY && wparam == kQuickHotkey && hotkey_ && channel_) {
    ShowClipVault(hwnd);
    channel_->InvokeMethod("quick", nullptr);
    return 0;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
