// Clear message for the server chat ban (403 `chat_banned`).
//
// The server bans chat for 2 hours when abusive language is confirmed
// and answers every send during the ban with
// `{ok: false, error: 'chat_banned', banned_until: <epoch ms>}`.
// The screens used to fall through to a generic "check your
// connection" toast, so the user never learnt about the ban.
// Returns null for any other result so callers keep their own text.
String? chatBanMessage(Map<String, dynamic>? result, {DateTime? now}) {
  // First abusive message (2026-12-21): the server sends it masked
  // (201, ok:true) and bans chat at once, answering
  // {chat_banned: true, banned_until: ...}. That must toast NOW,
  // not on the next message. During the ban every send answers
  // 403 {error: 'chat_banned', banned_until: ...} as before.
  final banned = result != null &&
      (result['error']?.toString() == 'chat_banned' ||
          result['chat_banned'] == true);
  if (!banned) {
    return null;
  }
  final untilMs = _bannedUntilMs(result['banned_until']);
  if (untilMs == null) {
    return 'Your chat is banned for 2 hours. Please try again later.';
  }
  final remainingMs =
      untilMs - (now ?? DateTime.now()).millisecondsSinceEpoch;
  if (remainingMs <= 0) {
    return 'Your chat is banned for 2 hours. Please try again later.';
  }
  // Round up so "1 min left" never shows as 0.
  final minutes = (remainingMs + 59999) ~/ 60000;
  final String left;
  if (minutes < 60) {
    left = '$minutes min';
  } else {
    final hours = minutes ~/ 60;
    final rest = minutes % 60;
    left = rest == 0 ? '$hours hr' : '$hours hr $rest min';
  }
  return 'Your chat is banned for 2 hours. '
      'You can chat again in about $left.';
}

int? _bannedUntilMs(Object? raw) {
  if (raw is num) {
    // Epoch seconds would be far too small for milliseconds; accept both.
    final value = raw.toInt();
    if (value <= 0) return null;
    return value < 100000000000 ? value * 1000 : value;
  }
  final text = raw?.toString().trim() ?? '';
  if (text.isEmpty) return null;
  final parsed = int.tryParse(text);
  if (parsed != null) return _bannedUntilMs(parsed);
  return DateTime.tryParse(text)?.millisecondsSinceEpoch;
}
