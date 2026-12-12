import '../models/user_presence.dart';

/// Parsed result from a natural-language voice or text status update (EN + FA).
class ParsedVoiceStatus {
  const ParsedVoiceStatus({
    required this.status,
    required this.location,
    required this.customNote,
    this.returnAt,
  });

  final PresenceStatus status;
  final String location;
  final String customNote;
  final DateTime? returnAt;
}

/// Bilingual English & Persian natural-language parser for presence updates.
/// Examples:
/// - "Going to the kitchen, back in 15 minutes"
/// - "Playing Valorant right now"
/// - "میرم آشپزخونه ۱۰ دقیقه دیگه برمیگردم"
/// - "مشغولم تا ۳۰ دقیقه دیگه"
class VoiceStatusParser {
  VoiceStatusParser._();

  static ParsedVoiceStatus parse(String transcript) {
    final cleaned = transcript.trim();
    final lower = _normalizePersianDigits(cleaned.toLowerCase());

    final returnMinutes = _extractReturnMinutes(lower);
    final returnAt = returnMinutes != null
        ? DateTime.now().toUtc().add(Duration(minutes: returnMinutes))
        : null;

    var status = PresenceStatus.online;
    var location = 'At Desk';

    // Location & status detection (English + Persian)
    if (_hasAny(lower, ['kitchen', 'dinner', 'lunch', 'eat', 'food', 'coffee', 'آشپزخونه', 'آشپزخانه', 'غذا', 'ناهار', 'شام', 'قهوه', 'چای'])) {
      status = PresenceStatus.afk;
      location = 'Kitchen';
    } else if (_hasAny(lower, ['bed', 'sleep', 'nap', 'rest', 'خواب', 'تخت', 'استراحت'])) {
      status = PresenceStatus.afk;
      location = 'In Bed';
    } else if (_hasAny(lower, ['outside', 'store', 'gym', 'walk', 'drive', 'driving', 'out', 'بیرون', 'باشگاه', 'خرید', 'رانندگی'])) {
      status = PresenceStatus.out;
      location = 'Outside';
    } else if (_hasAny(lower, ['game', 'gaming', 'playing', 'valorant', 'cs2', 'dota', 'league', 'minecraft', 'apex', 'بازی', 'گیم'])) {
      status = PresenceStatus.gaming;
      location = 'In Game';
    } else if (_hasAny(lower, ['busy', 'meeting', 'call', 'work', 'working', 'study', 'studying', 'مشغول', 'جلسه', 'کار', 'درس'])) {
      status = PresenceStatus.busy;
      location = _hasAny(lower, ['study', 'studying', 'درس']) ? 'Studying' : 'Working';
    } else if (_hasAny(lower, ['afk', 'brb', 'be right back', 'away', 'step away', 'bathroom', 'برمیگردم', 'الان میام', 'دورم', 'نیستم'])) {
      status = PresenceStatus.afk;
      location = 'Away';
    } else if (_hasAny(lower, ['back', 'here', 'desk', 'online', 'ready', 'برگشتم', 'اومدم', 'اینجام', 'آنلاین'])) {
      status = PresenceStatus.online;
      location = 'At Desk';
    } else if (returnMinutes != null) {
      status = PresenceStatus.afk;
      location = 'Away';
    }

    return ParsedVoiceStatus(
      status: status,
      location: location,
      customNote: cleaned,
      returnAt: returnAt,
    );
  }

  static bool _hasAny(String text, List<String> keywords) {
    for (final k in keywords) {
      if (text.contains(k)) return true;
    }
    return false;
  }

  static String _normalizePersianDigits(String input) {
    const fa = '۰۱۲۳۴۵۶۷۸۹';
    const ar = '٠١٢٣٤٥٦٧٨٩';
    var out = input;
    for (var i = 0; i < 10; i++) {
      out = out.replaceAll(fa[i], '$i').replaceAll(ar[i], '$i');
    }
    return out;
  }

  static int? _extractReturnMinutes(String lower) {
    // Hours + optional minutes (EN/FA)
    final hourMatch = RegExp(
      r'(\d+)\s*(?:hours?|hrs?|hr|h|ساعت)',
    ).firstMatch(lower);
    final minMatch = RegExp(
      r'(\d+)\s*(?:minutes?|mins?|min|m|دقیقه|دیقه)',
    ).firstMatch(lower);

    var total = 0;
    if (hourMatch != null) {
      total += (int.tryParse(hourMatch.group(1) ?? '') ?? 0) * 60;
    }
    if (minMatch != null) {
      total += int.tryParse(minMatch.group(1) ?? '') ?? 0;
    }
    if (total > 0) return total.clamp(1, 24 * 60);

    if (lower.contains('half an hour') || lower.contains('نیم ساعت')) {
      return 30;
    }
    if (lower.contains('an hour') || lower.contains('یک ساعت') || lower.contains('یه ساعت')) {
      return 60;
    }
    if (lower.contains('a few minutes') || lower.contains('چند دقیقه')) {
      return 5;
    }
    return null;
  }
}
