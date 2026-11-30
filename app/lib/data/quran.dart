// Quran reference: surah names, ayah counts and juz boundaries (Hafs, 6236 ayahs).
// An ayah is identified by its global index 1..6236 — the same numbering the database uses.

const surahNames = [
  'الفاتحة', 'البقرة', 'آل عمران', 'النساء', 'المائدة', 'الأنعام', 'الأعراف', 'الأنفال', 'التوبة', 'يونس',
  'هود', 'يوسف', 'الرعد', 'إبراهيم', 'الحجر', 'النحل', 'الإسراء', 'الكهف', 'مريم', 'طه',
  'الأنبياء', 'الحج', 'المؤمنون', 'النور', 'الفرقان', 'الشعراء', 'النمل', 'القصص', 'العنكبوت', 'الروم',
  'لقمان', 'السجدة', 'الأحزاب', 'سبأ', 'فاطر', 'يس', 'الصافات', 'ص', 'الزمر', 'غافر',
  'فصلت', 'الشورى', 'الزخرف', 'الدخان', 'الجاثية', 'الأحقاف', 'محمد', 'الفتح', 'الحجرات', 'ق',
  'الذاريات', 'الطور', 'النجم', 'القمر', 'الرحمن', 'الواقعة', 'الحديد', 'المجادلة', 'الحشر', 'الممتحنة',
  'الصف', 'الجمعة', 'المنافقون', 'التغابن', 'الطلاق', 'التحريم', 'الملك', 'القلم', 'الحاقة', 'المعارج',
  'نوح', 'الجن', 'المزمل', 'المدثر', 'القيامة', 'الإنسان', 'المرسلات', 'النبأ', 'النازعات', 'عبس',
  'التكوير', 'الانفطار', 'المطففين', 'الانشقاق', 'البروج', 'الطارق', 'الأعلى', 'الغاشية', 'الفجر', 'البلد',
  'الشمس', 'الليل', 'الضحى', 'الشرح', 'التين', 'العلق', 'القدر', 'البينة', 'الزلزلة', 'العاديات',
  'القارعة', 'التكاثر', 'العصر', 'الهمزة', 'الفيل', 'قريش', 'الماعون', 'الكوثر', 'الكافرون', 'النصر',
  'المسد', 'الإخلاص', 'الفلق', 'الناس',
];

const ayahCounts = [
  7, 286, 200, 176, 120, 165, 206, 75, 129, 109, 123, 111, 43, 52, 99, 128, 111, 110, 98, 135,
  112, 78, 118, 64, 77, 227, 93, 88, 69, 60, 34, 30, 73, 54, 45, 83, 182, 88, 75, 85,
  54, 53, 89, 59, 37, 35, 38, 29, 18, 45, 60, 49, 62, 55, 78, 96, 29, 22, 24, 13,
  14, 11, 11, 18, 12, 12, 30, 52, 52, 44, 28, 28, 20, 56, 40, 31, 50, 40, 46, 42,
  29, 19, 36, 25, 22, 17, 19, 26, 30, 20, 15, 21, 11, 8, 8, 19, 5, 8, 8, 11,
  11, 8, 3, 9, 5, 4, 7, 3, 6, 3, 5, 4, 5, 6,
];

/// First global index of each juz (1..30).
const juzStarts = [
  1, 149, 260, 386, 517, 641, 751, 900, 1042, 1201, 1328, 1479, 1649, 1803, 2030,
  2215, 2484, 2674, 2876, 3215, 3386, 3564, 3733, 4090, 4265, 4511, 4706, 5105, 5242, 5673,
];

const totalAyahs = 6236;

final List<int> _prefix = () {
  final p = <int>[0];
  for (final c in ayahCounts) {
    p.add(p.last + c);
  }
  return p;
}();

int juzEnd(int juz) => juz < 30 ? juzStarts[juz] - 1 : totalAyahs;

/// Global index of (surah, ayah), both 1-based.
int gi(int surah, int ayah) => _prefix[surah - 1] + ayah;

/// (surah, ayah) of a global index.
(int, int) fromGi(int index) {
  var s = 1;
  while (_prefix[s] < index) {
    s++;
  }
  return (s, index - _prefix[s - 1]);
}

class AyahRange {
  final int from;
  final int to;
  const AyahRange(this.from, this.to);

  factory AyahRange.surahs(int first, int last) => AyahRange(gi(first, 1), gi(last, ayahCounts[last - 1]));
  factory AyahRange.juz(int first, int last) => AyahRange(juzStarts[first - 1], juzEnd(last));
  factory AyahRange.fromJson(Map<String, dynamic> m) =>
      AyahRange((m['from_index'] ?? m['f']) as int, (m['to_index'] ?? m['t']) as int);

  Map<String, int> toJson() => {'f': from, 't': to};
  int get length => to - from + 1;

  String get label {
    final js = juzStarts.indexOf(from) + 1;
    if (js > 0) {
      for (var j = js; j <= 30; j++) {
        if (juzEnd(j) == to) return j == js ? 'الجزء $js' : 'الأجزاء $js–$j';
      }
    }
    final (s1, a1) = fromGi(from);
    final (s2, a2) = fromGi(to);
    if (a1 == 1 && a2 == ayahCounts[s2 - 1]) {
      return s1 == s2 ? 'سورة ${surahNames[s1 - 1]}' : 'من ${surahNames[s1 - 1]} إلى ${surahNames[s2 - 1]}';
    }
    return s1 == s2
        ? '${surahNames[s1 - 1]} $a1–$a2'
        : '${surahNames[s1 - 1]} $a1 – ${surahNames[s2 - 1]} $a2';
  }
}

/// Sort and merge overlapping or touching ranges.
List<AyahRange> mergeRanges(Iterable<AyahRange> input) {
  final list = [...input]..sort((a, b) => a.from.compareTo(b.from));
  final out = <AyahRange>[];
  for (final r in list) {
    if (out.isNotEmpty && r.from <= out.last.to + 1) {
      final last = out.removeLast();
      out.add(AyahRange(last.from, r.to > last.to ? r.to : last.to));
    } else {
      out.add(r);
    }
  }
  return out;
}

bool rangeWithin(AyahRange r, List<AyahRange> scope) =>
    mergeRanges(scope).any((s) => r.from >= s.from && r.to <= s.to);

/// Juz-equivalent: for each juz, covered ayahs / ayahs in that juz.
double juzEquivalent(List<AyahRange> ranges) {
  final m = mergeRanges(ranges);
  var eq = 0.0;
  for (var j = 1; j <= 30; j++) {
    final a = juzStarts[j - 1], b = juzEnd(j);
    var covered = 0;
    for (final r in m) {
      final lo = r.from > a ? r.from : a;
      final hi = r.to < b ? r.to : b;
      if (hi >= lo) covered += hi - lo + 1;
    }
    eq += covered / (b - a + 1);
  }
  return eq;
}

String juzWord(num value) {
  final r = (value * 10).round() / 10;
  if (r == 0) return 'لا يوجد';
  if (r == 1) return 'جزء واحد';
  if (r == 2) return 'جزآن';
  final isInt = r == r.roundToDouble();
  final n = isInt ? r.toInt().toString() : r.toString();
  if (r < 1) return '$n جزء';
  if (isInt && r <= 10) return '$n أجزاء';
  if (isInt) return '$n جزءاً';
  return '$n جزء';
}
