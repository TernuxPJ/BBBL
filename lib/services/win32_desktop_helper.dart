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

typedef _GetForegroundWindowNative = IntPtr Function();
typedef _GetForegroundWindowDart = int Function();

typedef _GetWindowThreadProcessIdNative = Uint32 Function(
  IntPtr hWnd,
  Pointer<Uint32> lpdwProcessId,
);
typedef _GetWindowThreadProcessIdDart = int Function(
  int hWnd,
  Pointer<Uint32> lpdwProcessId,
);

typedef _GetCurrentProcessIdNative = Uint32 Function();
typedef _GetCurrentProcessIdDart = int Function();

typedef _IsWindowVisibleNative = Int32 Function(IntPtr hWnd);
typedef _IsWindowVisibleDart = int Function(int hWnd);

typedef _IsIconicNative = Int32 Function(IntPtr hWnd);
typedef _IsIconicDart = int Function(int hWnd);

/// Native Win32 geometry and foreground-focus helper for pixel-accurate positioning
/// of the taskbar tray popover, desktop notifications, and strict read-receipt gating.
class Win32DesktopHelper {
  Win32DesktopHelper._();

  static const int _spiGetWorkArea = 0x0030;

  static DynamicLibrary? _user32Lib;
  static DynamicLibrary? _kernel32Lib;

  static DynamicLibrary? _getUser32() {
    if (!Platform.isWindows) return null;
    try {
      return _user32Lib ??= DynamicLibrary.open('user32.dll');
    } catch (_) {
      return null;
    }
  }

  static DynamicLibrary? _getKernel32() {
    if (!Platform.isWindows) return null;
    try {
      return _kernel32Lib ??= DynamicLibrary.open('kernel32.dll');
    } catch (_) {
      return null;
    }
  }

  static double _dpiScale() {
    final user32 = _getUser32();
    if (user32 == null) return 1.0;
    try {
      final getDpi = user32
          .lookupFunction<_GetDpiForSystemNative, _GetDpiForSystemDart>(
        'GetDpiForSystem',
      );
      final dpi = getDpi();
      if (dpi >= 96 && dpi <= 480) return dpi / 96.0;
    } catch (_) {}
    return 1.0;
  }

  /// Returns `true` ONLY if a visible, non-minimized window belonging to THIS
  /// BBBL process is currently the OS foreground window.
  /// Used to guarantee read receipts are never sent while minimized to tray or
  /// while another application has focus.
  static bool isAppWindowForegroundAndVisible() {
    if (!Platform.isWindows) return true;
    final user32 = _getUser32();
    final kernel32 = _getKernel32();
    if (user32 == null || kernel32 == null) return false;
    final pidPtr = calloc<Uint32>();
    try {
      final getFg = user32.lookupFunction<_GetForegroundWindowNative,
          _GetForegroundWindowDart>('GetForegroundWindow');
      final fgHwnd = getFg();
      if (fgHwnd == 0) return false;

      final isVisible = user32
          .lookupFunction<_IsWindowVisibleNative, _IsWindowVisibleDart>(
        'IsWindowVisible',
      );
      if (isVisible(fgHwnd) == 0) return false;

      final isIconic =
          user32.lookupFunction<_IsIconicNative, _IsIconicDart>('IsIconic');
      if (isIconic(fgHwnd) != 0) return false;

      final getWinPid = user32.lookupFunction<_GetWindowThreadProcessIdNative,
          _GetWindowThreadProcessIdDart>('GetWindowThreadProcessId');
      getWinPid(fgHwnd, pidPtr);

      final getCurPid = kernel32.lookupFunction<_GetCurrentProcessIdNative,
          _GetCurrentProcessIdDart>('GetCurrentProcessId');
      return pidPtr.value == getCurPid();
    } catch (_) {
      return false;
    } finally {
      calloc.free(pidPtr);
    }
  }

  /// Returns the primary monitor's logical work area (excluding the Windows taskbar).
  static Rect getWorkAreaLogical() {
    final user32 = _getUser32();
    if (user32 == null) {
      return const Rect.fromLTWH(0, 0, 1920, 1040);
    }
    final rectPtr = calloc<_WinRect>();
    try {
      final spi = user32.lookupFunction<_SystemParametersInfoWNative,
          _SystemParametersInfoWDart>('SystemParametersInfoW');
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
    final user32 = _getUser32();
    if (user32 == null) return null;
    final ptPtr = calloc<_WinPoint>();
    try {
      final getCursor = user32
          .lookupFunction<_GetCursorPosNative, _GetCursorPosDart>(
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

  /// Calculates the exact position right above the Windows taskbar / tray icon.
  static Offset getTrayPopoverPosition(Size popoverSize) {
    final work = getWorkAreaLogical();
    final cursor = getCursorLogical();
    const margin = 10.0;

    double left;
    if (cursor != null) {
      left = cursor.dx - (popoverSize.width / 2);
      final minLeft = work.left + margin;
      final maxLeft = work.right - popoverSize.width - margin;
      if (left < minLeft) left = minLeft;
      if (left > maxLeft) left = maxLeft;
    } else {
      left = work.right - popoverSize.width - 14.0;
    }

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
    final left = (work.right - toastSize.width - margin)
        .clamp(work.left + margin, work.right);
    final top = (work.bottom - toastSize.height - margin)
        .clamp(work.top + margin, work.bottom);
    return Offset(left.toDouble(), top.toDouble());
  }
}
