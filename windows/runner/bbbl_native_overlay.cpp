#include "bbbl_native_overlay.h"

#include <dwmapi.h>
#include <flutter/standard_method_codec.h>
#include <algorithm>
#include <cmath>

namespace {

constexpr wchar_t kToastClassName[] = L"BbblNativeToastWindowClass";
constexpr wchar_t kTrayClassName[] = L"BbblNativeTrayPopoverClass";
constexpr UINT_PTR kToastAnimTimerId = 1001;
constexpr DWORD kToastInMs = 220;
constexpr DWORD kToastHoldMs = 4400;
constexpr DWORD kToastOutMs = 200;

std::wstring Utf8ToWide(const std::string& s) {
  if (s.empty()) return L"";
  int len = MultiByteToWideChar(CP_UTF8, 0, s.c_str(), static_cast<int>(s.size()), nullptr, 0);
  if (len <= 0) return L"";
  std::wstring out(static_cast<size_t>(len), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.c_str(), static_cast<int>(s.size()), &out[0], len);
  return out;
}

std::string GetStringArg(const flutter::EncodableMap& map, const char* key, const std::string& def = "") {
  auto it = map.find(flutter::EncodableValue(key));
  if (it != map.end()) {
    if (const auto* s = std::get_if<std::string>(&it->second)) {
      return *s;
    }
  }
  return def;
}

bool GetBoolArg(const flutter::EncodableMap& map, const char* key, bool def = false) {
  auto it = map.find(flutter::EncodableValue(key));
  if (it != map.end()) {
    if (const auto* b = std::get_if<bool>(&it->second)) {
      return *b;
    }
  }
  return def;
}

float GetDpiScale() {
  UINT dpi = GetDpiForSystem();
  if (dpi >= 96 && dpi <= 480) {
    return static_cast<float>(dpi) / 96.0f;
  }
  return 1.0f;
}

int S(int logical_px, float scale) {
  return static_cast<int>(std::lround(static_cast<float>(logical_px) * scale));
}

void AddRoundRectPath(Gdiplus::GraphicsPath& path,
                      Gdiplus::REAL x,
                      Gdiplus::REAL y,
                      Gdiplus::REAL w,
                      Gdiplus::REAL h,
                      Gdiplus::REAL r) {
  Gdiplus::REAL d = r * 2.0f;
  if (d > w) d = w;
  if (d > h) d = h;
  path.AddArc(x, y, d, d, 180.0f, 90.0f);
  path.AddArc(x + w - d, y, d, d, 270.0f, 90.0f);
  path.AddArc(x + w - d, y + h - d, d, d, 0.0f, 90.0f);
  path.AddArc(x, y + h - d, d, d, 90.0f, 90.0f);
  path.CloseFigure();
}

void FillRoundRect(Gdiplus::Graphics& g,
                   Gdiplus::REAL x,
                   Gdiplus::REAL y,
                   Gdiplus::REAL w,
                   Gdiplus::REAL h,
                   Gdiplus::REAL r,
                   const Gdiplus::Color& fill,
                   const Gdiplus::Color* stroke = nullptr,
                   Gdiplus::REAL stroke_w = 1.0f) {
  Gdiplus::GraphicsPath path;
  AddRoundRectPath(path, x, y, w, h, r);
  Gdiplus::SolidBrush brush(fill);
  g.FillPath(&brush, &path);
  if (stroke != nullptr) {
    Gdiplus::Pen pen(*stroke, stroke_w);
    g.DrawPath(&pen, &path);
  }
}

bool PointInRect(int x, int y, const RECT& r) {
  return x >= r.left && x <= r.right && y >= r.top && y <= r.bottom;
}


bool ContainsRtlChars(const std::wstring& text) {
  for (wchar_t ch : text) {
    if ((ch >= 0x0600 && ch <= 0x06FF) ||
        (ch >= 0x0750 && ch <= 0x077F) ||
        (ch >= 0x08A0 && ch <= 0x08FF) ||
        (ch >= 0xFB50 && ch <= 0xFDFF) ||
        (ch >= 0xFE70 && ch <= 0xFEFF)) {
      return true;
    }
  }
  return false;
}

std::wstring GetExeDirectory() {
  wchar_t buf[MAX_PATH] = {};
  DWORD len = GetModuleFileNameW(nullptr, buf, MAX_PATH);
  if (len == 0 || len >= MAX_PATH) return L"";
  std::wstring full(buf, len);
  size_t pos = full.find_last_of(L"\\/");
  return (pos == std::wstring::npos) ? L"" : full.substr(0, pos);
}

}  // namespace

BbblNativeOverlay::BbblNativeOverlay(flutter::BinaryMessenger* messenger) {
  Gdiplus::GdiplusStartupInput gdip_input;
  Gdiplus::GdiplusStartup(&gdiplus_token_, &gdip_input, nullptr);
  LoadBundledFonts();

  RegisterClasses();

  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "bbbl/native_desktop_ui", &flutter::StandardMethodCodec::GetInstance());

  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        const std::string& method = call.method_name();
        const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());

        if (method == "showToast" && args != nullptr) {
          ShowToast(Utf8ToWide(GetStringArg(*args, "title")),
                    Utf8ToWide(GetStringArg(*args, "body")),
                    Utf8ToWide(GetStringArg(*args, "timeText")),
                    GetBoolArg(*args, "isError", false));
          result->Success();
          return;
        }
        if (method == "hideToast") {
          HideToast();
          result->Success();
          return;
        }
        if ((method == "toggleTrayPopover" || method == "updateTrayPopover") && args != nullptr) {
          TrayState st;
          st.connected = GetBoolArg(*args, "connected", false);
          st.subtitle = Utf8ToWide(GetStringArg(*args, "subtitle"));
          st.status_label = Utf8ToWide(GetStringArg(*args, "statusLabel", "Online"));
          st.room_code = Utf8ToWide(GetStringArg(*args, "roomCode", "BBBL-01"));
          st.auto_game_detect = GetBoolArg(*args, "autoGameDetect", true);
          st.notifications_enabled = GetBoolArg(*args, "notificationsEnabled", true);
          if (method == "toggleTrayPopover") {
            ToggleTrayPopover(st);
          } else {
            UpdateTrayPopover(st);
          }
          result->Success();
          return;
        }
        if (method == "hideTrayPopover") {
          HideTrayPopover();
          result->Success();
          return;
        }
        result->NotImplemented();
      });
}

BbblNativeOverlay::~BbblNativeOverlay() {
  if (toast_hwnd_) {
    DestroyWindow(toast_hwnd_);
    toast_hwnd_ = nullptr;
  }
  if (tray_hwnd_) {
    DestroyWindow(tray_hwnd_);
    tray_hwnd_ = nullptr;
  }
  font_collection_.reset();
  if (gdiplus_token_ != 0) {
    Gdiplus::GdiplusShutdown(gdiplus_token_);
    gdiplus_token_ = 0;
  }
}

void BbblNativeOverlay::LoadBundledFonts() {
  std::wstring exe_dir = GetExeDirectory();
  if (exe_dir.empty()) return;

  std::wstring fonts_dir = exe_dir + L"\\data\\flutter_assets\\assets\\fonts\\";
  const wchar_t* files[] = {
      L"Geist-Regular.ttf",
      L"Geist-Medium.ttf",
      L"Geist-SemiBold.ttf",
      L"Geist-Bold.ttf",
      L"Vazirmatn-Regular.ttf",
      L"Vazirmatn-Bold.ttf",
      L"GeistMono-Regular.ttf",
      L"GeistMono-Bold.ttf",
  };

  auto collection = std::make_unique<Gdiplus::PrivateFontCollection>();
  bool loaded_any = false;
  for (const wchar_t* fn : files) {
    std::wstring path = fonts_dir + fn;
    if (GetFileAttributesW(path.c_str()) != INVALID_FILE_ATTRIBUTES) {
      if (collection->AddFontFile(path.c_str()) == Gdiplus::Ok) {
        loaded_any = true;
      }
    }
  }
  if (loaded_any) {
    font_collection_ = std::move(collection);
  }
}

std::unique_ptr<Gdiplus::Font> BbblNativeOverlay::MakeFont(
    const wchar_t* preferred_family,
    const wchar_t* fallback_family,
    float size_pt,
    INT style) const {
  if (font_collection_) {
    Gdiplus::FontFamily fam(preferred_family, font_collection_.get());
    if (fam.GetLastStatus() == Gdiplus::Ok) {
      auto font = std::make_unique<Gdiplus::Font>(&fam, size_pt, style, Gdiplus::UnitPoint);
      if (font->GetLastStatus() == Gdiplus::Ok) {
        return font;
      }
    }
  }
  return std::make_unique<Gdiplus::Font>(fallback_family, size_pt, style, Gdiplus::UnitPoint);
}

std::unique_ptr<Gdiplus::Font> BbblNativeOverlay::MakeTextFont(
    const std::wstring& text,
    float size_pt,
    INT style) const {
  if (ContainsRtlChars(text)) {
    return MakeFont(L"Vazirmatn", L"Segoe UI", size_pt, style);
  }
  return MakeFont(L"Geist", L"Segoe UI", size_pt, style);
}

void BbblNativeOverlay::RegisterClasses() {
  HINSTANCE hinst = GetModuleHandle(nullptr);

  WNDCLASSEXW toast_wc = {};
  toast_wc.cbSize = sizeof(toast_wc);
  toast_wc.style = CS_HREDRAW | CS_VREDRAW;
  toast_wc.lpfnWndProc = ToastWndProc;
  toast_wc.hInstance = hinst;
  toast_wc.hCursor = LoadCursor(nullptr, IDC_HAND);
  toast_wc.lpszClassName = kToastClassName;
  RegisterClassExW(&toast_wc);

  WNDCLASSEXW tray_wc = {};
  tray_wc.cbSize = sizeof(tray_wc);
  tray_wc.style = CS_HREDRAW | CS_VREDRAW;
  tray_wc.lpfnWndProc = TrayWndProc;
  tray_wc.hInstance = hinst;
  tray_wc.hCursor = LoadCursor(nullptr, IDC_ARROW);
  tray_wc.lpszClassName = kTrayClassName;
  RegisterClassExW(&tray_wc);
}

void BbblNativeOverlay::ApplyRoundedCorners(HWND hwnd) {
  // Windows 11 native rounded corners (DWMWA_WINDOW_CORNER_PREFERENCE = 33, DWMWCP_ROUND = 2)
  DWORD pref = 2;
  DwmSetWindowAttribute(hwnd, 33, &pref, sizeof(pref));
  // Dark frame preference
  BOOL dark = TRUE;
  DwmSetWindowAttribute(hwnd, 20, &dark, sizeof(dark));
}

void BbblNativeOverlay::SendActionToDart(const std::string& method, const std::string& action) {
  if (!channel_) return;
  flutter::EncodableMap payload;
  payload[flutter::EncodableValue("action")] = flutter::EncodableValue(action);
  channel_->InvokeMethod(method, std::make_unique<flutter::EncodableValue>(payload));
}

// ============================================================================
// 1. TELEGRAM DESKTOP-STYLE FLOATING NOTIFICATION WINDOW
// ============================================================================

void BbblNativeOverlay::ShowToast(const std::wstring& title,
                                  const std::wstring& body,
                                  const std::wstring& time_text,
                                  bool is_error) {
  toast_title_ = title;
  toast_body_ = body;
  toast_time_ = time_text;
  toast_is_error_ = is_error;
  toast_closing_ = false;
  toast_close_hovered_ = false;
  toast_hovered_ = false;
  toast_start_tick_ = GetTickCount();

  const float scale = GetDpiScale();
  toast_w_ = S(368, scale);
  toast_h_ = S(98, scale);

  RECT work = {0, 0, 1920, 1040};
  SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
  const int margin = S(16, scale);
  toast_target_x_ = work.right - toast_w_ - margin;
  toast_target_y_ = work.bottom - toast_h_ - margin;

  if (!toast_hwnd_) {
    toast_hwnd_ = CreateWindowExW(
        WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED,
        kToastClassName,
        L"BBBL Notification",
        WS_POPUP,
        toast_target_x_ + S(36, scale),
        toast_target_y_,
        toast_w_,
        toast_h_,
        nullptr,
        nullptr,
        GetModuleHandle(nullptr),
        this);
    if (toast_hwnd_) {
      ApplyRoundedCorners(toast_hwnd_);
    }
  }
  if (!toast_hwnd_) return;

  SetLayeredWindowAttributes(toast_hwnd_, 0, 10, LWA_ALPHA);
  SetWindowPos(toast_hwnd_,
               HWND_TOPMOST,
               toast_target_x_ + S(36, scale),
               toast_target_y_,
               toast_w_,
               toast_h_,
               SWP_NOACTIVATE | SWP_SHOWWINDOW);
  InvalidateRect(toast_hwnd_, nullptr, FALSE);
  SetTimer(toast_hwnd_, kToastAnimTimerId, 16, nullptr);
}

void BbblNativeOverlay::HideToast() {
  if (!toast_hwnd_ || !IsWindowVisible(toast_hwnd_)) return;
  if (!toast_closing_) {
    toast_closing_ = true;
    toast_close_tick_ = GetTickCount();
  }
}

void BbblNativeOverlay::TickToastAnimation() {
  if (!toast_hwnd_) return;
  const DWORD now = GetTickCount();
  const float scale = GetDpiScale();
  const int slide_px = S(36, scale);

  if (!toast_closing_) {
    const DWORD elapsed = now - toast_start_tick_;
    if (elapsed >= kToastInMs + kToastHoldMs) {
      toast_closing_ = true;
      toast_close_tick_ = now;
    } else {
      float t = static_cast<float>(elapsed) / static_cast<float>(kToastInMs);
      if (t > 1.0f) t = 1.0f;
      // easeOutCubic
      float inv = 1.0f - t;
      float ease = 1.0f - (inv * inv * inv);
      int cur_x = toast_target_x_ + static_cast<int>(std::lround((1.0f - ease) * slide_px));
      BYTE alpha = static_cast<BYTE>(std::clamp(static_cast<int>(std::lround(ease * 255.0f)), 0, 255));
      SetLayeredWindowAttributes(toast_hwnd_, 0, alpha, LWA_ALPHA);
      SetWindowPos(toast_hwnd_, HWND_TOPMOST, cur_x, toast_target_y_, toast_w_, toast_h_,
                   SWP_NOACTIVATE | SWP_NOSIZE);
      InvalidateRect(toast_hwnd_, nullptr, FALSE);
    }
  } else {
    const DWORD elapsed = now - toast_close_tick_;
    float t = static_cast<float>(elapsed) / static_cast<float>(kToastOutMs);
    if (t >= 1.0f) {
      KillTimer(toast_hwnd_, kToastAnimTimerId);
      ShowWindow(toast_hwnd_, SW_HIDE);
      return;
    }
    float ease = t * t * t;
    int cur_x = toast_target_x_ + static_cast<int>(std::lround(ease * slide_px));
    BYTE alpha = static_cast<BYTE>(std::clamp(static_cast<int>(std::lround((1.0f - ease) * 255.0f)), 0, 255));
    SetLayeredWindowAttributes(toast_hwnd_, 0, alpha, LWA_ALPHA);
    SetWindowPos(toast_hwnd_, HWND_TOPMOST, cur_x, toast_target_y_, toast_w_, toast_h_,
                 SWP_NOACTIVATE | SWP_NOSIZE);
  }
}

LRESULT CALLBACK BbblNativeOverlay::ToastWndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
  BbblNativeOverlay* self = nullptr;
  if (msg == WM_NCCREATE) {
    auto* cs = reinterpret_cast<CREATESTRUCTW*>(lp);
    self = reinterpret_cast<BbblNativeOverlay*>(cs->lpCreateParams);
    SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
  } else {
    self = reinterpret_cast<BbblNativeOverlay*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  }
  if (self) {
    return self->HandleToastMsg(hwnd, msg, wp, lp);
  }
  return DefWindowProcW(hwnd, msg, wp, lp);
}

LRESULT BbblNativeOverlay::HandleToastMsg(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
  switch (msg) {
    case WM_TIMER:
      if (wp == kToastAnimTimerId) {
        TickToastAnimation();
        return 0;
      }
      break;
    case WM_ERASEBKGND:
      return 1;
    case WM_PAINT: {
      PAINTSTRUCT ps;
      HDC hdc = BeginPaint(hwnd, &ps);
      RECT rc;
      GetClientRect(hwnd, &rc);
      int w = rc.right - rc.left;
      int h = rc.bottom - rc.top;
      HDC mem_dc = CreateCompatibleDC(hdc);
      HBITMAP mem_bmp = CreateCompatibleBitmap(hdc, w, h);
      HGDIOBJ old_bmp = SelectObject(mem_dc, mem_bmp);
      PaintToast(mem_dc, w, h);
      BitBlt(hdc, 0, 0, w, h, mem_dc, 0, 0, SRCCOPY);
      SelectObject(mem_dc, old_bmp);
      DeleteObject(mem_bmp);
      DeleteDC(mem_dc);
      EndPaint(hwnd, &ps);
      return 0;
    }
    case WM_MOUSEMOVE: {
      int x = static_cast<int>(static_cast<short>(LOWORD(lp)));
      int y = static_cast<int>(static_cast<short>(HIWORD(lp)));
      bool close_hov = PointInRect(x, y, toast_close_rect_);
      if (!toast_hovered_ || close_hov != toast_close_hovered_) {
        toast_hovered_ = true;
        toast_close_hovered_ = close_hov;
        TRACKMOUSEEVENT tme = {sizeof(tme), TME_LEAVE, hwnd, 0};
        TrackMouseEvent(&tme);
        InvalidateRect(hwnd, nullptr, FALSE);
      }
      return 0;
    }
    case WM_MOUSELEAVE:
      toast_hovered_ = false;
      toast_close_hovered_ = false;
      InvalidateRect(hwnd, nullptr, FALSE);
      return 0;
    case WM_LBUTTONUP: {
      int x = static_cast<int>(static_cast<short>(LOWORD(lp)));
      int y = static_cast<int>(static_cast<short>(HIWORD(lp)));
      if (PointInRect(x, y, toast_close_rect_)) {
        HideToast();
      } else {
        HideToast();
        SendActionToDart("onToastClicked", "open_app");
      }
      return 0;
    }
    default:
      break;
  }
  return DefWindowProcW(hwnd, msg, wp, lp);
}

void BbblNativeOverlay::PaintToast(HDC hdc, int w, int h) {
  const float scale = GetDpiScale();
  Gdiplus::Graphics g(hdc);
  g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
  g.SetTextRenderingHint(Gdiplus::TextRenderingHintClearTypeGridFit);

  const Gdiplus::Color bg = toast_hovered_
      ? Gdiplus::Color(255, 24, 24, 29)
      : Gdiplus::Color(255, 14, 14, 18);
  const Gdiplus::Color accent = toast_is_error_
      ? Gdiplus::Color(255, 239, 68, 68)
      : Gdiplus::Color(255, 250, 250, 250);
  const Gdiplus::Color border = toast_is_error_
      ? Gdiplus::Color(200, 239, 68, 68)
      : Gdiplus::Color(150, 255, 255, 255);

  // Full background fill + 1px accent border
  Gdiplus::SolidBrush bg_brush(bg);
  g.FillRectangle(&bg_brush, 0, 0, w, h);
  Gdiplus::Pen border_pen(border, 1.4f);
  g.DrawRectangle(&border_pen, 0.7f, 0.7f, static_cast<Gdiplus::REAL>(w) - 1.4f,
                  static_cast<Gdiplus::REAL>(h) - 1.4f);

  // Left BBBL badge
  int pad = S(14, scale);
  int icon_sz = S(40, scale);
  int icon_y = (h - S(4, scale) - icon_sz) / 2;
  Gdiplus::Color badge_bg = toast_is_error_
      ? Gdiplus::Color(48, 239, 68, 68)
      : Gdiplus::Color(28, 255, 255, 255);
  FillRoundRect(g,
                static_cast<Gdiplus::REAL>(pad),
                static_cast<Gdiplus::REAL>(icon_y),
                static_cast<Gdiplus::REAL>(icon_sz),
                static_cast<Gdiplus::REAL>(icon_sz),
                static_cast<Gdiplus::REAL>(S(11, scale)),
                badge_bg,
                &border,
                1.0f);

  auto badge_font_ptr = MakeFont(L"Geist", L"Segoe UI", 13.0f, Gdiplus::FontStyleBold);
  Gdiplus::Font& badge_font = *badge_font_ptr;
  Gdiplus::SolidBrush accent_brush(accent);
  Gdiplus::StringFormat center_fmt;
  center_fmt.SetAlignment(Gdiplus::StringAlignmentCenter);
  center_fmt.SetLineAlignment(Gdiplus::StringAlignmentCenter);
  Gdiplus::RectF badge_rc(static_cast<Gdiplus::REAL>(pad),
                          static_cast<Gdiplus::REAL>(icon_y),
                          static_cast<Gdiplus::REAL>(icon_sz),
                          static_cast<Gdiplus::REAL>(icon_sz));
  g.DrawString(toast_is_error_ ? L"!" : L"B", -1, &badge_font, badge_rc, &center_fmt, &accent_brush);

  // Close button (top-right)
  int close_sz = S(22, scale);
  toast_close_rect_ = {w - pad - close_sz, S(10, scale), w - pad, S(10, scale) + close_sz};
  if (toast_close_hovered_) {
    Gdiplus::Color hov(255, 36, 46, 68);
    FillRoundRect(g,
                  static_cast<Gdiplus::REAL>(toast_close_rect_.left),
                  static_cast<Gdiplus::REAL>(toast_close_rect_.top),
                  static_cast<Gdiplus::REAL>(close_sz),
                  static_cast<Gdiplus::REAL>(close_sz),
                  static_cast<Gdiplus::REAL>(S(6, scale)),
                  hov);
  }
  auto close_font_ptr = MakeFont(L"Geist", L"Segoe UI", 9.5f, Gdiplus::FontStyleRegular);
  Gdiplus::Font& close_font = *close_font_ptr;
  Gdiplus::SolidBrush muted_brush(Gdiplus::Color(255, 148, 163, 184));
  Gdiplus::RectF close_rf(static_cast<Gdiplus::REAL>(toast_close_rect_.left),
                          static_cast<Gdiplus::REAL>(toast_close_rect_.top),
                          static_cast<Gdiplus::REAL>(close_sz),
                          static_cast<Gdiplus::REAL>(close_sz));
  g.DrawString(L"\u2715", -1, &close_font, close_rf, &center_fmt, &muted_brush);

  // Text region
  int text_x = pad + icon_sz + S(12, scale);
  int text_w = w - text_x - pad - close_sz - S(6, scale);

  // Title + time
  auto title_font_ptr = MakeTextFont(toast_title_, 10.5f, Gdiplus::FontStyleBold);
  Gdiplus::Font& title_font = *title_font_ptr;
  Gdiplus::SolidBrush white_brush(Gdiplus::Color(255, 243, 246, 252));
  Gdiplus::StringFormat left_trim;
  left_trim.SetTrimming(Gdiplus::StringTrimmingEllipsisCharacter);
  left_trim.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap);

  int time_w = S(42, scale);
  Gdiplus::RectF title_rc(static_cast<Gdiplus::REAL>(text_x),
                          static_cast<Gdiplus::REAL>(S(14, scale)),
                          static_cast<Gdiplus::REAL>(text_w - time_w),
                          static_cast<Gdiplus::REAL>(S(22, scale)));
  g.DrawString(toast_title_.c_str(), -1, &title_font, title_rc, &left_trim, &white_brush);

  auto time_font_ptr = MakeFont(L"Geist Mono", L"Consolas", 8.5f, Gdiplus::FontStyleRegular);
  Gdiplus::Font& time_font = *time_font_ptr;
  Gdiplus::StringFormat right_fmt;
  right_fmt.SetAlignment(Gdiplus::StringAlignmentFar);
  Gdiplus::RectF time_rc(static_cast<Gdiplus::REAL>(text_x + text_w - time_w),
                         static_cast<Gdiplus::REAL>(S(16, scale)),
                         static_cast<Gdiplus::REAL>(time_w),
                         static_cast<Gdiplus::REAL>(S(18, scale)));
  g.DrawString(toast_time_.c_str(), -1, &time_font, time_rc, &right_fmt, &muted_brush);

  // Body (2-line wrapped, supports Persian & English cleanly)
  auto body_font_ptr = MakeTextFont(toast_body_, 9.5f, Gdiplus::FontStyleRegular);
  Gdiplus::Font& body_font = *body_font_ptr;
  Gdiplus::SolidBrush sec_brush(Gdiplus::Color(255, 178, 192, 214));
  Gdiplus::StringFormat body_fmt;
  body_fmt.SetTrimming(Gdiplus::StringTrimmingEllipsisWord);
  Gdiplus::RectF body_rc(static_cast<Gdiplus::REAL>(text_x),
                         static_cast<Gdiplus::REAL>(S(38, scale)),
                         static_cast<Gdiplus::REAL>(text_w + close_sz),
                         static_cast<Gdiplus::REAL>(S(44, scale)));
  g.DrawString(toast_body_.c_str(), -1, &body_font, body_rc, &body_fmt, &sec_brush);

  // Bottom Telegram-style progress bar
  DWORD elapsed = GetTickCount() - toast_start_tick_;
  float remain = 1.0f - (static_cast<float>(elapsed) / static_cast<float>(kToastInMs + kToastHoldMs));
  if (remain < 0.0f) remain = 0.0f;
  if (remain > 1.0f) remain = 1.0f;
  int bar_h = S(3, scale);
  int bar_w = static_cast<int>(std::lround(static_cast<float>(w) * remain));
  g.FillRectangle(&accent_brush, 0, h - bar_h, bar_w, bar_h);
}

// ============================================================================
// 2. ORYVEXVPN-STYLE INDEPENDENT TASKBAR SYSTEM TRAY POPOVER WINDOW
// ============================================================================

void BbblNativeOverlay::ToggleTrayPopover(const TrayState& state) {
  tray_state_ = state;
  if (tray_hwnd_ && IsWindowVisible(tray_hwnd_)) {
    HideTrayPopover();
    return;
  }

  const float scale = GetDpiScale();
  tray_w_ = S(312, scale);
  tray_h_ = S(418, scale);

  RECT work = {0, 0, 1920, 1040};
  SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
  POINT cursor = {work.right - S(60, scale), work.bottom};
  GetCursorPos(&cursor);

  const int margin = S(10, scale);
  int left = cursor.x - (tray_w_ / 2);
  if (left < work.left + margin) left = work.left + margin;
  if (left > work.right - tray_w_ - margin) left = work.right - tray_w_ - margin;
  int top = work.bottom - tray_h_ - margin;
  if (top < work.top + margin) top = work.top + margin;

  if (!tray_hwnd_) {
    tray_hwnd_ = CreateWindowExW(
        WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_LAYERED,
        kTrayClassName,
        L"BBBL Tray",
        WS_POPUP,
        left,
        top,
        tray_w_,
        tray_h_,
        nullptr,
        nullptr,
        GetModuleHandle(nullptr),
        this);
    if (tray_hwnd_) {
      ApplyRoundedCorners(tray_hwnd_);
    }
  }
  if (!tray_hwnd_) return;

  tray_opened_tick_ = GetTickCount();
  tray_hovered_action_.clear();
  BuildTrayHitMap(tray_w_, tray_h_);

  SetLayeredWindowAttributes(tray_hwnd_, 0, 255, LWA_ALPHA);
  SetWindowPos(tray_hwnd_, HWND_TOPMOST, left, top, tray_w_, tray_h_, SWP_SHOWWINDOW);
  SetForegroundWindow(tray_hwnd_);
  InvalidateRect(tray_hwnd_, nullptr, FALSE);
}

void BbblNativeOverlay::UpdateTrayPopover(const TrayState& state) {
  tray_state_ = state;
  if (tray_hwnd_ && IsWindowVisible(tray_hwnd_)) {
    InvalidateRect(tray_hwnd_, nullptr, FALSE);
  }
}

void BbblNativeOverlay::HideTrayPopover() {
  if (tray_hwnd_ && IsWindowVisible(tray_hwnd_)) {
    ShowWindow(tray_hwnd_, SW_HIDE);
  }
}

void BbblNativeOverlay::BuildTrayHitMap(int w, int h) {
  const float scale = GetDpiScale();
  const int p = S(12, scale);
  tray_hits_.clear();

  // Primary action button inside top status card
  tray_hits_.push_back({"primary_action", {p + S(12, scale), p + S(66, scale), w - p - S(12, scale), p + S(102, scale)}});

  int y = p + S(124, scale);
  int row_h = S(38, scale);
  tray_hits_.push_back({"toggle_game_detect", {p, y, w - p, y + row_h}});
  y += row_h + S(4, scale);
  tray_hits_.push_back({"cycle_status", {p, y, w - p, y + row_h}});
  y += row_h + S(4, scale);
  tray_hits_.push_back({"toggle_notifications", {p, y, w - p, y + row_h}});
  y += row_h + S(14, scale);
  tray_hits_.push_back({"copy_room", {p, y, w - p, y + row_h}});
  y += row_h + S(4, scale);
  tray_hits_.push_back({"test_toast", {p, y, w - p, y + row_h}});

  // Bottom Show App & Quit buttons
  int btn_h = S(38, scale);
  int btn_y = h - p - btn_h;
  int gap = S(8, scale);
  int btn_w = (w - p * 2 - gap) / 2;
  tray_hits_.push_back({"show_app", {p, btn_y, p + btn_w, btn_y + btn_h}});
  tray_hits_.push_back({"quit_app", {p + btn_w + gap, btn_y, w - p, btn_y + btn_h}});
}

LRESULT CALLBACK BbblNativeOverlay::TrayWndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
  BbblNativeOverlay* self = nullptr;
  if (msg == WM_NCCREATE) {
    auto* cs = reinterpret_cast<CREATESTRUCTW*>(lp);
    self = reinterpret_cast<BbblNativeOverlay*>(cs->lpCreateParams);
    SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
  } else {
    self = reinterpret_cast<BbblNativeOverlay*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  }
  if (self) {
    return self->HandleTrayMsg(hwnd, msg, wp, lp);
  }
  return DefWindowProcW(hwnd, msg, wp, lp);
}

LRESULT BbblNativeOverlay::HandleTrayMsg(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
  switch (msg) {
    case WM_ACTIVATE:
      if (LOWORD(wp) == WA_INACTIVE) {
        if (GetTickCount() - tray_opened_tick_ > 260) {
          HideTrayPopover();
        }
      }
      return 0;
    case WM_ERASEBKGND:
      return 1;
    case WM_PAINT: {
      PAINTSTRUCT ps;
      HDC hdc = BeginPaint(hwnd, &ps);
      RECT rc;
      GetClientRect(hwnd, &rc);
      int w = rc.right - rc.left;
      int h = rc.bottom - rc.top;
      HDC mem_dc = CreateCompatibleDC(hdc);
      HBITMAP mem_bmp = CreateCompatibleBitmap(hdc, w, h);
      HGDIOBJ old_bmp = SelectObject(mem_dc, mem_bmp);
      PaintTray(mem_dc, w, h);
      BitBlt(hdc, 0, 0, w, h, mem_dc, 0, 0, SRCCOPY);
      SelectObject(mem_dc, old_bmp);
      DeleteObject(mem_bmp);
      DeleteDC(mem_dc);
      EndPaint(hwnd, &ps);
      return 0;
    }
    case WM_MOUSEMOVE: {
      int x = static_cast<int>(static_cast<short>(LOWORD(lp)));
      int y = static_cast<int>(static_cast<short>(HIWORD(lp)));
      std::string found;
      for (const auto& item : tray_hits_) {
        if (PointInRect(x, y, item.rect)) {
          found = item.action;
          break;
        }
      }
      if (found != tray_hovered_action_) {
        tray_hovered_action_ = found;
        SetCursor(LoadCursor(nullptr, found.empty() ? IDC_ARROW : IDC_HAND));
        TRACKMOUSEEVENT tme = {sizeof(tme), TME_LEAVE, hwnd, 0};
        TrackMouseEvent(&tme);
        InvalidateRect(hwnd, nullptr, FALSE);
      }
      return 0;
    }
    case WM_MOUSELEAVE:
      if (!tray_hovered_action_.empty()) {
        tray_hovered_action_.clear();
        InvalidateRect(hwnd, nullptr, FALSE);
      }
      return 0;
    case WM_LBUTTONUP: {
      int x = static_cast<int>(static_cast<short>(LOWORD(lp)));
      int y = static_cast<int>(static_cast<short>(HIWORD(lp)));
      for (const auto& item : tray_hits_) {
        if (PointInRect(x, y, item.rect)) {
          if (item.action == "show_app" || item.action == "quit_app") {
            HideTrayPopover();
          }
          SendActionToDart("onTrayAction", item.action);
          break;
        }
      }
      return 0;
    }
    default:
      break;
  }
  return DefWindowProcW(hwnd, msg, wp, lp);
}

void BbblNativeOverlay::PaintTray(HDC hdc, int w, int h) {
  const float scale = GetDpiScale();
  const int p = S(12, scale);

  Gdiplus::Graphics g(hdc);
  g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
  g.SetTextRenderingHint(Gdiplus::TextRenderingHintClearTypeGridFit);

  const Gdiplus::Color bg(255, 10, 10, 13);
  const Gdiplus::Color card_bg(255, 18, 18, 22);
  const Gdiplus::Color border(255, 42, 42, 50);
  const Gdiplus::Color white(255, 243, 246, 252);
  const Gdiplus::Color secondary(255, 168, 182, 204);
  const Gdiplus::Color cyan(255, 250, 250, 250);
  const Gdiplus::Color primary(255, 255, 255, 255);
  const Gdiplus::Color online(255, 34, 197, 94);
  const Gdiplus::Color warning(255, 245, 158, 11);

  Gdiplus::SolidBrush bg_brush(bg);
  g.FillRectangle(&bg_brush, 0, 0, w, h);
  Gdiplus::Pen outer_pen(border, 1.2f);
  g.DrawRectangle(&outer_pen, 0.6f, 0.6f, static_cast<Gdiplus::REAL>(w) - 1.2f,
                  static_cast<Gdiplus::REAL>(h) - 1.2f);

  auto bold_font_ptr = MakeFont(L"Geist", L"Segoe UI", 11.0f, Gdiplus::FontStyleBold);
  Gdiplus::Font& bold_font = *bold_font_ptr;
  auto med_font_ptr = MakeFont(L"Geist", L"Segoe UI", 9.8f, Gdiplus::FontStyleRegular);
  Gdiplus::Font& med_font = *med_font_ptr;
  auto btn_font_ptr = MakeFont(L"Geist", L"Segoe UI", 9.8f, Gdiplus::FontStyleBold);
  Gdiplus::Font& btn_font = *btn_font_ptr;
  auto sub_font_ptr = MakeTextFont(tray_state_.subtitle, 9.0f, Gdiplus::FontStyleRegular);
  Gdiplus::Font& sub_font = *sub_font_ptr;
  auto pill_font_ptr = MakeFont(L"Geist", L"Segoe UI", 8.5f, Gdiplus::FontStyleBold);
  Gdiplus::Font& pill_font = *pill_font_ptr;
  auto mono_font_ptr = MakeFont(L"Geist Mono", L"Consolas", 9.5f, Gdiplus::FontStyleRegular);
  Gdiplus::Font& mono_font = *mono_font_ptr;

  Gdiplus::SolidBrush white_brush(white);
  Gdiplus::SolidBrush sec_brush(secondary);
  Gdiplus::SolidBrush cyan_brush(cyan);

  Gdiplus::StringFormat left_vcenter;
  left_vcenter.SetLineAlignment(Gdiplus::StringAlignmentCenter);
  left_vcenter.SetTrimming(Gdiplus::StringTrimmingEllipsisCharacter);
  left_vcenter.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap);

  Gdiplus::StringFormat center_fmt;
  center_fmt.SetAlignment(Gdiplus::StringAlignmentCenter);
  center_fmt.SetLineAlignment(Gdiplus::StringAlignmentCenter);

  Gdiplus::StringFormat right_vcenter;
  right_vcenter.SetAlignment(Gdiplus::StringAlignmentFar);
  right_vcenter.SetLineAlignment(Gdiplus::StringAlignmentCenter);

  // Top Status Card (OryvexVPN-style)
  int card_h = S(114, scale);
  FillRoundRect(g,
                static_cast<Gdiplus::REAL>(p),
                static_cast<Gdiplus::REAL>(p),
                static_cast<Gdiplus::REAL>(w - p * 2),
                static_cast<Gdiplus::REAL>(card_h),
                static_cast<Gdiplus::REAL>(S(12, scale)),
                card_bg,
                &border,
                1.0f);

  // Green/Amber dot + BBBL title
  Gdiplus::Color st_col = tray_state_.connected ? online : warning;
  Gdiplus::SolidBrush dot_brush(st_col);
  int dot_sz = S(8, scale);
  g.FillEllipse(&dot_brush, p + S(14, scale), p + S(19, scale), dot_sz, dot_sz);

  Gdiplus::RectF title_rc(static_cast<Gdiplus::REAL>(p + S(28, scale)),
                          static_cast<Gdiplus::REAL>(p + S(11, scale)),
                          static_cast<Gdiplus::REAL>(S(120, scale)),
                          static_cast<Gdiplus::REAL>(S(24, scale)));
  g.DrawString(L"BBBL", -1, &bold_font, title_rc, &left_vcenter, &white_brush);

  // Connected / Offline pill
  int pill_w = S(78, scale);
  int pill_h = S(22, scale);
  Gdiplus::Color pill_bg(36, st_col.GetR(), st_col.GetG(), st_col.GetB());
  Gdiplus::Color pill_bd(150, st_col.GetR(), st_col.GetG(), st_col.GetB());
  FillRoundRect(g,
                static_cast<Gdiplus::REAL>(w - p - S(12, scale) - pill_w),
                static_cast<Gdiplus::REAL>(p + S(12, scale)),
                static_cast<Gdiplus::REAL>(pill_w),
                static_cast<Gdiplus::REAL>(pill_h),
                static_cast<Gdiplus::REAL>(pill_h / 2),
                pill_bg,
                &pill_bd,
                1.0f);
  Gdiplus::RectF pill_rc(static_cast<Gdiplus::REAL>(w - p - S(12, scale) - pill_w),
                         static_cast<Gdiplus::REAL>(p + S(12, scale)),
                         static_cast<Gdiplus::REAL>(pill_w),
                         static_cast<Gdiplus::REAL>(pill_h));
  g.DrawString(tray_state_.connected ? L"Connected" : L"Offline", -1, &pill_font, pill_rc, &center_fmt, &dot_brush);

  // Subtitle
  Gdiplus::RectF sub_rc(static_cast<Gdiplus::REAL>(p + S(14, scale)),
                        static_cast<Gdiplus::REAL>(p + S(38, scale)),
                        static_cast<Gdiplus::REAL>(w - p * 2 - S(28, scale)),
                        static_cast<Gdiplus::REAL>(S(20, scale)));
  g.DrawString(tray_state_.subtitle.c_str(), -1, &sub_font, sub_rc, &left_vcenter, &sec_brush);

  // Primary action button inside top card
  auto draw_button = [&](const std::string& key,
                         const wchar_t* label,
                         Gdiplus::Color fill,
                         Gdiplus::Color bd,
                         Gdiplus::Color txt) {
    for (const auto& item : tray_hits_) {
      if (item.action != key) continue;
      bool hov = (tray_hovered_action_ == key);
      Gdiplus::Color f = hov ? Gdiplus::Color(255,
          static_cast<BYTE>(std::min(255, static_cast<int>(fill.GetR()) + 14)),
          static_cast<BYTE>(std::min(255, static_cast<int>(fill.GetG()) + 16)),
          static_cast<BYTE>(std::min(255, static_cast<int>(fill.GetB()) + 22))) : fill;
      FillRoundRect(g,
                    static_cast<Gdiplus::REAL>(item.rect.left),
                    static_cast<Gdiplus::REAL>(item.rect.top),
                    static_cast<Gdiplus::REAL>(item.rect.right - item.rect.left),
                    static_cast<Gdiplus::REAL>(item.rect.bottom - item.rect.top),
                    static_cast<Gdiplus::REAL>(S(10, scale)),
                    f,
                    &bd,
                    1.0f);
      Gdiplus::SolidBrush tb(txt);
      Gdiplus::RectF rf(static_cast<Gdiplus::REAL>(item.rect.left),
                        static_cast<Gdiplus::REAL>(item.rect.top),
                        static_cast<Gdiplus::REAL>(item.rect.right - item.rect.left),
                        static_cast<Gdiplus::REAL>(item.rect.bottom - item.rect.top));
      g.DrawString(label, -1, &btn_font, rf, &center_fmt, &tb);
      break;
    }
  };

  if (tray_state_.connected) {
    draw_button("primary_action", L"Quick Nudge Partner",
                Gdiplus::Color(255, 245, 245, 247),
                Gdiplus::Color(255, 255, 255, 255),
                bg);
  } else {
    draw_button("primary_action", L"Reconnect Relay",
                Gdiplus::Color(255, 40, 18, 23),
                Gdiplus::Color(255, 127, 29, 29),
                Gdiplus::Color(255, 252, 165, 165));
  }

  // Toggle rows & action rows
  auto draw_toggle_row = [&](const std::string& key, const wchar_t* label, bool on) {
    for (const auto& item : tray_hits_) {
      if (item.action != key) continue;
      if (tray_hovered_action_ == key) {
        FillRoundRect(g,
                      static_cast<Gdiplus::REAL>(item.rect.left),
                      static_cast<Gdiplus::REAL>(item.rect.top),
                      static_cast<Gdiplus::REAL>(item.rect.right - item.rect.left),
                      static_cast<Gdiplus::REAL>(item.rect.bottom - item.rect.top),
                      static_cast<Gdiplus::REAL>(S(9, scale)),
                      Gdiplus::Color(255, 30, 30, 36));
      }
      Gdiplus::RectF lbl_rc(static_cast<Gdiplus::REAL>(item.rect.left + S(10, scale)),
                            static_cast<Gdiplus::REAL>(item.rect.top),
                            static_cast<Gdiplus::REAL>(S(180, scale)),
                            static_cast<Gdiplus::REAL>(item.rect.bottom - item.rect.top));
      g.DrawString(label, -1, &med_font, lbl_rc, &left_vcenter, &white_brush);

      int sw_w = S(36, scale);
      int sw_h = S(20, scale);
      int sw_x = item.rect.right - S(10, scale) - sw_w;
      int sw_y = item.rect.top + ((item.rect.bottom - item.rect.top) - sw_h) / 2;
      Gdiplus::Color track_col = on ? primary : Gdiplus::Color(255, 34, 34, 42);
      FillRoundRect(g,
                    static_cast<Gdiplus::REAL>(sw_x),
                    static_cast<Gdiplus::REAL>(sw_y),
                    static_cast<Gdiplus::REAL>(sw_w),
                    static_cast<Gdiplus::REAL>(sw_h),
                    static_cast<Gdiplus::REAL>(sw_h / 2),
                    track_col,
                    on ? nullptr : &border,
                    1.0f);
      int knob = S(14, scale);
      int kx = on ? (sw_x + sw_w - knob - S(3, scale)) : (sw_x + S(3, scale));
      int ky = sw_y + S(3, scale);
      Gdiplus::SolidBrush kb(on ? bg : secondary);
      g.FillEllipse(&kb, kx, ky, knob, knob);
      break;
    }
  };

  auto draw_action_row = [&](const std::string& key,
                             const wchar_t* label,
                             const std::wstring& right_text,
                             bool highlighted,
                             bool mono) {
    for (const auto& item : tray_hits_) {
      if (item.action != key) continue;
      bool hov = (tray_hovered_action_ == key);
      if (highlighted || hov) {
        Gdiplus::Color rbg = hov ? Gdiplus::Color(255, 32, 32, 38) : Gdiplus::Color(255, 22, 22, 28);
        FillRoundRect(g,
                      static_cast<Gdiplus::REAL>(item.rect.left),
                      static_cast<Gdiplus::REAL>(item.rect.top),
                      static_cast<Gdiplus::REAL>(item.rect.right - item.rect.left),
                      static_cast<Gdiplus::REAL>(item.rect.bottom - item.rect.top),
                      static_cast<Gdiplus::REAL>(S(9, scale)),
                      rbg,
                      &border,
                      1.0f);
      }
      Gdiplus::RectF lbl_rc(static_cast<Gdiplus::REAL>(item.rect.left + S(10, scale)),
                            static_cast<Gdiplus::REAL>(item.rect.top),
                            static_cast<Gdiplus::REAL>(S(165, scale)),
                            static_cast<Gdiplus::REAL>(item.rect.bottom - item.rect.top));
      g.DrawString(label, -1, &med_font, lbl_rc, &left_vcenter, &white_brush);

      if (!right_text.empty()) {
        Gdiplus::RectF val_rc(static_cast<Gdiplus::REAL>(item.rect.left + S(140, scale)),
                              static_cast<Gdiplus::REAL>(item.rect.top),
                              static_cast<Gdiplus::REAL>((item.rect.right - item.rect.left) - S(150, scale)),
                              static_cast<Gdiplus::REAL>(item.rect.bottom - item.rect.top));
        g.DrawString(right_text.c_str(), -1, mono ? &mono_font : &med_font, val_rc, &right_vcenter, &cyan_brush);
      }
      break;
    }
  };

  draw_toggle_row("toggle_game_detect", L"Auto Game Detect", tray_state_.auto_game_detect);
  draw_action_row("cycle_status", L"Status", tray_state_.status_label + L"  >", true, false);
  draw_toggle_row("toggle_notifications", L"Notifications", tray_state_.notifications_enabled);

  // Subtle divider line
  int div_y = p + S(124 + 38 * 3 + 15, scale);
  Gdiplus::Pen div_pen(Gdiplus::Color(255, 38, 38, 46), 1.0f);
  g.DrawLine(&div_pen, p + S(4, scale), div_y, w - p - S(4, scale), div_y);

  draw_action_row("copy_room", L"Copy Room", tray_state_.room_code, false, true);
  draw_action_row("test_toast", L"Test Notification", L"", false, false);

  // Bottom Show App & Quit buttons (OryvexVPN-style)
  draw_button("show_app", L"Show App",
              Gdiplus::Color(255, 22, 22, 27),
              border,
              white);
  draw_button("quit_app", L"Quit",
              Gdiplus::Color(255, 40, 18, 23),
              Gdiplus::Color(255, 127, 29, 29),
              Gdiplus::Color(255, 252, 165, 165));
}
