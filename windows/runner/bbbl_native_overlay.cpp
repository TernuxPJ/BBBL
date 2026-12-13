#include "bbbl_native_overlay.h"

#include <dwmapi.h>
#include <ole2.h>
#include <shellapi.h>
#include <flutter/standard_method_codec.h>
#include <algorithm>
#include <cmath>
#include <fstream>
#include <cstring>

namespace {

constexpr wchar_t kToastClassName[] = L"BbblNativeToastWindowClass";
constexpr wchar_t kTrayClassName[] = L"BbblNativeTrayPopoverClass";
constexpr UINT_PTR kToastAnimTimerId = 1001;
constexpr UINT kMsgDispatchDartAction = WM_APP + 101;

constexpr int kMaxVisibleToasts = 3;
constexpr double kToastInMs = 240.0;
constexpr double kToastHoldMs = 4800.0;
constexpr double kToastOutMs = 200.0;

constexpr int kToastCardW = 376;
constexpr int kToastCardH = 96;
constexpr int kToastGap = 10;
constexpr int kHideAllH = 34;
constexpr int kHideAllGap = 8;
constexpr int kSlidePad = 28;
constexpr int kShadowPad = 8;

double NowMs() {
  static LARGE_INTEGER freq = []() {
    LARGE_INTEGER f = {};
    QueryPerformanceFrequency(&f);
    return f;
  }();
  LARGE_INTEGER now = {};
  QueryPerformanceCounter(&now);
  if (freq.QuadPart <= 0) {
    return static_cast<double>(GetTickCount64());
  }
  return (static_cast<double>(now.QuadPart) * 1000.0) / static_cast<double>(freq.QuadPart);
}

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

Gdiplus::Color WithAlpha(const Gdiplus::Color& c, float factor) {
  int a = static_cast<int>(std::lround(static_cast<float>(c.GetA()) * std::clamp(factor, 0.0f, 1.0f)));
  return Gdiplus::Color(static_cast<BYTE>(std::clamp(a, 0, 255)), c.GetR(), c.GetG(), c.GetB());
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

std::wstring NextCycledStatusLabel(const std::wstring& current) {
  if (current == L"Online") return L"Busy";
  if (current == L"Busy") return L"AFK";
  if (current == L"AFK") return L"Out";
  return L"Online";
}

std::vector<BYTE> Base64Decode(const std::string& input) {
  static constexpr int8_t kLut[256] = {
      -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
      -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
      -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,62,-1,-1,-1,63,
      52,53,54,55,56,57,58,59,60,61,-1,-1,-1,-2,-1,-1,
      -1, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9,10,11,12,13,14,
      15,16,17,18,19,20,21,22,23,24,25,-1,-1,-1,-1,-1,
      -1,26,27,28,29,30,31,32,33,34,35,36,37,38,39,40,
      41,42,43,44,45,46,47,48,49,50,51,-1,-1,-1,-1,-1,
      -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
      -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
      -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
      -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
      -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
      -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
      -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
      -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
  };
  std::vector<BYTE> out;
  out.reserve((input.size() * 3) / 4);
  int val = 0;
  int valb = -8;
  for (unsigned char c : input) {
    int8_t d = kLut[c];
    if (d == -1) continue;
    if (d == -2) break;
    val = (val << 6) + d;
    valb += 6;
    if (valb >= 0) {
      out.push_back(static_cast<BYTE>((val >> valb) & 0xFF));
      valb -= 8;
    }
  }
  return out;
}

std::unique_ptr<Gdiplus::Bitmap> DecodeAvatarBitmap(const std::string& data_uri) {
  if (data_uri.empty()) return nullptr;
  std::string b64 = data_uri;
  size_t comma = b64.find(',');
  if (comma != std::string::npos) {
    b64 = b64.substr(comma + 1);
  }
  if (b64.empty()) return nullptr;

  std::vector<BYTE> bytes = Base64Decode(b64);
  if (bytes.size() < 16) return nullptr;

  HGLOBAL hmem = GlobalAlloc(GMEM_MOVEABLE, bytes.size());
  if (!hmem) return nullptr;
  void* mem_ptr = GlobalLock(hmem);
  if (!mem_ptr) {
    GlobalFree(hmem);
    return nullptr;
  }
  std::memcpy(mem_ptr, bytes.data(), bytes.size());
  GlobalUnlock(hmem);

  IStream* stream = nullptr;
  if (FAILED(CreateStreamOnHGlobal(hmem, TRUE, &stream)) || !stream) {
    GlobalFree(hmem);
    return nullptr;
  }

  std::unique_ptr<Gdiplus::Bitmap> src(Gdiplus::Bitmap::FromStream(stream));
  if (!src || src->GetLastStatus() != Gdiplus::Ok) {
    stream->Release();
    return nullptr;
  }

  const UINT sw = src->GetWidth();
  const UINT sh = src->GetHeight();
  if (sw == 0 || sh == 0) {
    src.reset();
    stream->Release();
    return nullptr;
  }

  // Copy into a self-contained 128x128 square PARGB bitmap (center-cropped)
  // so no lazy IStream reference remains after stream->Release()
  constexpr int kAvatarTex = 128;
  auto tex = std::make_unique<Gdiplus::Bitmap>(kAvatarTex, kAvatarTex, PixelFormat32bppPARGB);
  if (tex->GetLastStatus() != Gdiplus::Ok) {
    src.reset();
    stream->Release();
    return nullptr;
  }

  {
    Gdiplus::Graphics tg(tex.get());
    tg.SetSmoothingMode(Gdiplus::SmoothingModeHighQuality);
    tg.SetInterpolationMode(Gdiplus::InterpolationModeHighQualityBicubic);
    tg.SetPixelOffsetMode(Gdiplus::PixelOffsetModeHighQuality);

    const UINT side = std::min(sw, sh);
    const int sx = static_cast<int>((sw - side) / 2);
    const int sy = static_cast<int>((sh - side) / 2);
    Gdiplus::Rect dst(0, 0, kAvatarTex, kAvatarTex);
    tg.DrawImage(src.get(), dst, sx, sy, static_cast<int>(side), static_cast<int>(side), Gdiplus::UnitPixel);
  }

  src.reset();
  stream->Release();
  return tex;
}

std::string WideToUtf8(const std::wstring& s) {
  if (s.empty()) return "";
  int len = WideCharToMultiByte(CP_UTF8, 0, s.c_str(), static_cast<int>(s.size()), nullptr, 0, nullptr, nullptr);
  if (len <= 0) return "";
  std::string out(static_cast<size_t>(len), '\0');
  WideCharToMultiByte(CP_UTF8, 0, s.c_str(), static_cast<int>(s.size()), &out[0], len, nullptr, nullptr);
  return out;
}

flutter::EncodableMap ReadClipboardPayload() {
  flutter::EncodableMap res;
  res[flutter::EncodableValue("type")] = flutter::EncodableValue("text");

  if (!OpenClipboard(nullptr)) {
    return res;
  }
  struct ClipboardGuard {
    ~ClipboardGuard() { CloseClipboard(); }
  } guard;

  // 1. Explorer-copied files (CF_HDROP)
  if (IsClipboardFormatAvailable(CF_HDROP)) {
    HANDLE hdata = GetClipboardData(CF_HDROP);
    if (hdata) {
      HDROP hdrop = static_cast<HDROP>(GlobalLock(hdata));
      if (hdrop) {
        UINT count = DragQueryFileW(hdrop, 0xFFFFFFFF, nullptr, 0);
        flutter::EncodableList paths;
        paths.reserve(count);
        for (UINT i = 0; i < count; ++i) {
          UINT len = DragQueryFileW(hdrop, i, nullptr, 0);
          if (len > 0) {
            std::wstring wpath(len + 1, L'\0');
            if (DragQueryFileW(hdrop, i, &wpath[0], len + 1) > 0) {
              wpath.resize(len);
              std::string u8 = WideToUtf8(wpath);
              if (!u8.empty()) paths.emplace_back(std::move(u8));
            }
          }
        }
        GlobalUnlock(hdata);
        if (!paths.empty()) {
          res[flutter::EncodableValue("type")] = flutter::EncodableValue("files");
          res[flutter::EncodableValue("paths")] = flutter::EncodableValue(std::move(paths));
          return res;
        }
      }
    }
  }

  // 2. Direct PNG clipboard format (Chrome / Discord / Snipping Tool)
  static const UINT kPngFormat = RegisterClipboardFormatW(L"PNG");
  if (kPngFormat != 0 && IsClipboardFormatAvailable(kPngFormat)) {
    HANDLE hdata = GetClipboardData(kPngFormat);
    if (hdata) {
      SIZE_T sz = GlobalSize(hdata);
      const void* ptr = GlobalLock(hdata);
      if (ptr && sz > 16) {
        std::vector<uint8_t> bytes(sz);
        std::memcpy(bytes.data(), ptr, sz);
        GlobalUnlock(hdata);
        res[flutter::EncodableValue("type")] = flutter::EncodableValue("image");
        res[flutter::EncodableValue("bytes")] = flutter::EncodableValue(std::move(bytes));
        return res;
      }
      if (ptr) GlobalUnlock(hdata);
    }
  }

  // 3. Standard Windows Bitmap (CF_BITMAP — PrintScreen / Win+Shift+S / Paint)
  if (IsClipboardFormatAvailable(CF_BITMAP)) {
    HBITMAP hbmp = static_cast<HBITMAP>(GetClipboardData(CF_BITMAP));
    if (hbmp) {
      std::unique_ptr<Gdiplus::Bitmap> bmp(Gdiplus::Bitmap::FromHBITMAP(hbmp, nullptr));
      if (bmp && bmp->GetLastStatus() == Gdiplus::Ok) {
        IStream* stream = nullptr;
        if (SUCCEEDED(CreateStreamOnHGlobal(nullptr, TRUE, &stream)) && stream) {
          // Standard GDI+ PNG encoder CLSID: {557CF406-1A04-11D3-9A73-0000F81EF32E}
          static const CLSID kPngClsid = {
              0x557CF406, 0x1A04, 0x11D3, {0x9A, 0x73, 0x00, 0x00, 0xF8, 0x1E, 0xF3, 0x2E}};
          if (bmp->Save(stream, &kPngClsid, nullptr) == Gdiplus::Ok) {
            HGLOBAL hmem = nullptr;
            if (SUCCEEDED(GetHGlobalFromStream(stream, &hmem)) && hmem) {
              STATSTG stat = {};
              ULONG byte_len = 0;
              if (SUCCEEDED(stream->Stat(&stat, STATFLAG_NONAME))) {
                byte_len = static_cast<ULONG>(stat.cbSize.QuadPart);
              }
              if (byte_len == 0) {
                byte_len = static_cast<ULONG>(GlobalSize(hmem));
              }
              const void* ptr = GlobalLock(hmem);
              if (ptr && byte_len > 16) {
                std::vector<uint8_t> bytes(byte_len);
                std::memcpy(bytes.data(), ptr, byte_len);
                GlobalUnlock(hmem);
                stream->Release();
                res[flutter::EncodableValue("type")] = flutter::EncodableValue("image");
                res[flutter::EncodableValue("bytes")] = flutter::EncodableValue(std::move(bytes));
                return res;
              }
              if (ptr) GlobalUnlock(hmem);
            }
          }
          stream->Release();
        }
      }
    }
  }

  return res;
}

}  // namespace

BbblNativeOverlay::BbblNativeOverlay(flutter::BinaryMessenger* messenger) {
  Gdiplus::GdiplusStartupInput gdip_input;
  Gdiplus::GdiplusStartup(&gdiplus_token_, &gdip_input, nullptr);
  LoadBundledFonts();
  EnsureCachedFonts(GetDpiScale());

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
                    GetBoolArg(*args, "isError", false),
                    GetStringArg(*args, "avatarData"));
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
        if (method == "getClipboardPayload") {
          result->Success(flutter::EncodableValue(ReadClipboardPayload()));
          return;
        }
        result->NotImplemented();
      });
}

BbblNativeOverlay::~BbblNativeOverlay() {
  if (channel_) {
    channel_->SetMethodCallHandler(nullptr);
  }
  pending_actions_.clear();
  toasts_.clear();
  if (toast_hwnd_) {
    KillTimer(toast_hwnd_, kToastAnimTimerId);
    SetWindowLongPtrW(toast_hwnd_, GWLP_USERDATA, 0);
    DestroyWindow(toast_hwnd_);
    toast_hwnd_ = nullptr;
  }
  if (tray_hwnd_) {
    SetWindowLongPtrW(tray_hwnd_, GWLP_USERDATA, 0);
    DestroyWindow(tray_hwnd_);
    tray_hwnd_ = nullptr;
  }
  // Release all cached GDI+ Bitmaps and Fonts BEFORE PrivateFontCollection and GdiplusShutdown
  avatar_cache_.clear();
  fonts_.Reset();
  font_collection_.reset();
  for (const auto& font_path : registered_font_paths_) {
    RemoveFontResourceExW(font_path.c_str(), FR_PRIVATE, nullptr);
  }
  registered_font_paths_.clear();
  if (gdiplus_token_ != 0) {
    Gdiplus::GdiplusShutdown(gdiplus_token_);
    gdiplus_token_ = 0;
  }
}


static std::string ComputeAvatarCacheKey(const std::string& data) {
  uint64_t h = 1469598103934665603ULL;
  for (unsigned char c : data) {
    h ^= static_cast<uint64_t>(c);
    h *= 1099511628211ULL;
  }
  char buf[40];
  snprintf(buf, sizeof(buf), "%016llx_%zu",
           static_cast<unsigned long long>(h), data.size());
  return std::string(buf);
}

std::shared_ptr<Gdiplus::Bitmap> BbblNativeOverlay::GetOrDecodeCachedAvatar(
    const std::string& data_uri) {
  if (data_uri.empty()) return nullptr;
  const std::string key = ComputeAvatarCacheKey(data_uri);
  auto it = avatar_cache_.find(key);
  if (it != avatar_cache_.end()) {
    return it->second;
  }

  // Check %TEMP%\BBBL\avatar_cache\<key>.img for instant disk-cached PFP
  wchar_t temp_dir[MAX_PATH] = {0};
  std::wstring disk_path;
  if (GetTempPathW(MAX_PATH, temp_dir) > 0) {
    std::wstring base_dir = std::wstring(temp_dir) + L"BBBL";
    CreateDirectoryW(base_dir.c_str(), nullptr);
    std::wstring cache_dir = base_dir + L"\\avatar_cache";
    CreateDirectoryW(cache_dir.c_str(), nullptr);
    std::wstring wkey(key.begin(), key.end());
    disk_path = cache_dir + L"\\" + wkey + L".img";
    if (GetFileAttributesW(disk_path.c_str()) != INVALID_FILE_ATTRIBUTES) {
      std::unique_ptr<Gdiplus::Bitmap> disk_bmp(Gdiplus::Bitmap::FromFile(disk_path.c_str(), FALSE));
      if (disk_bmp && disk_bmp->GetLastStatus() == Gdiplus::Ok && disk_bmp->GetWidth() > 0) {
        auto cloned = std::shared_ptr<Gdiplus::Bitmap>(
            disk_bmp->Clone(0, 0, disk_bmp->GetWidth(), disk_bmp->GetHeight(), PixelFormat32bppPARGB));
        if (cloned && cloned->GetLastStatus() == Gdiplus::Ok) {
          if (avatar_cache_.size() >= 16) avatar_cache_.clear();
          avatar_cache_[key] = cloned;
          return cloned;
        }
      }
    }
  }

  auto decoded = DecodeAvatarBitmap(data_uri);
  if (!decoded) return nullptr;

  // Persist raw decoded image bytes to temp cache in background-friendly way
  if (!disk_path.empty()) {
    auto comma = data_uri.find(',');
    std::string payload = (comma != std::string::npos) ? data_uri.substr(comma + 1) : data_uri;
    std::vector<uint8_t> raw = Base64Decode(payload);
    if (!raw.empty()) {
      std::ofstream out(disk_path, std::ios::binary | std::ios::trunc);
      if (out.is_open()) {
        out.write(reinterpret_cast<const char*>(raw.data()), static_cast<std::streamsize>(raw.size()));
      }
    }
  }

  std::shared_ptr<Gdiplus::Bitmap> shared(std::move(decoded));
  if (avatar_cache_.size() >= 16) {
    avatar_cache_.clear();
  }
  avatar_cache_[key] = shared;
  return shared;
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
      L"Vazirmatn-Medium.ttf",
      L"Vazirmatn-SemiBold.ttf",
      L"Vazirmatn-Bold.ttf",
      L"GeistMono-Regular.ttf",
      L"GeistMono-Medium.ttf",
      L"GeistMono-SemiBold.ttf",
      L"GeistMono-Bold.ttf",
  };

  auto collection = std::make_unique<Gdiplus::PrivateFontCollection>();
  bool loaded_any = false;
  for (const wchar_t* fn : files) {
    std::wstring path = fonts_dir + fn;
    if (GetFileAttributesW(path.c_str()) != INVALID_FILE_ATTRIBUTES) {
      if (AddFontResourceExW(path.c_str(), FR_PRIVATE, nullptr) > 0) {
        registered_font_paths_.push_back(path);
      }
      if (collection->AddFontFile(path.c_str()) == Gdiplus::Ok) {
        loaded_any = true;
      }
    }
  }
  if (loaded_any) {
    font_collection_ = std::move(collection);
  }
}

std::unique_ptr<Gdiplus::Font> BbblNativeOverlay::MakeFontPx(
    const wchar_t* preferred_family,
    const wchar_t* secondary_family,
    const wchar_t* fallback_family,
    float size_px,
    INT preferred_style,
    INT fallback_style) const {
  auto try_family = [&](const wchar_t* name, INT style) -> std::unique_ptr<Gdiplus::Font> {
    if (!font_collection_ || name == nullptr) return nullptr;
    Gdiplus::FontFamily fam(name, font_collection_.get());
    if (fam.GetLastStatus() != Gdiplus::Ok) return nullptr;
    INT chosen_style = style;
    if (!fam.IsStyleAvailable(chosen_style)) {
      if (fam.IsStyleAvailable(Gdiplus::FontStyleRegular)) {
        chosen_style = Gdiplus::FontStyleRegular;
      } else if (fam.IsStyleAvailable(Gdiplus::FontStyleBold)) {
        chosen_style = Gdiplus::FontStyleBold;
      } else {
        return nullptr;
      }
    }
    auto font = std::make_unique<Gdiplus::Font>(&fam, size_px, chosen_style, Gdiplus::UnitPixel);
    if (font->GetLastStatus() == Gdiplus::Ok) {
      return font;
    }
    return nullptr;
  };

  if (auto f = try_family(preferred_family, preferred_style)) return f;
  if (auto f = try_family(secondary_family, fallback_style)) return f;
  if (auto f = try_family(preferred_family, Gdiplus::FontStyleRegular)) return f;
  if (auto f = try_family(secondary_family, Gdiplus::FontStyleRegular)) return f;
  return std::make_unique<Gdiplus::Font>(fallback_family, size_px, fallback_style, Gdiplus::UnitPixel);
}

void BbblNativeOverlay::EnsureCachedFonts(float scale) {
  if (fonts_.tray_title && std::fabs(fonts_.scale - scale) < 0.01f) {
    return;
  }
  fonts_.Reset();
  fonts_.scale = scale;

  // Tray fonts (exact pixel sizes scaled cleanly by DPI)
  fonts_.tray_title = MakeFontPx(L"Geist", L"Geist SemiBold", L"Segoe UI",
                                 15.0f * scale, Gdiplus::FontStyleBold, Gdiplus::FontStyleBold);
  fonts_.tray_row = MakeFontPx(L"Geist Medium", L"Geist", L"Segoe UI",
                               13.0f * scale, Gdiplus::FontStyleRegular, Gdiplus::FontStyleRegular);
  fonts_.tray_btn = MakeFontPx(L"Geist SemiBold", L"Geist", L"Segoe UI",
                               13.0f * scale, Gdiplus::FontStyleRegular, Gdiplus::FontStyleBold);
  fonts_.tray_sub_en = MakeFontPx(L"Geist", nullptr, L"Segoe UI",
                                  12.0f * scale, Gdiplus::FontStyleRegular, Gdiplus::FontStyleRegular);
  fonts_.tray_sub_fa = MakeFontPx(L"Vazirmatn", nullptr, L"Segoe UI",
                                  12.0f * scale, Gdiplus::FontStyleRegular, Gdiplus::FontStyleRegular);
  fonts_.tray_pill = MakeFontPx(L"Geist SemiBold", L"Geist", L"Segoe UI",
                                11.2f * scale, Gdiplus::FontStyleRegular, Gdiplus::FontStyleBold);
  fonts_.tray_mono = MakeFontPx(L"Geist Mono Medium", L"Geist Mono", L"Consolas",
                                12.5f * scale, Gdiplus::FontStyleRegular, Gdiplus::FontStyleRegular);

  // Toast fonts (exact verified TTF internal family names for crisp GridFit rendering)
  fonts_.toast_badge = MakeFontPx(L"Geist", L"Geist SemiBold", L"Segoe UI",
                                  16.5f * scale, Gdiplus::FontStyleBold, Gdiplus::FontStyleBold);
  fonts_.toast_close = MakeFontPx(L"Geist", nullptr, L"Segoe UI",
                                  12.0f * scale, Gdiplus::FontStyleRegular, Gdiplus::FontStyleRegular);
  fonts_.toast_title_en = MakeFontPx(L"Geist SemiBold", L"Geist", L"Segoe UI",
                                     13.8f * scale, Gdiplus::FontStyleRegular, Gdiplus::FontStyleBold);
  fonts_.toast_title_fa = MakeFontPx(L"Vazirmatn SemiBold", L"Vazirmatn", L"Segoe UI",
                                     13.8f * scale, Gdiplus::FontStyleRegular, Gdiplus::FontStyleBold);
  fonts_.toast_time = MakeFontPx(L"Geist Mono", nullptr, L"Consolas",
                                 11.0f * scale, Gdiplus::FontStyleRegular, Gdiplus::FontStyleRegular);
  fonts_.toast_body_en = MakeFontPx(L"Geist", nullptr, L"Segoe UI",
                                    12.6f * scale, Gdiplus::FontStyleRegular, Gdiplus::FontStyleRegular);
  fonts_.toast_body_fa = MakeFontPx(L"Vazirmatn", nullptr, L"Segoe UI",
                                    12.6f * scale, Gdiplus::FontStyleRegular, Gdiplus::FontStyleRegular);
  fonts_.toast_hide_all = MakeFontPx(L"Geist Medium", L"Geist", L"Segoe UI",
                                     12.4f * scale, Gdiplus::FontStyleRegular, Gdiplus::FontStyleRegular);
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
  BOOL dark = TRUE;
  DwmSetWindowAttribute(hwnd, 20, &dark, sizeof(dark));
}

void BbblNativeOverlay::QueueActionToDart(HWND hwnd, const std::string& method, const std::string& action) {
  if (!channel_ || !hwnd) return;
  pending_actions_.emplace_back(method, action);
  PostMessageW(hwnd, kMsgDispatchDartAction, 0, 0);
}

void BbblNativeOverlay::DrainPendingActions() {
  if (draining_actions_ || !channel_ || pending_actions_.empty()) return;
  draining_actions_ = true;
  while (!pending_actions_.empty()) {
    std::vector<std::pair<std::string, std::string>> batch;
    batch.swap(pending_actions_);
    for (const auto& item : batch) {
      if (!channel_) break;
      flutter::EncodableMap payload;
      payload[flutter::EncodableValue("action")] = flutter::EncodableValue(item.second);
      channel_->InvokeMethod(item.first, std::make_unique<flutter::EncodableValue>(payload));
    }
  }
  draining_actions_ = false;
}

void BbblNativeOverlay::ApplyOptimisticTrayAction(const std::string& action) {
  if (action == "cycle_status") {
    tray_state_.status_label = NextCycledStatusLabel(tray_state_.status_label);
    if (tray_hwnd_ && IsWindowVisible(tray_hwnd_)) {
      InvalidateRect(tray_hwnd_, nullptr, FALSE);
    }
  } else if (action == "toggle_game_detect") {
    tray_state_.auto_game_detect = !tray_state_.auto_game_detect;
    if (tray_hwnd_ && IsWindowVisible(tray_hwnd_)) {
      InvalidateRect(tray_hwnd_, nullptr, FALSE);
    }
  } else if (action == "toggle_notifications") {
    tray_state_.notifications_enabled = !tray_state_.notifications_enabled;
    if (tray_hwnd_ && IsWindowVisible(tray_hwnd_)) {
      InvalidateRect(tray_hwnd_, nullptr, FALSE);
    }
  }
}

// ============================================================================
// 1. TELEGRAM DESKTOP-STYLE STACKED FLOATING NOTIFICATIONS (UP TO 3 + "Hide all")
//    - 32-bit per-pixel ARGB UpdateLayeredWindow (transparent click-through gaps)
//    - High-resolution QueryPerformanceCounter timing (~120Hz smooth frames)
//    - Smooth bottom-up slide + upward stack shift + "Hide all" bar when >= 2 cards
//    - Hover-to-pause countdown & progress bar + RTL Persian alignment
// ============================================================================

void BbblNativeOverlay::LayoutToastTargets(float scale) {
  const int card_h = S(kToastCardH, scale);
  const int gap = S(kToastGap, scale);
  const int slide_pad = S(kSlidePad, scale);
  const int bottom_y = toast_win_h_ - slide_pad - card_h;

  // Active (non-closing) items stack from newest (index 0 -> bottom) upward (index 1, 2)
  int slot = 0;
  for (int i = static_cast<int>(toasts_.size()) - 1; i >= 0; --i) {
    auto& item = toasts_[static_cast<size_t>(i)];
    if (item.closing) continue;
    item.target_y = static_cast<double>(bottom_y - slot * (card_h + gap));
    slot++;
  }
}

void BbblNativeOverlay::ShowToast(const std::wstring& title,
                                  const std::wstring& body,
                                  const std::wstring& time_text,
                                  bool is_error,
                                  const std::string& avatar_data) {
  const double now = NowMs();
  const float scale = GetDpiScale();
  EnsureCachedFonts(scale);

  const int card_w = S(kToastCardW, scale);
  const int card_h = S(kToastCardH, scale);
  const int gap = S(kToastGap, scale);
  const int hide_h = S(kHideAllH, scale);
  const int hide_gap = S(kHideAllGap, scale);
  const int slide_pad = S(kSlidePad, scale);
  const int margin = S(16, scale);

  const int sh_pad = S(kShadowPad, scale);
  toast_win_w_ = card_w + (sh_pad * 2);
  toast_win_h_ = hide_h + hide_gap + (kMaxVisibleToasts * card_h) + ((kMaxVisibleToasts - 1) * gap) + slide_pad + (sh_pad * 2) + S(8, scale);

  RECT work = {0, 0, 1920, 1040};
  SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
  toast_win_x_ = work.right - card_w - margin - sh_pad;
  toast_win_y_ = work.bottom - toast_win_h_ + slide_pad - margin;

  if (!toast_hwnd_) {
    toast_hwnd_ = CreateWindowExW(
        WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED,
        kToastClassName,
        L"BBBL Notifications",
        WS_POPUP,
        toast_win_x_,
        toast_win_y_,
        toast_win_w_,
        toast_win_h_,
        nullptr,
        nullptr,
        GetModuleHandle(nullptr),
        this);
  }
  if (!toast_hwnd_) return;

  // Enforce max 3 visible active toasts: gracefully dismiss the oldest active one
  int active_count = 0;
  for (const auto& t : toasts_) {
    if (!t.closing) active_count++;
  }
  while (active_count >= kMaxVisibleToasts) {
    for (auto& t : toasts_) {
      if (!t.closing) {
        t.closing = true;
        t.close_ms = now;
        active_count--;
        break;
      }
    }
  }

  const int bottom_y = toast_win_h_ - slide_pad - card_h;
  ToastItem item;
  item.id = next_toast_id_++;
  item.title = title;
  item.body = body;
  item.time_text = time_text;
  item.is_error = is_error;
  item.created_ms = now;
  item.cur_y = static_cast<double>(bottom_y + S(24, scale));
  item.target_y = static_cast<double>(bottom_y);
  item.alpha = 0.02f;
  if (!is_error && !avatar_data.empty()) {
    item.avatar_bmp = GetOrDecodeCachedAvatar(avatar_data);
  }
  toasts_.push_back(std::move(item));

  LayoutToastTargets(scale);
  toast_last_tick_ms_ = now;

  SetWindowPos(toast_hwnd_,
               HWND_TOPMOST,
               toast_win_x_,
               toast_win_y_,
               toast_win_w_,
               toast_win_h_,
               SWP_NOACTIVATE | SWP_SHOWWINDOW);
  RenderToastStackLayered();
  SetTimer(toast_hwnd_, kToastAnimTimerId, 16, nullptr);
}

void BbblNativeOverlay::HideToast() {
  DismissAllToasts();
}

void BbblNativeOverlay::DismissToastById(int id) {
  const double now = NowMs();
  bool changed = false;
  for (auto& t : toasts_) {
    if (t.id == id && !t.closing) {
      t.closing = true;
      t.close_ms = now;
      changed = true;
      break;
    }
  }
  if (changed) {
    LayoutToastTargets(GetDpiScale());
  }
}

void BbblNativeOverlay::DismissAllToasts() {
  if (toasts_.empty()) return;
  const double now = NowMs();
  for (auto& t : toasts_) {
    if (!t.closing) {
      t.closing = true;
      t.close_ms = now;
    }
  }
}

void BbblNativeOverlay::TickToastAnimation() {
  if (!toast_hwnd_) return;
  const double now = NowMs();
  const double dt = std::clamp(now - toast_last_tick_ms_, 0.0, 45.0);
  toast_last_tick_ms_ = now;
  const float scale = GetDpiScale();

  // Smoothly update each toast's alpha, position, and hold timer
  const double smooth_k = 1.0 - std::exp(-dt / 55.0);
  int active_count = 0;

  for (auto& item : toasts_) {
    if (!item.closing) {
      const double age = now - item.created_ms;
      if (age < kToastInMs) {
        const double t = std::clamp(age / kToastInMs, 0.0, 1.0);
        const double inv = 1.0 - t;
        item.alpha = static_cast<float>(1.0 - inv * inv * inv);
      } else {
        item.alpha = 1.0f;
        if (!toast_stack_hovered_) {
          item.hold_elapsed_ms += dt;
          if (item.hold_elapsed_ms >= kToastHoldMs) {
            item.closing = true;
            item.close_ms = now;
          }
        }
      }
      item.cur_y += (item.target_y - item.cur_y) * smooth_k;
      if (std::fabs(item.target_y - item.cur_y) < 0.35) {
        item.cur_y = item.target_y;
      }
      if (!item.closing) active_count++;
    } else {
      const double c_age = now - item.close_ms;
      const double t = std::clamp(c_age / kToastOutMs, 0.0, 1.0);
      const double ease = t * t * t;
      item.alpha = static_cast<float>(1.0 - ease);
      item.cur_y += (dt * 0.07 * scale);
    }
  }

  // Remove fully faded-out items
  const size_t before_sz = toasts_.size();
  toasts_.erase(
      std::remove_if(toasts_.begin(), toasts_.end(),
                     [](const ToastItem& it) { return it.closing && it.alpha <= 0.01f; }),
      toasts_.end());
  if (toasts_.size() != before_sz) {
    LayoutToastTargets(scale);
  }

  // Smoothly fade "Hide all" bar when >= 2 active notifications are stacked
  const float hide_target = (active_count >= 2) ? 1.0f : 0.0f;
  hide_all_alpha_ += static_cast<float>((hide_target - hide_all_alpha_) * smooth_k);
  if (std::fabs(hide_target - hide_all_alpha_) < 0.01f) {
    hide_all_alpha_ = hide_target;
  }

  if (toasts_.empty()) {
    hide_all_alpha_ = 0.0f;
    hide_all_rect_ = {0, 0, 0, 0};
    toast_stack_hovered_ = false;
    toast_hovered_id_ = 0;
    toast_close_hovered_id_ = 0;
    hide_all_hovered_ = false;
    KillTimer(toast_hwnd_, kToastAnimTimerId);
    ShowWindow(toast_hwnd_, SW_HIDE);
    return;
  }

  // Zero-CPU idle when user is hovering a settled stack (all cards at final Y & full alpha)
  if (toast_stack_hovered_ && std::fabs(hide_target - hide_all_alpha_) < 0.01f) {
    bool any_moving = false;
    for (const auto& it : toasts_) {
      if (it.closing || it.alpha < 0.995f || std::fabs(it.target_y - it.cur_y) > 0.35) {
        any_moving = true;
        break;
      }
    }
    if (!any_moving) return;
  }

  RenderToastStackLayered();
}

void BbblNativeOverlay::RenderToastStackLayered() {
  if (!toast_hwnd_ || toast_win_w_ <= 0 || toast_win_h_ <= 0) return;
  const float scale = GetDpiScale();
  EnsureCachedFonts(scale);

  HDC screen_dc = GetDC(nullptr);
  if (!screen_dc) return;
  HDC mem_dc = CreateCompatibleDC(screen_dc);
  if (!mem_dc) {
    ReleaseDC(nullptr, screen_dc);
    return;
  }

  BITMAPINFO bmi = {};
  bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bmi.bmiHeader.biWidth = toast_win_w_;
  bmi.bmiHeader.biHeight = -toast_win_h_;  // top-down 32-bit DIB
  bmi.bmiHeader.biPlanes = 1;
  bmi.bmiHeader.biBitCount = 32;
  bmi.bmiHeader.biCompression = BI_RGB;

  void* bits = nullptr;
  HBITMAP dib = CreateDIBSection(mem_dc, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
  if (dib && bits) {
    std::memset(bits, 0, static_cast<size_t>(toast_win_w_) * static_cast<size_t>(toast_win_h_) * 4);
    HGDIOBJ old_bmp = SelectObject(mem_dc, dib);

    {
      Gdiplus::Graphics g(mem_dc);
      g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
      g.SetCompositingMode(Gdiplus::CompositingModeSourceOver);
      g.SetCompositingQuality(Gdiplus::CompositingQualityHighQuality);
      g.SetPixelOffsetMode(Gdiplus::PixelOffsetModeHighQuality);
      g.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);
      PaintToastStack(g, toast_win_w_, toast_win_h_, scale);
    }

    POINT pt_src = {0, 0};
    POINT pt_dst = {toast_win_x_, toast_win_y_};
    SIZE sz = {toast_win_w_, toast_win_h_};
    BLENDFUNCTION bf = {};
    bf.BlendOp = AC_SRC_OVER;
    bf.BlendFlags = 0;
    bf.SourceConstantAlpha = 255;
    bf.AlphaFormat = AC_SRC_ALPHA;

    UpdateLayeredWindow(toast_hwnd_, screen_dc, &pt_dst, &sz, mem_dc, &pt_src, 0, &bf, ULW_ALPHA);

    SelectObject(mem_dc, old_bmp);
    DeleteObject(dib);
  }

  DeleteDC(mem_dc);
  ReleaseDC(nullptr, screen_dc);
}

void BbblNativeOverlay::PaintToastStack(Gdiplus::Graphics& g, int w, int /*h*/, float scale) {
  const int sh_pad = S(kShadowPad, scale);
  const int card_x = sh_pad;
  const int card_w = w - (sh_pad * 2);
  const int card_h = S(kToastCardH, scale);
  const int radius = S(14, scale);
  const int pad = S(14, scale);
  const int icon_sz = S(44, scale);
  const int close_sz = S(22, scale);

  double topmost_y = 1e9;
  int visible_active = 0;
  for (auto& item : toasts_) {
    if (!item.closing) {
      visible_active++;
      if (item.cur_y < topmost_y) {
        topmost_y = item.cur_y;
      }
    }
  }

  // 1. Telegram Desktop-style "Hide all" pill bar right above the topmost card (when >= 2 stacked)
  if (hide_all_alpha_ > 0.02f && topmost_y < 1e8) {
    const int bar_h = S(kHideAllH, scale);
    const int bar_y = static_cast<int>(std::lround(topmost_y)) - S(kHideAllGap, scale) - bar_h;
    hide_all_rect_ = {card_x, bar_y, card_x + card_w, bar_y + bar_h};

    FillRoundRect(g,
                  static_cast<Gdiplus::REAL>(card_x - 2),
                  static_cast<Gdiplus::REAL>(bar_y + 2),
                  static_cast<Gdiplus::REAL>(card_w + 4),
                  static_cast<Gdiplus::REAL>(bar_h + 4),
                  static_cast<Gdiplus::REAL>(S(12, scale)),
                  WithAlpha(Gdiplus::Color(70, 0, 0, 0), hide_all_alpha_));

    const Gdiplus::Color bar_bg = WithAlpha(
        hide_all_hovered_ ? Gdiplus::Color(250, 38, 38, 46) : Gdiplus::Color(246, 20, 20, 24),
        hide_all_alpha_);
    const Gdiplus::Color bar_bd = WithAlpha(
        hide_all_hovered_ ? Gdiplus::Color(255, 86, 86, 100) : Gdiplus::Color(255, 48, 48, 58),
        hide_all_alpha_);
    FillRoundRect(g,
                  static_cast<Gdiplus::REAL>(card_x) + 0.5f,
                  static_cast<Gdiplus::REAL>(bar_y) + 0.5f,
                  static_cast<Gdiplus::REAL>(card_w) - 1.0f,
                  static_cast<Gdiplus::REAL>(bar_h) - 1.0f,
                  static_cast<Gdiplus::REAL>(S(11, scale)),
                  bar_bg,
                  &bar_bd,
                  1.0f);

    Gdiplus::StringFormat center_fmt;
    center_fmt.SetAlignment(Gdiplus::StringAlignmentCenter);
    center_fmt.SetLineAlignment(Gdiplus::StringAlignmentCenter);
    Gdiplus::SolidBrush txt_brush(WithAlpha(
        hide_all_hovered_ ? Gdiplus::Color(255, 255, 255, 255) : Gdiplus::Color(255, 224, 224, 232),
        hide_all_alpha_));
    Gdiplus::RectF bar_rf(static_cast<Gdiplus::REAL>(card_x), static_cast<Gdiplus::REAL>(bar_y),
                          static_cast<Gdiplus::REAL>(card_w), static_cast<Gdiplus::REAL>(bar_h));
    std::wstring hide_label = (visible_active >= 2)
        ? (L"Hide all (" + std::to_wstring(visible_active) + L")")
        : L"Hide all";
    if (fonts_.toast_hide_all) {
      g.DrawString(hide_label.c_str(), -1, fonts_.toast_hide_all.get(), bar_rf, &center_fmt, &txt_brush);
    }
  } else {
    hide_all_rect_ = {0, 0, 0, 0};
  }

  // 2. Render each stacked notification card (oldest first, newest on top)
  Gdiplus::StringFormat center_fmt;
  center_fmt.SetAlignment(Gdiplus::StringAlignmentCenter);
  center_fmt.SetLineAlignment(Gdiplus::StringAlignmentCenter);

  for (auto& item : toasts_) {
    const float a = std::clamp(item.alpha, 0.0f, 1.0f);
    if (a <= 0.01f) continue;

    const int cy = static_cast<int>(std::lround(item.cur_y));
    item.card_rect = {card_x, cy, card_x + card_w, cy + card_h};
    const bool card_hov = (toast_hovered_id_ == item.id);
    const bool close_hov = (toast_close_hovered_id_ == item.id);

    // 2-pass soft ambient drop shadow so card floats crisply over light & dark desktops
    FillRoundRect(g,
                  static_cast<Gdiplus::REAL>(card_x - 3),
                  static_cast<Gdiplus::REAL>(cy + 3),
                  static_cast<Gdiplus::REAL>(card_w + 6),
                  static_cast<Gdiplus::REAL>(card_h + 6),
                  static_cast<Gdiplus::REAL>(radius + 3),
                  WithAlpha(Gdiplus::Color(46, 0, 0, 0), a));
    FillRoundRect(g,
                  static_cast<Gdiplus::REAL>(card_x - 1),
                  static_cast<Gdiplus::REAL>(cy + 2),
                  static_cast<Gdiplus::REAL>(card_w + 2),
                  static_cast<Gdiplus::REAL>(card_h + 2),
                  static_cast<Gdiplus::REAL>(radius + 1),
                  WithAlpha(Gdiplus::Color(68, 0, 0, 0), a));

    const Gdiplus::Color bg = WithAlpha(
        card_hov ? Gdiplus::Color(252, 28, 28, 34) : Gdiplus::Color(248, 19, 19, 23), a);
    const Gdiplus::Color accent = WithAlpha(
        item.is_error ? Gdiplus::Color(255, 239, 68, 68) : Gdiplus::Color(255, 255, 255, 255), a);
    const Gdiplus::Color border = WithAlpha(
        item.is_error
            ? Gdiplus::Color(230, 239, 68, 68)
            : (card_hov ? Gdiplus::Color(255, 82, 82, 96) : Gdiplus::Color(255, 48, 48, 58)),
        a);

    Gdiplus::GraphicsPath card_path;
    AddRoundRectPath(card_path,
                     static_cast<Gdiplus::REAL>(card_x) + 0.5f,
                     static_cast<Gdiplus::REAL>(cy) + 0.5f,
                     static_cast<Gdiplus::REAL>(card_w) - 1.0f,
                     static_cast<Gdiplus::REAL>(card_h) - 1.0f,
                     static_cast<Gdiplus::REAL>(radius));

    Gdiplus::SolidBrush bg_brush(bg);
    g.FillPath(&bg_brush, &card_path);

    // Subtle top edge highlight sheen
    {
      Gdiplus::GraphicsState st_top = g.Save();
      g.SetClip(&card_path);
      Gdiplus::Pen sheen_pen(WithAlpha(Gdiplus::Color(28, 255, 255, 255), a), 1.0f);
      g.DrawLine(&sheen_pen, card_x + radius, cy + 1, card_x + card_w - radius, cy + 1);
      g.Restore(st_top);
    }

    // Left circular avatar (real user PFP like Telegram Desktop, or sender initial fallback)
    const int icon_x = card_x + pad;
    const int icon_y = cy + (card_h - S(3, scale) - icon_sz) / 2;
    const Gdiplus::Color badge_bg = WithAlpha(
        item.is_error ? Gdiplus::Color(60, 239, 68, 68) : Gdiplus::Color(255, 34, 34, 42), a);
    const Gdiplus::Color badge_bd = WithAlpha(
        item.is_error ? Gdiplus::Color(190, 239, 68, 68) : Gdiplus::Color(255, 76, 76, 92), a);
    Gdiplus::SolidBrush badge_brush(badge_bg);
    Gdiplus::Pen badge_pen(badge_bd, 1.1f);
    g.FillEllipse(&badge_brush, icon_x, icon_y, icon_sz, icon_sz);

    if (!item.is_error && item.avatar_bmp && item.avatar_bmp->GetLastStatus() == Gdiplus::Ok) {
      Gdiplus::GraphicsState av_st = g.Save();
      Gdiplus::GraphicsPath av_clip;
      av_clip.AddEllipse(static_cast<Gdiplus::REAL>(icon_x),
                         static_cast<Gdiplus::REAL>(icon_y),
                         static_cast<Gdiplus::REAL>(icon_sz),
                         static_cast<Gdiplus::REAL>(icon_sz));
      g.SetClip(&av_clip);
      g.SetInterpolationMode(Gdiplus::InterpolationModeHighQualityBicubic);

      Gdiplus::ColorMatrix cm = {
          1.0f, 0.0f, 0.0f, 0.0f, 0.0f,
          0.0f, 1.0f, 0.0f, 0.0f, 0.0f,
          0.0f, 0.0f, 1.0f, 0.0f, 0.0f,
          0.0f, 0.0f, 0.0f, a,    0.0f,
          0.0f, 0.0f, 0.0f, 0.0f, 1.0f,
      };
      Gdiplus::ImageAttributes img_attr;
      img_attr.SetColorMatrix(&cm, Gdiplus::ColorMatrixFlagsDefault, Gdiplus::ColorAdjustTypeBitmap);

      Gdiplus::Rect dst_rc(icon_x, icon_y, icon_sz, icon_sz);
      g.DrawImage(item.avatar_bmp.get(),
                  dst_rc,
                  0,
                  0,
                  static_cast<int>(item.avatar_bmp->GetWidth()),
                  static_cast<int>(item.avatar_bmp->GetHeight()),
                  Gdiplus::UnitPixel,
                  &img_attr);
      g.Restore(av_st);
      g.DrawEllipse(&badge_pen, icon_x, icon_y, icon_sz, icon_sz);
    } else {
      g.DrawEllipse(&badge_pen, icon_x, icon_y, icon_sz, icon_sz);
      std::wstring badge_char = item.is_error ? L"!" : L"B";
      if (!item.is_error) {
        for (wchar_t ch : item.title) {
          if ((ch >= L'A' && ch <= L'Z') || (ch >= L'a' && ch <= L'z') || (ch >= L'0' && ch <= L'9') || (ch >= 0x0600 && ch <= 0x06FF)) {
            if (ch >= L'a' && ch <= L'z') ch = static_cast<wchar_t>(ch - L'a' + L'A');
            badge_char = std::wstring(1, ch);
            break;
          }
        }
      }
      Gdiplus::SolidBrush accent_brush(accent);
      Gdiplus::RectF badge_rc(static_cast<Gdiplus::REAL>(icon_x),
                              static_cast<Gdiplus::REAL>(icon_y),
                              static_cast<Gdiplus::REAL>(icon_sz),
                              static_cast<Gdiplus::REAL>(icon_sz));
      if (fonts_.toast_badge) {
        g.DrawString(badge_char.c_str(), -1, fonts_.toast_badge.get(), badge_rc, &center_fmt, &accent_brush);
      }
    }
    if (!item.is_error) {
      const int dot_sz = S(10, scale);
      const int dot_x = icon_x + icon_sz - dot_sz + S(1, scale);
      const int dot_y = icon_y + icon_sz - dot_sz + S(1, scale);
      Gdiplus::SolidBrush dot_ring(bg);
      Gdiplus::SolidBrush dot_fill(WithAlpha(Gdiplus::Color(255, 34, 197, 94), a));
      g.FillEllipse(&dot_ring, dot_x - 2, dot_y - 2, dot_sz + 4, dot_sz + 4);
      g.FillEllipse(&dot_fill, dot_x, dot_y, dot_sz, dot_sz);
    }

    // Close button (top-right)
    item.close_rect = {
        card_x + card_w - pad - close_sz,
        cy + S(11, scale),
        card_x + card_w - pad,
        cy + S(11, scale) + close_sz};
    if (close_hov) {
      FillRoundRect(g,
                    static_cast<Gdiplus::REAL>(item.close_rect.left),
                    static_cast<Gdiplus::REAL>(item.close_rect.top),
                    static_cast<Gdiplus::REAL>(close_sz),
                    static_cast<Gdiplus::REAL>(close_sz),
                    static_cast<Gdiplus::REAL>(S(7, scale)),
                    WithAlpha(Gdiplus::Color(255, 54, 54, 66), a));
    }
    Gdiplus::SolidBrush muted_brush(WithAlpha(Gdiplus::Color(255, 146, 146, 162), a));
    Gdiplus::SolidBrush close_brush(WithAlpha(
        close_hov ? Gdiplus::Color(255, 255, 255, 255) : Gdiplus::Color(255, 146, 146, 162), a));
    Gdiplus::RectF close_rf(static_cast<Gdiplus::REAL>(item.close_rect.left),
                            static_cast<Gdiplus::REAL>(item.close_rect.top),
                            static_cast<Gdiplus::REAL>(close_sz),
                            static_cast<Gdiplus::REAL>(close_sz));
    if (fonts_.toast_close) {
      g.DrawString(L"\u2715", -1, fonts_.toast_close.get(), close_rf, &center_fmt, &close_brush);
    }

    // Text region
    const int text_x = icon_x + icon_sz + S(12, scale);
    const int text_w = (card_x + card_w) - text_x - pad - close_sz - S(6, scale);

    const bool title_rtl = ContainsRtlChars(item.title);
    Gdiplus::Font* title_font = title_rtl ? fonts_.toast_title_fa.get() : fonts_.toast_title_en.get();
    Gdiplus::SolidBrush white_brush(WithAlpha(Gdiplus::Color(255, 255, 255, 255), a));
    Gdiplus::StringFormat title_fmt;
    title_fmt.SetTrimming(Gdiplus::StringTrimmingEllipsisCharacter);
    title_fmt.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap |
                             (title_rtl ? Gdiplus::StringFormatFlagsDirectionRightToLeft : 0));
    if (title_rtl) title_fmt.SetAlignment(Gdiplus::StringAlignmentFar);

    const int time_w = S(42, scale);
    Gdiplus::RectF title_rc(static_cast<Gdiplus::REAL>(text_x),
                            static_cast<Gdiplus::REAL>(cy + S(13, scale)),
                            static_cast<Gdiplus::REAL>(text_w - time_w),
                            static_cast<Gdiplus::REAL>(S(22, scale)));
    if (title_font) {
      g.DrawString(item.title.c_str(), -1, title_font, title_rc, &title_fmt, &white_brush);
    }

    Gdiplus::StringFormat right_fmt;
    right_fmt.SetAlignment(Gdiplus::StringAlignmentFar);
    Gdiplus::RectF time_rc(static_cast<Gdiplus::REAL>(text_x + text_w - time_w),
                           static_cast<Gdiplus::REAL>(cy + S(15, scale)),
                           static_cast<Gdiplus::REAL>(time_w),
                           static_cast<Gdiplus::REAL>(S(18, scale)));
    if (fonts_.toast_time) {
      g.DrawString(item.time_text.c_str(), -1, fonts_.toast_time.get(), time_rc, &right_fmt, &muted_brush);
    }

    // Body (2-line wrapped, RTL-aware)
    const bool body_rtl = ContainsRtlChars(item.body);
    Gdiplus::Font* body_font = body_rtl ? fonts_.toast_body_fa.get() : fonts_.toast_body_en.get();
    Gdiplus::SolidBrush sec_brush(WithAlpha(Gdiplus::Color(255, 196, 196, 208), a));
    Gdiplus::StringFormat body_fmt;
    body_fmt.SetTrimming(Gdiplus::StringTrimmingEllipsisWord);
    if (body_rtl) {
      body_fmt.SetFormatFlags(Gdiplus::StringFormatFlagsDirectionRightToLeft);
      body_fmt.SetAlignment(Gdiplus::StringAlignmentFar);
    }
    Gdiplus::RectF body_rc(static_cast<Gdiplus::REAL>(text_x),
                           static_cast<Gdiplus::REAL>(cy + S(37, scale)),
                           static_cast<Gdiplus::REAL>(text_w + close_sz),
                           static_cast<Gdiplus::REAL>(S(42, scale)));
    if (body_font) {
      g.DrawString(item.body.c_str(), -1, body_font, body_rc, &body_fmt, &sec_brush);
    }

    // Bottom progress bar clipped cleanly inside card rounded rect
    double remain = 1.0 - (item.hold_elapsed_ms / kToastHoldMs);
    remain = std::clamp(remain, 0.0, 1.0);
    const int bar_h = std::max(2, S(2, scale));
    const int bar_w = static_cast<int>(std::lround(static_cast<double>(card_w) * remain));
    if (bar_w > 0) {
      Gdiplus::GraphicsState st = g.Save();
      g.SetClip(&card_path);
      Gdiplus::SolidBrush bar_brush(WithAlpha(
          item.is_error ? Gdiplus::Color(220, 239, 68, 68) : Gdiplus::Color(210, 255, 255, 255), a));
      g.FillRectangle(&bar_brush, card_x, cy + card_h - bar_h, bar_w, bar_h);
      g.Restore(st);
    }

    // Crisp 1px rounded card border on top
    Gdiplus::Pen border_pen(border, 1.0f);
    g.DrawPath(&border_pen, &card_path);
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
    case kMsgDispatchDartAction:
      DrainPendingActions();
      return 0;
    case WM_TIMER:
      if (wp == kToastAnimTimerId) {
        TickToastAnimation();
        return 0;
      }
      break;
    case WM_ERASEBKGND:
      return 1;
    case WM_MOUSEMOVE: {
      int x = static_cast<int>(static_cast<short>(LOWORD(lp)));
      int y = static_cast<int>(static_cast<short>(HIWORD(lp)));
      bool hide_hov = (hide_all_alpha_ > 0.2f) && PointInRect(x, y, hide_all_rect_);
      int card_id = 0;
      int close_id = 0;
      if (!hide_hov) {
        for (int i = static_cast<int>(toasts_.size()) - 1; i >= 0; --i) {
          const auto& item = toasts_[static_cast<size_t>(i)];
          if (item.closing) continue;
          if (PointInRect(x, y, item.card_rect)) {
            card_id = item.id;
            if (PointInRect(x, y, item.close_rect)) {
              close_id = item.id;
            }
            break;
          }
        }
      }
      bool any_hov = hide_hov || (card_id != 0);
      if (any_hov != toast_stack_hovered_ ||
          hide_hov != hide_all_hovered_ ||
          card_id != toast_hovered_id_ ||
          close_id != toast_close_hovered_id_) {
        toast_stack_hovered_ = any_hov;
        hide_all_hovered_ = hide_hov;
        toast_hovered_id_ = card_id;
        toast_close_hovered_id_ = close_id;
        TRACKMOUSEEVENT tme = {sizeof(tme), TME_LEAVE, hwnd, 0};
        TrackMouseEvent(&tme);
        RenderToastStackLayered();
      }
      return 0;
    }
    case WM_MOUSELEAVE:
      toast_stack_hovered_ = false;
      hide_all_hovered_ = false;
      toast_hovered_id_ = 0;
      toast_close_hovered_id_ = 0;
      toast_last_tick_ms_ = NowMs();
      RenderToastStackLayered();
      return 0;
    case WM_LBUTTONUP: {
      int x = static_cast<int>(static_cast<short>(LOWORD(lp)));
      int y = static_cast<int>(static_cast<short>(HIWORD(lp)));
      if (hide_all_alpha_ > 0.2f && PointInRect(x, y, hide_all_rect_)) {
        DismissAllToasts();
        return 0;
      }
      for (int i = static_cast<int>(toasts_.size()) - 1; i >= 0; --i) {
        const auto& item = toasts_[static_cast<size_t>(i)];
        if (item.closing) continue;
        if (PointInRect(x, y, item.card_rect)) {
          if (PointInRect(x, y, item.close_rect)) {
            DismissToastById(item.id);
          } else {
            DismissToastById(item.id);
            QueueActionToDart(hwnd, "onToastClicked", "open_app");
          }
          return 0;
        }
      }
      return 0;
    }
    default:
      break;
  }
  return DefWindowProcW(hwnd, msg, wp, lp);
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
  EnsureCachedFonts(scale);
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
  tray_pressed_action_.clear();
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
    if (GetCapture() == tray_hwnd_) {
      ReleaseCapture();
    }
    tray_hovered_action_.clear();
    tray_pressed_action_.clear();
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
    case kMsgDispatchDartAction:
      DrainPendingActions();
      return 0;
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
      if (w > 0 && h > 0) {
        HDC mem_dc = CreateCompatibleDC(hdc);
        if (mem_dc) {
          HBITMAP mem_bmp = CreateCompatibleBitmap(hdc, w, h);
          if (mem_bmp) {
            HGDIOBJ old_bmp = SelectObject(mem_dc, mem_bmp);
            PaintTray(mem_dc, w, h);
            BitBlt(hdc, 0, 0, w, h, mem_dc, 0, 0, SRCCOPY);
            SelectObject(mem_dc, old_bmp);
            DeleteObject(mem_bmp);
          }
          DeleteDC(mem_dc);
        }
      }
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
    case WM_LBUTTONDBLCLK:
    case WM_LBUTTONDOWN: {
      int x = static_cast<int>(static_cast<short>(LOWORD(lp)));
      int y = static_cast<int>(static_cast<short>(HIWORD(lp)));
      std::string pressed;
      for (const auto& item : tray_hits_) {
        if (PointInRect(x, y, item.rect)) {
          pressed = item.action;
          break;
        }
      }
      if (!pressed.empty()) {
        tray_pressed_action_ = pressed;
        SetCapture(hwnd);
        InvalidateRect(hwnd, nullptr, FALSE);
      }
      return 0;
    }
    case WM_CAPTURECHANGED:
      if (!tray_pressed_action_.empty()) {
        tray_pressed_action_.clear();
        InvalidateRect(hwnd, nullptr, FALSE);
      }
      return 0;
    case WM_LBUTTONUP: {
      int x = static_cast<int>(static_cast<short>(LOWORD(lp)));
      int y = static_cast<int>(static_cast<short>(HIWORD(lp)));
      std::string was_pressed = tray_pressed_action_;
      tray_pressed_action_.clear();
      if (GetCapture() == hwnd) {
        ReleaseCapture();
      }
      std::string target;
      for (const auto& item : tray_hits_) {
        if (PointInRect(x, y, item.rect)) {
          target = item.action;
          break;
        }
      }
      if (!target.empty() && (was_pressed.empty() || was_pressed == target)) {
        // Instant 0ms optimistic visual flip before notifying Dart asynchronously
        ApplyOptimisticTrayAction(target);
        if (target == "show_app" || target == "quit_app") {
          HideTrayPopover();
        } else {
          InvalidateRect(hwnd, nullptr, FALSE);
        }
        QueueActionToDart(hwnd, "onTrayAction", target);
      } else {
        InvalidateRect(hwnd, nullptr, FALSE);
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
  EnsureCachedFonts(scale);
  const int p = S(12, scale);

  Gdiplus::Graphics g(hdc);
  g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
  g.SetCompositingQuality(Gdiplus::CompositingQualityHighQuality);
  g.SetPixelOffsetMode(Gdiplus::PixelOffsetModeHighQuality);
  g.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);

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

  Gdiplus::Font* sub_font = ContainsRtlChars(tray_state_.subtitle)
      ? fonts_.tray_sub_fa.get()
      : fonts_.tray_sub_en.get();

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
  g.DrawString(L"BBBL", -1, fonts_.tray_title.get(), title_rc, &left_vcenter, &white_brush);

  // Connected / Offline pill
  int pill_w = S(82, scale);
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
  g.DrawString(tray_state_.connected ? L"Connected" : L"Offline", -1, fonts_.tray_pill.get(), pill_rc, &center_fmt, &dot_brush);

  // Subtitle
  Gdiplus::RectF sub_rc(static_cast<Gdiplus::REAL>(p + S(14, scale)),
                        static_cast<Gdiplus::REAL>(p + S(38, scale)),
                        static_cast<Gdiplus::REAL>(w - p * 2 - S(28, scale)),
                        static_cast<Gdiplus::REAL>(S(20, scale)));
  g.DrawString(tray_state_.subtitle.c_str(), -1, sub_font, sub_rc, &left_vcenter, &sec_brush);

  // Primary action button inside top card
  auto draw_button = [&](const std::string& key,
                         const wchar_t* label,
                         Gdiplus::Color fill,
                         Gdiplus::Color bd,
                         Gdiplus::Color txt) {
    for (const auto& item : tray_hits_) {
      if (item.action != key) continue;
      bool pressed = (tray_pressed_action_ == key);
      bool hov = (tray_hovered_action_ == key);
      int delta = pressed ? -18 : (hov ? 14 : 0);
      Gdiplus::Color f(255,
          static_cast<BYTE>(std::clamp(static_cast<int>(fill.GetR()) + delta, 0, 255)),
          static_cast<BYTE>(std::clamp(static_cast<int>(fill.GetG()) + delta, 0, 255)),
          static_cast<BYTE>(std::clamp(static_cast<int>(fill.GetB()) + delta, 0, 255)));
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
      g.DrawString(label, -1, fonts_.tray_btn.get(), rf, &center_fmt, &tb);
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
      bool pressed = (tray_pressed_action_ == key);
      bool hov = (tray_hovered_action_ == key);
      if (pressed || hov) {
        Gdiplus::Color rbg = pressed
            ? Gdiplus::Color(255, 40, 40, 48)
            : Gdiplus::Color(255, 30, 30, 36);
        FillRoundRect(g,
                      static_cast<Gdiplus::REAL>(item.rect.left),
                      static_cast<Gdiplus::REAL>(item.rect.top),
                      static_cast<Gdiplus::REAL>(item.rect.right - item.rect.left),
                      static_cast<Gdiplus::REAL>(item.rect.bottom - item.rect.top),
                      static_cast<Gdiplus::REAL>(S(9, scale)),
                      rbg);
      }
      Gdiplus::RectF lbl_rc(static_cast<Gdiplus::REAL>(item.rect.left + S(10, scale)),
                            static_cast<Gdiplus::REAL>(item.rect.top),
                            static_cast<Gdiplus::REAL>(S(180, scale)),
                            static_cast<Gdiplus::REAL>(item.rect.bottom - item.rect.top));
      g.DrawString(label, -1, fonts_.tray_row.get(), lbl_rc, &left_vcenter, &white_brush);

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
      bool pressed = (tray_pressed_action_ == key);
      bool hov = (tray_hovered_action_ == key);
      if (highlighted || hov || pressed) {
        Gdiplus::Color rbg = pressed
            ? Gdiplus::Color(255, 44, 44, 54)
            : (hov ? Gdiplus::Color(255, 32, 32, 38) : Gdiplus::Color(255, 22, 22, 28));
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
      g.DrawString(label, -1, fonts_.tray_row.get(), lbl_rc, &left_vcenter, &white_brush);

      if (!right_text.empty()) {
        Gdiplus::RectF val_rc(static_cast<Gdiplus::REAL>(item.rect.left + S(140, scale)),
                              static_cast<Gdiplus::REAL>(item.rect.top),
                              static_cast<Gdiplus::REAL>((item.rect.right - item.rect.left) - S(150, scale)),
                              static_cast<Gdiplus::REAL>(item.rect.bottom - item.rect.top));
        g.DrawString(right_text.c_str(), -1,
                     mono ? fonts_.tray_mono.get() : fonts_.tray_row.get(),
                     val_rc, &right_vcenter, &cyan_brush);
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


void BbblNativeOverlay::NotifyFilesDropped(const std::vector<std::string>& paths) {
  if (!channel_ || paths.empty()) return;
  flutter::EncodableList list;
  list.reserve(paths.size());
  for (const auto& p : paths) {
    list.emplace_back(p);
  }
  flutter::EncodableMap payload;
  payload[flutter::EncodableValue("paths")] = flutter::EncodableValue(std::move(list));
  channel_->InvokeMethod(
      "onFilesDropped",
      std::make_unique<flutter::EncodableValue>(std::move(payload)));
}
