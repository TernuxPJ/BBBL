#include "flutter_window.h"
#include <shellapi.h>
#include <optional>
#include <string>
#include <vector>
#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project) : project_(project) {}
FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) return false;
  RECT frame = GetClientArea();
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  if (!flutter_controller_->engine() || !flutter_controller_->view()) return false;
  RegisterPlugins(flutter_controller_->engine());
  native_overlay_ = std::make_unique<BbblNativeOverlay>(
      flutter_controller_->engine()->messenger());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  // Enable native Win32 Drag & Drop (images & files from Explorer/Desktop)
  DragAcceptFiles(GetHandle(), TRUE);
  ChangeWindowMessageFilterEx(GetHandle(), WM_DROPFILES, MSGFLT_ALLOW, nullptr);
  ChangeWindowMessageFilterEx(GetHandle(), 0x0049, MSGFLT_ALLOW, nullptr);
  flutter_controller_->engine()->SetNextFrameCallback([&]() { this->Show(); });
  flutter_controller_->ForceRedraw();
  return true;
}

void FlutterWindow::OnDestroy() {
  native_overlay_.reset();
  if (flutter_controller_) flutter_controller_ = nullptr;
  Win32Window::OnDestroy();
}

LRESULT FlutterWindow::MessageHandler(HWND hwnd, UINT const message, WPARAM const wparam, LPARAM const lparam) noexcept {
  if (message == WM_DROPFILES) {
    HDROP hdrop = reinterpret_cast<HDROP>(wparam);
    UINT count = DragQueryFileW(hdrop, 0xFFFFFFFF, nullptr, 0);
    std::vector<std::string> paths;
    paths.reserve(count);
    for (UINT i = 0; i < count; ++i) {
      UINT len = DragQueryFileW(hdrop, i, nullptr, 0);
      if (len > 0) {
        std::wstring wpath(len + 1, L'\0');
        if (DragQueryFileW(hdrop, i, &wpath[0], len + 1) > 0) {
          wpath.resize(len);
          int utf8_len = WideCharToMultiByte(
              CP_UTF8, 0, wpath.c_str(), static_cast<int>(wpath.size()),
              nullptr, 0, nullptr, nullptr);
          if (utf8_len > 0) {
            std::string u8(static_cast<size_t>(utf8_len), '\0');
            WideCharToMultiByte(
                CP_UTF8, 0, wpath.c_str(), static_cast<int>(wpath.size()),
                &u8[0], utf8_len, nullptr, nullptr);
            paths.push_back(std::move(u8));
          }
        }
      }
    }
    DragFinish(hdrop);
    if (native_overlay_ && !paths.empty()) {
      native_overlay_->NotifyFilesDropped(paths);
    }
    return 0;
  }

  if (flutter_controller_) {
    std::optional<LRESULT> result = flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam, lparam);
    if (result) return *result;
  }
  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }
  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
