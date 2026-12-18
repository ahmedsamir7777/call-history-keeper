// Pure logic for «سجل مكالماتي» — kept separate from the UI so it can be
// unit-tested (dedupe, filtering, merging, formatting).

class CallEntry {
  const CallEntry({
    required this.id,
    required this.number,
    required this.name,
    required this.type,
    required this.dateMillis,
    required this.durationSec,
    this.simLabel = '',
  });

  final int id;
  final String number;
  final String name;

  /// Android CallLog.Calls type: 1 incoming, 2 outgoing, 3 missed,
  /// 4 voicemail, 5 rejected, 6 blocked, 7 answered externally.
  final int type;
  final int dateMillis;
  final int durationSec;
  final String simLabel;

  DateTime get dateTime => DateTime.fromMillisecondsSinceEpoch(dateMillis);
  String get displayName => name.trim().isNotEmpty ? name.trim() : number;

  /// Composite identity — the system _id can be reused after a deletion,
  /// so dedupe never relies on it alone.
  String get dedupeKey => '$dateMillis|$number|$type|$durationSec';

  factory CallEntry.fromMap(Map<dynamic, dynamic> m) => CallEntry(
        id: (m['id'] as num?)?.toInt() ?? 0,
        number: (m['number'] as String? ?? '').trim(),
        name: (m['name'] as String? ?? '').trim(),
        type: (m['type'] as num?)?.toInt() ?? 0,
        dateMillis: (m['dateMillis'] as num?)?.toInt() ?? 0,
        durationSec: (m['durationSec'] as num?)?.toInt() ?? 0,
        simLabel: (m['simLabel'] as String? ?? '').trim(),
      );
}

const int typeIncoming = 1;
const int typeOutgoing = 2;
const int typeMissed = 3;
const int typeVoicemail = 4;
const int typeRejected = 5;
const int typeBlocked = 6;
const int typeAnsweredExternally = 7;

String typeLabel(int type) {
  switch (type) {
    case typeIncoming:
      return 'واردة';
    case typeOutgoing:
      return 'صادرة';
    case typeMissed:
      return 'فائتة';
    case typeVoicemail:
      return 'بريد صوتي';
    case typeRejected:
      return 'مرفوضة';
    case typeBlocked:
      return 'محظورة';
    case typeAnsweredExternally:
      return 'اترد عليها من جهاز تاني';
    default:
      return 'مكالمة';
  }
}

enum CallFilter { outgoing, incoming, missed, other, all }

String filterLabel(CallFilter f) {
  switch (f) {
    case CallFilter.outgoing:
      return 'الصادرة';
    case CallFilter.incoming:
      return 'الواردة';
    case CallFilter.missed:
      return 'الفائتة';
    case CallFilter.other:
      return 'مرفوضة ومحظورة';
    case CallFilter.all:
      return 'الكل';
  }
}

bool matchesFilter(CallEntry e, CallFilter f) {
  switch (f) {
    case CallFilter.outgoing:
      return e.type == typeOutgoing;
    case CallFilter.incoming:
      return e.type == typeIncoming || e.type == typeAnsweredExternally;
    case CallFilter.missed:
      return e.type == typeMissed;
    case CallFilter.other:
      return e.type == typeRejected ||
          e.type == typeBlocked ||
          e.type == typeVoicemail;
    case CallFilter.all:
      return true;
  }
}

/// Convert Arabic-Indic digits (٠١٢٣) to Western digits so search works
/// whichever keyboard Ahmed types with.
String normalizeDigits(String s) {
  const arabic = '٠١٢٣٤٥٦٧٨٩';
  final buf = StringBuffer();
  for (final ch in s.split('')) {
    final i = arabic.indexOf(ch);
    buf.write(i >= 0 ? '$i' : ch);
  }
  return buf.toString();
}

bool matchesSearch(CallEntry e, String query) {
  final q = normalizeDigits(query.trim()).toLowerCase();
  if (q.isEmpty) return true;
  final number = normalizeDigits(e.number).toLowerCase();
  final name = e.name.toLowerCase();
  return number.contains(q) || name.contains(q);
}

List<CallEntry> filterCalls(
  List<CallEntry> calls,
  CallFilter filter,
  String query,
) {
  return calls
      .where((e) => matchesFilter(e, filter) && matchesSearch(e, query))
      .toList();
}

/// How an import/sync merge would land: entries whose dedupe key is new
/// (added) vs already saved (skipped). Duplicates inside [incoming] itself
/// count once.
({int added, int skipped}) mergeCounts(
  Iterable<CallEntry> existing,
  Iterable<CallEntry> incoming,
) {
  final keys = existing.map((e) => e.dedupeKey).toSet();
  var added = 0;
  var skipped = 0;
  for (final e in incoming) {
    if (keys.contains(e.dedupeKey)) {
      skipped++;
    } else {
      keys.add(e.dedupeKey);
      added++;
    }
  }
  return (added: added, skipped: skipped);
}

bool isValidPin(String pin) =>
    pin.length >= 4 && pin.length <= 6 && pin.split('').every((c) => '0123456789'.contains(c));

String formatDuration(int seconds) {
  if (seconds <= 0) return 'من غير مدة';
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  final s = seconds % 60;
  if (h > 0) return '$h ساعة و$m دقيقة';
  if (m > 0) return s > 0 ? '$m دقيقة و$s ثانية' : '$m دقيقة';
  return '$s ثانية';
}

const _months = [
  'يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو',
  'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر',
];

String formatDate(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';

String formatTime(DateTime d) {
  final hour12 = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final minute = d.minute.toString().padLeft(2, '0');
  final period = d.hour < 12 ? 'صباحًا' : 'مساءً';
  return '$hour12:$minute $period';
}

String formatDateTime(DateTime d) => '${formatDate(d)} • ${formatTime(d)}';

/// «النهاردة» / «امبارح» / full date, for list group headers.
String dayLabel(DateTime d, DateTime now) {
  final day = DateTime(d.year, d.month, d.day);
  final today = DateTime(now.year, now.month, now.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return 'النهاردة';
  if (diff == 1) return 'امبارح';
  return formatDate(d);
}
