import '../detectors/camera_result.dart';

/// The lines of several readings of one thing, those that read alike counted
/// together: the most often first, then the surest.
List<CameraTextLine> mergedLines(Iterable<CameraTextLine> read) {
  final Map<String, CameraTextLine> merged = <String, CameraTextLine>{};
  for (final CameraTextLine line in read) {
    final String key = foldedText(line.text);
    if (key.isEmpty) continue;

    final CameraTextLine? before = merged[key];
    final CameraTextLine surest =
        before == null || line.confidence > before.confidence ? line : before;
    merged[key] = CameraTextLine(
      surest.text,
      bounds: surest.bounds,
      confidence: surest.confidence,
      count: (before?.count ?? 0) + line.count,
    );
  }

  return merged.values.toList()..sort((a, b) {
    final int often = b.count.compareTo(a.count);

    return often != 0 ? often : b.confidence.compareTo(a.confidence);
  });
}

/// [text] with case and accents aside and one space between words.
String foldedText(String text) {
  final StringBuffer folded = StringBuffer();
  for (final int rune in text.toLowerCase().runes) {
    // Marks that stand on their own, as the one a capital I with a dot leaves.
    if (rune >= 0x300 && rune <= 0x36f) continue;

    final String one = String.fromCharCode(rune);
    folded.write(_plain[one] ?? one);
  }

  return folded.toString().trim().replaceAll(RegExp(r'\s+'), ' ');
}

/// Latin letters with an accent, by the letter without.
final Map<String, String> _plain = <String, String>{
  for (final MapEntry<String, String> one in const <String, String>{
    'a': 'àáâãäåāăą',
    'c': 'çćĉċč',
    'd': 'ďđ',
    'e': 'èéêëēĕėęě',
    'g': 'ĝğġģ',
    'h': 'ĥħ',
    'i': 'ìíîïĩīĭįı',
    'j': 'ĵ',
    'k': 'ķ',
    'l': 'ĺļľŀł',
    'n': 'ñńņňŉ',
    'o': 'òóôõöøōŏő',
    'r': 'ŕŗř',
    's': 'śŝşšș',
    't': 'ţťŧț',
    'u': 'ùúûüũūŭůűų',
    'w': 'ŵ',
    'y': 'ýÿŷ',
    'z': 'źżž',
  }.entries)
    for (final int rune in one.value.runes) String.fromCharCode(rune): one.key,
};
