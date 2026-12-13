#ifndef RUNNER_BBBL_NATIVE_OVERLAY_H_
#define RUNNER_BBBL_NATIVE_OVERLAY_H_

#include <windows.h>
#include <algorithm>
namespace Gdiplus {
using std::min;
using std::max;
}
#include <gdiplus.h>
#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <memory>
#include <string>
#include <vector>

/// Independent native Win32 floating windows for:
/// 1) OryvexVPN-style taskbar system tray popover (never touches or closes main BBBL window)
/// 2) Telegram Desktop-style bottom-right floating notification (works even when BBBL is minimized/in tray)
class BbblNativeOverlay {
 public:
  explicit BbblNativeOverlay(flutter::BinaryMessenger* messenger);
  ~BbblNativeOverlay();

  void ShowToast(const std::wstring& title,
                 const std::wstring& body,
                 const std::wstring& time_text,
                 bool is_error);
  void HideToast();

  struct TrayState {
    bool connected = false;
    std::wstring subtitle;
    std::wstring status_label;
    std::wstring room_code;
    bool auto_game_detect = true;
    bool notifications_enabled = true;
  };

  void ToggleTrayPopover(const TrayState& state);
  void UpdateTrayPopover(const TrayState& state);
  void HideTrayPopover();

 private:
  struct HitItem {
    std::string action;
    RECT rect;
  };

  void RegisterClasses();
  void LoadBundledFonts();
  std::unique_ptr<Gdiplus::Font> MakeFont(const wchar_t* preferred_family,
                                          const wchar_t* fallback_family,
                                          float size_pt,
                                          INT style) const;
  std::unique_ptr<Gdiplus::Font> MakeTextFont(const std::wstring& text,
                                              float size_pt,
                                              INT style) const;
  void ApplyRoundedCorners(HWND hwnd);
  void SendActionToDart(const std::string& method, const std::string& action);

  // Toast window
  static LRESULT CALLBACK ToastWndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
  LRESULT HandleToastMsg(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
  void PaintToast(HDC hdc, int w, int h);
  void TickToastAnimation();

  // Tray popover window
  static LRESULT CALLBACK TrayWndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
  LRESULT HandleTrayMsg(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
  void PaintTray(HDC hdc, int w, int h);
  void BuildTrayHitMap(int w, int h);

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  ULONG_PTR gdiplus_token_ = 0;
  std::unique_ptr<Gdiplus::PrivateFontCollection> font_collection_;

  // Toast state
  HWND toast_hwnd_ = nullptr;
  std::wstring toast_title_;
  std::wstring toast_body_;
  std::wstring toast_time_;
  bool toast_is_error_ = false;
  bool toast_closing_ = false;
  bool toast_close_hovered_ = false;
  bool toast_hovered_ = false;
  DWORD toast_start_tick_ = 0;
  DWORD toast_close_tick_ = 0;
  int toast_target_x_ = 0;
  int toast_target_y_ = 0;
  int toast_w_ = 368;
  int toast_h_ = 104;
  RECT toast_close_rect_ = {0, 0, 0, 0};

  // Tray popover state
  HWND tray_hwnd_ = nullptr;
  TrayState tray_state_;
  DWORD tray_opened_tick_ = 0;
  int tray_w_ = 312;
  int tray_h_ = 418;
  std::string tray_hovered_action_;
  std::vector<HitItem> tray_hits_;
};

#endif  // RUNNER_BBBL_NATIVE_OVERLAY_H_
