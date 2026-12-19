import 'package:call_history_keeper/call_logic.dart';
import 'package:flutter_test/flutter_test.dart';

CallEntry entry({
  int id = 1,
  String number = '01001234567',
  String name = '',
  int type = typeOutgoing,
  int dateMillis = 1700000000000,
  int durationSec = 60,
}) =>
    CallEntry(
      id: id,
      number: number,
      name: name,
      type: type,
      dateMillis: dateMillis,
      durationSec: durationSec,
    );

void main() {
  group('dedupe', () {
    test('same call synced twice has the same key', () {
      expect(entry(id: 1).dedupeKey, entry(id: 99).dedupeKey);
    });

    test('different duration or date is a different call', () {
      expect(entry().dedupeKey, isNot(entry(durationSec: 61).dedupeKey));
      expect(entry().dedupeKey, isNot(entry(dateMillis: 1700000001000).dedupeKey));
    });

    test('merge counts added vs skipped, duplicates inside import once', () {
      final existing = [entry()];
      final incoming = [
        entry(id: 5), // already saved
        entry(id: 6, number: '01112223333', dateMillis: 1700000100000),
        entry(id: 7, number: '01112223333', dateMillis: 1700000100000),
      ];
      final counts = mergeCounts(existing, incoming);
      expect(counts.added, 1);
      expect(counts.skipped, 2);
    });
  });

  group('filtering', () {
    final calls = [
      entry(id: 1, type: typeOutgoing),
      entry(id: 2, type: typeIncoming, number: '0122'),
      entry(id: 3, type: typeMissed, number: '0133'),
      entry(id: 4, type: typeRejected, number: '0144'),
      entry(id: 5, type: typeBlocked, number: '0155'),
      entry(id: 6, type: typeAnsweredExternally, number: '0166'),
    ];

    test('outgoing filter shows only outgoing', () {
      expect(filterCalls(calls, CallFilter.outgoing, '').map((e) => e.id), [1]);
    });

    test('incoming includes answered externally', () {
      expect(filterCalls(calls, CallFilter.incoming, '').map((e) => e.id), [2, 6]);
    });

    test('missed and other filters', () {
      expect(filterCalls(calls, CallFilter.missed, '').map((e) => e.id), [3]);
      expect(filterCalls(calls, CallFilter.other, '').map((e) => e.id), [4, 5]);
    });

    test('all shows everything', () {
      expect(filterCalls(calls, CallFilter.all, '').length, 6);
    });
  });

  group('search', () {
    test('matches by number fragment and by name', () {
      final e = entry(name: 'محمد');
      expect(matchesSearch(e, '0100123'), isTrue);
      expect(matchesSearch(e, 'محم'), isTrue);
      expect(matchesSearch(e, '999'), isFalse);
    });

    test('arabic-indic digits match western digits', () {
      expect(matchesSearch(entry(), '٠١٠٠١٢٣'), isTrue);
      expect(normalizeDigits('٠١٢٣٤٥٦٧٨٩'), '0123456789');
    });
  });

  group('formatting', () {
    test('duration in arabic', () {
      expect(formatDuration(0), 'من غير مدة');
      expect(formatDuration(45), '45 ثانية');
      expect(formatDuration(125), '2 دقيقة و5 ثانية');
      expect(formatDuration(3720), '1 ساعة و2 دقيقة');
    });

    test('time uses 12h with صباحًا/مساءً', () {
      expect(formatTime(DateTime(2026, 12, 17, 0, 5)), '12:05 صباحًا');
      expect(formatTime(DateTime(2026, 12, 17, 13, 5)), '1:05 مساءً');
      expect(formatTime(DateTime(2026, 12, 17, 12, 0)), '12:00 مساءً');
    });

    test('day label', () {
      final now = DateTime(2026, 12, 17, 15);
      expect(dayLabel(DateTime(2026, 12, 17, 9), now), 'النهاردة');
      expect(dayLabel(DateTime(2026, 12, 16, 23), now), 'امبارح');
      expect(dayLabel(DateTime(2026, 12, 10), now), '10 ديسمبر 2026');
    });

    test('type labels cover all call types', () {
      expect(typeLabel(typeOutgoing), 'صادرة');
      expect(typeLabel(typeIncoming), 'واردة');
      expect(typeLabel(typeMissed), 'فائتة');
      expect(typeLabel(typeRejected), 'مرفوضة');
      expect(typeLabel(typeBlocked), 'محظورة');
    });
  });

  group('pin validation', () {
    test('4-6 digits only', () {
      expect(isValidPin('1234'), isTrue);
      expect(isValidPin('123456'), isTrue);
      expect(isValidPin('123'), isFalse);
      expect(isValidPin('1234567'), isFalse);
      expect(isValidPin('12a4'), isFalse);
      expect(isValidPin(''), isFalse);
    });
  });

  test('fromMap parses platform channel data', () {
    final e = CallEntry.fromMap({
      'id': 7,
      'number': ' 0100 ',
      'name': ' أحمد ',
      'type': 2,
      'dateMillis': 1700000000000,
      'durationSec': 30,
      'simLabel': '1',
    });
    expect(e.id, 7);
    expect(e.number, '0100');
    expect(e.name, 'أحمد');
    expect(e.displayName, 'أحمد');
  });
}
