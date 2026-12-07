#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>
#include <string>

#include "win32_window.h"

// A window that hosts a Flutter view, a tray icon, and hide-on-close.
class FlutterWindow : public Win32Window {
 public:
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

  void Present();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void RegisterDesktopChannel();
  void AddTray();
  void RemoveTray();
  void QuitApp();
  void ShowTrayMenu();
  std::wstring MenuArg(const flutter::EncodableValue* args, const char* key,
                       const wchar_t* fallback);

  flutter::DartProject project_;
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      desktop_channel_;
  bool hide_on_close_ = false;
  bool tray_ok_ = false;
  HWND tray_hwnd_ = nullptr;
  std::wstring open_label_ = L"Open";
  std::wstring quit_label_ = L"Quit";
  UINT present_message_ = 0;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
