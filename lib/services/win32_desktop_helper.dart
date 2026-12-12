import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:ui';
import 'package:ffi/ffi.dart';

final class _WinRect extends Struct {
  @Int32()
  external int left;
  @Int32()
  external int top;
  @Int32()
  external int right;
  @Int32()
  external int bottom;
}

final class _WinPoint extends Struct {
  @Int32()
  external int x;
  @Int32()
  external int y;
}

typedef _SystemParametersInfoWNative = Int32 Function(
  Uint32 uiAction,
  Uint32 uiParam,
  Pointer<Void> pvParam,
  Uint32 fWinIni,
);
typedef _SystemParametersInfoWDart = int Function(
  int uiAction,
  int uiParam,
  Pointer<Void> pvParam,
  int fWinIni,
);

typedef _GetCursorPosNative = Int32 Function(Pointer<_WinPoint> lpPoint);
typedef _GetCursorPosDart = int Function(Pointer<_WinPoint> lpPoint);

typedef _GetDpiForSystemNative = Uint32 Function();
typedef _GetDpiForSystemDart = int Function();

/// Native Win32 geometry helper for pixel-accurate positioning of the
/// OryvexVPN-style taskbar tray popover and Telegram-style desktop toast window.
class Win32DesktopHelper {
  Win32DesktopHelper._();

  static const int _spiGetWorkArea = 0x0030;

  static double _dpiScale() {
    if (!Platform.isWindows) return 1.0;
    try {
      final user32 = DynamicLibrary.open('user32.dll');
      final getDpi = user32.lookupFunction<_GetDpiForSystemNative, _GetDpiForSystemDart>(
        'GetDpiForSystem',
      );
      final dpi = getDpi();
      if (dpi >= 96 && dpi <= 480) return dpi / 96.0;
    } catch (_) {}
    return 1.0;
  }

  /// Returns the primary monitor's logical work area (excluding the Windows taskbar).
  static Rect getWorkAreaLogical() {
    if (!Platform.isWindows) {
      return const Rect.fromLTWH(0, 0, 1920, 1040);
    }
    final rectPtr = calloc<_WinRect>();
    try {
      final user32 = DynamicLibrary.open('user32.dll');
      final spi = user32.lookupFunction<_SystemParametersInfoWNative, _SystemParametersInfoWDart>(
        'SystemParametersInfoW',
      );
      final ok = spi(_spiGetWorkArea, 0, rectPtr.cast<Void>(), 0);
      if (ok != 0) {
        final scale = _dpiScale();
        return Rect.fromLTRB(
          rectPtr.ref.left / scale,
          rectPtr.ref.top / scale,
          rectPtr.ref.right / scale,
          rectPtr.ref.bottom / scale,
        );
      }
    } catch (_) {
    } finally {
      calloc.free(rectPtr);
    }
    return const Rect.fromLTWH(0, 0, 1920, 1040);
  }

  /// Returns the current cursor position in logical pixels.
  static Offset? getCursorLogical() {
    if (!Platform.isWindows) return null;
    final ptPtr = calloc<_WinPoint>();
    try {
      final user32 = DynamicLibrary.open('user32.dll');
      final getCursor = user32.lookupFunction<_GetCursorPosNative, _GetCursorPosDart>(
        'GetCursorPos',
      );
      if (getCursor(ptPtr) != 0) {
        final scale = _dpiScale();
        return Offset(ptPtr.ref.x / scale, ptPtr.ref.y / scale);
      }
    } catch (_) {
    } finally {
      calloc.free(ptPtr);
    }
    return null;
  }

  /// Calculates the exact OryvexVPN-style position right above the Windows taskbar / tray icon.
  static Offset getTrayPopoverPosition(Size popoverSize) {
    final work = getWorkAreaLogical();
    final cursor = getCursorLogical();
    const margin = 10.0;

    double left;
    if (cursor != null) {
      // Center horizontally over the clicked tray icon, clamped inside the work area
      left = cursor.dx - (popoverSize.width / 2);
      final minLeft = work.left + margin;
      final maxLeft = work.right - popoverSize.width - margin;
      if (left < minLeft) left = minLeft;
      if (left > maxLeft) left = maxLeft;
    } else {
      left = work.right - popoverSize.width - 14.0;
    }

    // Place cleanly just above the taskbar (bottom of work area)
    double top = work.bottom - popoverSize.height - margin;
    if (top < work.top + margin) {
      top = work.top + margin;
    }

    return Offset(left, top);
  }

  /// Calculates the exact Telegram Desktop-style bottom-right desktop toast position.
  static Offset getBottomRightToastPosition(Size toastSize) {
    final work = getWorkAreaLogical();
    const margin = 16.0;
    final left = (work.right - toastSize.width - margin).clamp(work.left + margin, work.right);
    final top = (work.bottom - toastSize.height - margin).clamp(work.top + margin, work.bottom);
    return Offset(left.toDouble(), top.toDouble());
  }
}
