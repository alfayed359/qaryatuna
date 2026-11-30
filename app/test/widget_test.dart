import 'package:flutter_test/flutter_test.dart';
import 'package:qaryatuna/data/quran.dart';

void main() {
  test('Quran reference is complete', () {
    expect(ayahCounts.fold<int>(0, (s, n) => s + n), totalAyahs);
    expect(AyahRange.juz(30, 30).length, 564);
    expect(AyahRange.juz(29, 30).label, 'الأجزاء 29–30');
    expect(AyahRange.surahs(78, 78).label, 'سورة النبأ');
    expect(juzEquivalent([AyahRange.juz(28, 30)]).round(), 3);
  });
}
