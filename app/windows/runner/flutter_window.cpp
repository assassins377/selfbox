#include "flutter_window.h"

#include <cstring>
#include <flutter/standard_method_codec.h>
#include <optional>
#include <shellapi.h>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"
#include "utils.h"

namespace {
constexpr UINT kTrayCallback = WM_APP + 1;
constexpr UINT kTrayOpen = 1;
constexpr UINT kTrayQuit = 2;
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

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
  RegisterDesktopChannel();
  AddTray();
  present_message_ = RegisterWindowMessageW(kPresentMessageName);

  flutter_controller_->engine()->SetNextFrameCallback([&]() { this->Show(); });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (desktop_channel_) {
    desktop_channel_->SetMethodCallHandler(nullptr);
  }
  RemoveTray();
  desktop_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::Present() {
  HWND hwnd = GetHandle();
  if (!hwnd) {
    return;
  }
  ShowWindow(hwnd, SW_SHOW);
  ShowWindow(hwnd, SW_RESTORE);
  SetForegroundWindow(hwnd);
}

void FlutterWindow::QuitApp() {
  hide_on_close_ = false;
  HWND hwnd = GetHandle();
  if (hwnd) {
    PostMessage(hwnd, WM_CLOSE, 0, 0);
  }
}

void FlutterWindow::AddTray() {
  HWND hwnd = GetHandle();
  if (!hwnd) {
    return;
  }
  NOTIFYICONDATAW nid{};
  nid.cbSize = sizeof(nid);
  nid.hWnd = hwnd;
  nid.uID = 1;
  nid.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  nid.uCallbackMessage = kTrayCallback;
  nid.hIcon = LoadIcon(GetModuleHandle(nullptr), MAKEINTRESOURCE(IDI_APP_ICON));
  wcsncpy(nid.szTip, L"selfbox", ARRAYSIZE(nid.szTip) - 1);
  tray_ok_ = Shell_NotifyIconW(NIM_ADD, &nid) == TRUE;
  if (tray_ok_) {
    tray_hwnd_ = hwnd;
  }
}

void FlutterWindow::RemoveTray() {
  if (!tray_ok_) {
    return;
  }
  NOTIFYICONDATAW nid{};
  nid.cbSize = sizeof(nid);
  nid.hWnd = tray_hwnd_;
  nid.uID = 1;
  Shell_NotifyIconW(NIM_DELETE, &nid);
  tray_ok_ = false;
  tray_hwnd_ = nullptr;
}

void FlutterWindow::ShowTrayMenu() {
  HWND hwnd = GetHandle();
  if (!hwnd) {
    return;
  }
  POINT pt;
  GetCursorPos(&pt);
  HMENU menu = CreatePopupMenu();
  AppendMenuW(menu, MF_STRING, kTrayOpen, open_label_.c_str());
  AppendMenuW(menu, MF_STRING, kTrayQuit, quit_label_.c_str());
  SetForegroundWindow(hwnd);
  TrackPopupMenu(menu, TPM_RIGHTBUTTON, pt.x, pt.y, 0, hwnd, nullptr);
  PostMessage(hwnd, WM_NULL, 0, 0);
  DestroyMenu(menu);
}

std::wstring FlutterWindow::MenuArg(const flutter::EncodableValue* args,
                                    const char* key,
                                    const wchar_t* fallback) {
  const auto* map = args ? std::get_if<flutter::EncodableMap>(args) : nullptr;
  if (!map) {
    return fallback;
  }
  auto it = map->find(flutter::EncodableValue(std::string(key)));
  if (it == map->end()) {
    return fallback;
  }
  const auto* s = std::get_if<std::string>(&it->second);
  if (!s || s->empty()) {
    return fallback;
  }
  std::wstring wide = Utf16FromUtf8(*s);
  return wide.empty() ? std::wstring(fallback) : wide;
}

void FlutterWindow::RegisterDesktopChannel() {
  auto* messenger = flutter_controller_->engine()->messenger();
  desktop_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "selfbox/desktop",
          &flutter::StandardMethodCodec::GetInstance());
  desktop_channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        const auto& method = call.method_name();
        if (method == "hideOnClose") {
          bool want = false;
          if (const auto* b = std::get_if<bool>(call.arguments())) {
            want = *b;
          }
          if (want && !tray_ok_) {
            want = false;
          }
          hide_on_close_ = want;
          result->Success(flutter::EncodableValue(hide_on_close_));
        } else if (method == "setMenu") {
          open_label_ = MenuArg(call.arguments(), "open", L"Open");
          quit_label_ = MenuArg(call.arguments(), "quit", L"Quit");
          result->Success();
        } else if (method == "show") {
          Present();
          result->Success();
        } else if (method == "quit") {
          result->Success();
          hide_on_close_ = false;
          HWND hwnd = GetHandle();
          if (hwnd) {
            PostMessage(hwnd, WM_CLOSE, 0, 0);
          }
        } else {
          result->NotImplemented();
        }
      });
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == WM_CLOSE && hide_on_close_ && tray_ok_) {
    ShowWindow(hwnd, SW_HIDE);
    return 0;
  }
  if (present_message_ != 0 && message == present_message_) {
    Present();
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
    case kTrayCallback:
      switch (LOWORD(lparam)) {
        case WM_LBUTTONUP:
        case WM_LBUTTONDBLCLK:
          Present();
          return 0;
        case WM_RBUTTONUP:
        case WM_CONTEXTMENU:
          ShowTrayMenu();
          return 0;
      }
      break;
    case WM_COMMAND:
      switch (LOWORD(wparam)) {
        case kTrayOpen:
          Present();
          return 0;
        case kTrayQuit:
          QuitApp();
          return 0;
      }
      break;
    case WM_FONTCHANGE:
      if (flutter_controller_) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
