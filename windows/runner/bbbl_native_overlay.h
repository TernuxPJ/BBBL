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
#include <utility>
#include <unordered_map>
#include <vector>

/// Independent native Win32 floating windows for:
/// 1) OryvexVPN-style taskbar system tray popover (never touches or closes main BBBL window)
/// 2) Telegram Desktop-style bottom-right stacked notifications (up to 3 cards + "Hide all" bar,
///    32-bit per-pixel alpha UpdateLayeredWindow, 120Hz QPC smooth animations, hover-to-pause)
class BbblNativeOverlay {
 public:
  explicit BbblNativeOverlay(flutter::BinaryMessenger* messenger);
  ~BbblNativeOverlay();

  void ShowToast(const std::wstring& title,
                 const std::wstring& body,
                 const std::wstring& time_text,
                 bool is_error,
                 const std::string& avatar_data = "");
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
  void NotifyFilesDropped(const std::vector<std::string>& paths);

 private:
  struct HitItem {
    std::string action;
    RECT rect;
  };

  struct ToastItem {
    int id = 0;
    std::wstring title;
    std::wstring body;
    std::wstring time_text;
    bool is_error = false;
    bool closing = false;
    double created_ms = 0.0;
    double close_ms = 0.0;
    double hold_elapsed_ms = 0.0;
    double cur_y = 0.0;
    double target_y = 0.0;
    float alpha = 0.0f;
    RECT card_rect = {0, 0, 0, 0};
    RECT close_rect = {0, 0, 0, 0};
    std::shared_ptr<Gdiplus::Bitmap> avatar_bmp;
  };

  struct CachedFonts {
    float scale = 0.0f;
    // Tray fonts
    std::unique_ptr<Gdiplus::Font> tray_title;       // Geist Bold / SemiBold
    std::unique_ptr<Gdiplus::Font> tray_row;         // Geist Medium
    std::unique_ptr<Gdiplus::Font> tray_btn;         // Geist SemiBold
    std::unique_ptr<Gdiplus::Font> tray_sub_en;      // Geist Regular
    std::unique_ptr<Gdiplus::Font> tray_sub_fa;      // Vazirmatn Regular
    std::unique_ptr<Gdiplus::Font> tray_pill;        // Geist SemiBold
    std::unique_ptr<Gdiplus::Font> tray_mono;        // Geist Mono Regular
    // Toast fonts
    std::unique_ptr<Gdiplus::Font> toast_badge;      // Geist Bold
    std::unique_ptr<Gdiplus::Font> toast_close;      // Geist Regular
    std::unique_ptr<Gdiplus::Font> toast_title_en;   // Geist SemiBold
    std::unique_ptr<Gdiplus::Font> toast_title_fa;   // Vazirmatn Bold
    std::unique_ptr<Gdiplus::Font> toast_time;       // Geist Mono Regular
    std::unique_ptr<Gdiplus::Font> toast_body_en;    // Geist Regular
    std::unique_ptr<Gdiplus::Font> toast_body_fa;    // Vazirmatn Regular
    std::unique_ptr<Gdiplus::Font> toast_hide_all;   // Geist Medium

    void Reset() {
      tray_title.reset();
      tray_row.reset();
      tray_btn.reset();
      tray_sub_en.reset();
      tray_sub_fa.reset();
      tray_pill.reset();
      tray_mono.reset();
      toast_badge.reset();
      toast_close.reset();
      toast_title_en.reset();
      toast_title_fa.reset();
      toast_time.reset();
      toast_body_en.reset();
      toast_body_fa.reset();
      toast_hide_all.reset();
      scale = 0.0f;
    }
  };

  void RegisterClasses();
  void LoadBundledFonts();
  void EnsureCachedFonts(float scale);
  std::unique_ptr<Gdiplus::Font> MakeFontPx(const wchar_t* preferred_family,
                                            const wchar_t* secondary_family,
                                            const wchar_t* fallback_family,
                                            float size_px,
                                            INT preferred_style,
                                            INT fallback_style) const;
  void ApplyRoundedCorners(HWND hwnd);
  void QueueActionToDart(HWND hwnd, const std::string& method, const std::string& action);
  void DrainPendingActions();
  void ApplyOptimisticTrayAction(const std::string& action);

  // Stacked Toast window (UpdateLayeredWindow 32-bit ARGB)
  static LRESULT CALLBACK ToastWndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
  LRESULT HandleToastMsg(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
  void LayoutToastTargets(float scale);
  void RenderToastStackLayered();
  void PaintToastStack(Gdiplus::Graphics& g, int w, int h, float scale);
  void TickToastAnimation();
  void DismissToastById(int id);
  void DismissAllToasts();

  // Tray popover window
  static LRESULT CALLBACK TrayWndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
  LRESULT HandleTrayMsg(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
  void PaintTray(HDC hdc, int w, int h);
  void BuildTrayHitMap(int w, int h);

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  ULONG_PTR gdiplus_token_ = 0;
  std::shared_ptr<Gdiplus::Bitmap> GetOrDecodeCachedAvatar(const std::string& data_uri);
  std::unique_ptr<Gdiplus::PrivateFontCollection> font_collection_;
  std::vector<std::wstring> registered_font_paths_;
  std::unordered_map<std::string, std::shared_ptr<Gdiplus::Bitmap>> avatar_cache_;
  CachedFonts fonts_;
  std::vector<std::pair<std::string, std::string>> pending_actions_;
  bool draining_actions_ = false;

  // Stacked Toast state (up to 3 visible cards + Telegram Desktop "Hide all" bar)
  HWND toast_hwnd_ = nullptr;
  std::vector<ToastItem> toasts_;
  int next_toast_id_ = 1;
  bool toast_stack_hovered_ = false;
  int toast_hovered_id_ = 0;
  int toast_close_hovered_id_ = 0;
  bool hide_all_hovered_ = false;
  float hide_all_alpha_ = 0.0f;
  RECT hide_all_rect_ = {0, 0, 0, 0};
  double toast_last_tick_ms_ = 0.0;
  int toast_win_x_ = 0;
  int toast_win_y_ = 0;
  int toast_win_w_ = 368;
  int toast_win_h_ = 360;

  // Tray popover state
  HWND tray_hwnd_ = nullptr;
  TrayState tray_state_;
  DWORD tray_opened_tick_ = 0;
  int tray_w_ = 312;
  int tray_h_ = 418;
  std::string tray_hovered_action_;
  std::string tray_pressed_action_;
  std::vector<HitItem> tray_hits_;
};

#endif  // RUNNER_BBBL_NATIVE_OVERLAY_H_
