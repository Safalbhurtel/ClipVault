#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>

#include "win32_window.h"

// Hosts a Flutter view and the optional ClipVault notifications.
class FlutterWindow : public Win32Window {
 public:
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  bool SetWatching(HWND window, bool enable);
  bool SetHotkey(HWND window, bool enable);
  bool SetTray(HWND window, bool enable);

  struct OcrRequest;
  void StartOcr(
      const flutter::EncodableValue* argument,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void FinishOcr(HWND window, bool shutting_down);

  flutter::DartProject project_;
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> picture_channel_;
  bool watching_ = false;
  bool hotkey_ = false;
  UINT exclude_format_ = 0;
  bool tray_ = false;
  UINT taskbar_created_ = 0;
  std::unique_ptr<OcrRequest> ocr_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
