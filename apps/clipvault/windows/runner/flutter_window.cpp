#include "flutter_window.h"

#include <flutter/standard_method_codec.h>

#include <cstdint>
#include <cstring>
#include <optional>
#include <utility>
#include <vector>
#include <variant>

#include "flutter/generated_plugin_registrant.h"

namespace {
constexpr int kQuickHotkey = 1;
constexpr SIZE_T kMaxPngBytes = 4 * 1024 * 1024;
using PictureResult = flutter::MethodResult<flutter::EncodableValue>;

// The registered PNG format carries an encoded stream, not a bitmap handle.
void ReadPicture(UINT format, PictureResult* result) {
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
                 PictureResult* result) {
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

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::SetWatching(HWND window, bool enable) {
  if (enable == watching_) {
    return true;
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
  }
  if (message == WM_CLIPBOARDUPDATE && watching_ && channel_) {
    channel_->InvokeMethod("changed", nullptr);
    return 0;
  }
  if (message == WM_HOTKEY && wparam == kQuickHotkey && hotkey_ && channel_) {
    ShowWindow(hwnd, IsIconic(hwnd) ? SW_RESTORE : SW_SHOW);
    SetForegroundWindow(hwnd);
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
