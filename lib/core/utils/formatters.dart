import 'package:intl/intl.dart';

/// Formatting utilities for sizes, timestamps, and live countdowns.
class BbblFormatters {
  BbblFormatters._();

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = <String>['B', 'KB', 'MB', 'GB', 'TB'];
    var value = bytes.toDouble();
    var unitIndex = 0;
    while (value >= 1024.0 && unitIndex < units.length - 1) {
      value /= 1024.0;
      unitIndex++;
    }
    final decimals = unitIndex == 0 ? 0 : (value >= 100 ? 1 : 2);
    return '${value.toStringAsFixed(decimals)} ${units[unitIndex]}';
  }

  static String formatPercent(double percent) {
    if (percent <= 0) return '0.00%';
    if (percent < 0.01) return '<0.01%';
    if (percent < 1) return '${percent.toStringAsFixed(3)}%';
    return '${percent.toStringAsFixed(2)}%';
  }

  static String formatMessageTime(DateTime utcTime) {
    final local = utcTime.toLocal();
    return DateFormat('HH:mm').format(local);
  }

  static String formatScheduleDateTime(DateTime utcTime) {
    final local = utcTime.toLocal();
    final now = DateTime.now();
    final isToday =
        local.year == now.year && local.month == now.month && local.day == now.day;
    final tomorrow = now.add(const Duration(days: 1));
    final isTomorrow = local.year == tomorrow.year &&
        local.month == tomorrow.month &&
        local.day == tomorrow.day;
    final clock = DateFormat('HH:mm').format(local);
    if (isToday) return 'Today, $clock';
    if (isTomorrow) return 'Tomorrow, $clock';
    return DateFormat('MMM d, HH:mm').format(local);
  }

  static String formatEndsIn(DateTime targetUtc) {
    final diff = targetUtc.toUtc().difference(DateTime.now().toUtc());
    if (diff.isNegative || diff.inSeconds <= 0) {
      final ago = diff.abs();
      if (ago.inSeconds < 60) return 'Ended just now';
      if (ago.inMinutes < 60) return 'Ended ${ago.inMinutes}m ago';
      if (ago.inHours < 24) return 'Ended ${ago.inHours}h ago';
      return 'Ended ${ago.inDays}d ago';
    }
    if (diff.inDays > 0) {
      final hours = diff.inHours % 24;
      return 'Ends in ${diff.inDays}d ${hours}h';
    }
    if (diff.inHours > 0) {
      final mins = diff.inMinutes % 60;
      return 'Ends in ${diff.inHours}h ${mins}m';
    }
    if (diff.inMinutes > 0) {
      final secs = diff.inSeconds % 60;
      return 'Ends in ${diff.inMinutes}m ${secs}s';
    }
    return 'Ends in ${diff.inSeconds}s';
  }

  static String formatCountdown(DateTime targetUtc) {
    final diff = targetUtc.toUtc().difference(DateTime.now().toUtc());
    if (diff.isNegative || diff.inSeconds < 5) return 'Ended';
    if (diff.inDays > 0) {
      final hours = diff.inHours % 24;
      return '${diff.inDays}d ${hours}h';
    }
    if (diff.inHours > 0) {
      final mins = diff.inMinutes % 60;
      return '${diff.inHours}h ${mins}m';
    }
    if (diff.inMinutes > 0) {
      final secs = diff.inSeconds % 60;
      return '${diff.inMinutes}m ${secs}s';
    }
    return '${diff.inSeconds}s';
  }

  static String formatRelativeLastSeen(DateTime lastSeenUtc) {
    final diff = DateTime.now().toUtc().difference(lastSeenUtc.toUtc());
    if (diff.inSeconds < 45) return 'just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }
}
