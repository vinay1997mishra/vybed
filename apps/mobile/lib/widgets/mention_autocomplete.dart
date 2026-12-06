import 'package:material_ui/material_ui.dart';

/// @mention autocomplete (room chat only — DM me sirf 2 user hote hain,
/// isliye wahan tag karne ka koi matlab nahi, Mr. Wrong 2026-12-06).
/// Typing karte time "@" likho to users ki list aati hai, tap karke
/// select karo to "@Name " insert ho jata hai — jaise baki chat apps
/// me hota hai. Koi server change nahi: message text me "@Name" hi
/// jata hai, jaise profile card wala mention karta hai.

/// "@" ke baad cursor tak ka text — "@" ki position + query.
class MentionQuery {
  const MentionQuery({required this.start, required this.query});

  /// "@" ka index (text me).
  final int start;

  /// "@" ke baad cursor tak type kiya hua text (space nahi hota).
  final String query;
}

/// Cursor se pehle "@query" dhoondho: cursor ke just pehle "@" ho aur
/// "@" se cursor ke beech me space na ho, aur "@" line shuru me ho ya
/// space ke baad ho (email jaisa "abc@x" mention nahi hai). Nahi mila
/// to null.
MentionQuery? parseMentionQuery(String text, int cursorOffset) {
  if (cursorOffset < 0 || cursorOffset > text.length) return null;
  var i = cursorOffset - 1;
  while (i >= 0) {
    final ch = text[i];
    if (ch == ' ') return null;
    if (ch == '@') {
      if (i == 0 || text[i - 1] == ' ') {
        return MentionQuery(start: i, query: text.substring(i + 1, cursorOffset));
      }
      return null;
    }
    i--;
  }
  return null;
}

/// "@query" ko "@Name " se replace karo aur cursor naam ke baad rakho.
void applyMention(
  TextEditingController controller,
  int atStart,
  int cursorEnd,
  String name,
) {
  final text = controller.text;
  if (atStart < 0 || atStart > text.length) return;
  final end = cursorEnd < 0 ? text.length : cursorEnd.clamp(0, text.length);
  if (end < atStart) return;
  final replacement = '@$name ';
  final newText = text.replaceRange(atStart, end, replacement);
  controller.value = TextEditingValue(
    text: newText,
    selection: TextSelection.collapsed(offset: atStart + replacement.length),
  );
}

/// Mention list ka ek user.
class MentionCandidate {
  const MentionCandidate({
    required this.id,
    required this.name,
    this.subtitle = '',
    this.avatarUrl,
    this.avatarHeaders,
  });

  final String id;
  final String name;

  /// Neeche chhota text — jaise "ID 07646431".
  final String subtitle;

  /// DP image URL (null = no DP, person icon dikhega).
  final String? avatarUrl;

  /// DP image ke headers (R2 private files ke liye).
  final Map<String, String>? avatarHeaders;
}

/// Mention suggestions ki list — input box ke upar dikhti hai.
class MentionSuggestionList extends StatelessWidget {
  const MentionSuggestionList({
    super.key,
    required this.candidates,
    required this.onSelect,
    this.maxHeight = 216,
  });

  final List<MentionCandidate> candidates;

  /// Kisi user par tap karne par call hota hai.
  final ValueChanged<MentionCandidate> onSelect;

  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: BoxConstraints(maxHeight: maxHeight),
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 4),
      decoration: BoxDecoration(
        color: const Color(0xFF2A1745),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white24, width: 1),
      ),
      child: ListView.builder(
        shrinkWrap: true,
        padding: const EdgeInsets.symmetric(vertical: 4),
        itemCount: candidates.length,
        itemBuilder: (context, index) {
          final candidate = candidates[index];
          final avatarUrl = candidate.avatarUrl?.trim() ?? '';
          return InkWell(
            onTap: () => onSelect(candidate),
            child: Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 18,
                    backgroundColor: const Color(0xFF29365D),
                    backgroundImage: avatarUrl.isEmpty
                        ? null
                        : NetworkImage(
                            avatarUrl,
                            headers: candidate.avatarHeaders,
                          ),
                    child: avatarUrl.isEmpty
                        ? const Icon(
                            Icons.person_rounded,
                            size: 20,
                            color: Colors.white70,
                          )
                        : null,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          candidate.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
                        ),
                        if (candidate.subtitle.isNotEmpty)
                          Text(
                            candidate.subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white60,
                              fontSize: 12,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
