/// 83_000 -> "01:23", 3_725_000 -> "1:02:05". Used with tabular figures.
String formatClock(int ms) {
  final s = ms ~/ 1000;
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final sec = s % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(sec)}' : '${two(m)}:${two(sec)}';
}

/// 61_300 -> "01:01,3": the time of a mark and of the playhead, so that the two can be compared.
String formatClockTenths(int ms) =>
    '${formatClock(ms)}$decimalMark${ms % 1000 ~/ 100}';

/// The decimal mark of the app language: ',' in Vietnamese (the default), '.' in English. The app sets
/// it from the language in use (main.dart), so every number shown with a fraction follows the language
/// (audit 22/12 UI #16: it was always a comma).
String decimalMark = ',';

/// [fixed], a number from toStringAsFixed, with the app's decimal mark: "2.5" -> "2,5" in Vietnamese.
String localDecimal(String fixed) =>
    decimalMark == '.' ? fixed : fixed.replaceAll('.', decimalMark);

/// 24_500_000 -> "23,4 MB" (Vietnamese) / "23.4 MB" (English).
String formatBytes(int bytes) {
  const kb = 1024;
  const mb = kb * 1024;
  const gb = mb * 1024;
  String f(double v) => localDecimal(v.toStringAsFixed(1));
  if (bytes >= gb) return '${f(bytes / gb)} GB';
  if (bytes >= mb) return '${f(bytes / mb)} MB';
  if (bytes >= kb) return '${(bytes / kb).round()} KB';
  return '$bytes B';
}

String formatDate(DateTime d) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}';
}
