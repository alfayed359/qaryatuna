import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../data/api.dart';
import '../data/quran.dart';

const green = Color(0xFF1F6B3A);
const greenSoft = Color(0xFFE3F0E7);
const paper = Color(0xFFFBF8F1);
const gold = Color(0xFFC9962B);
const amberSoft = Color(0xFFFFF4DC);
const redSoft = Color(0xFFFDECEA);
const redInk = Color(0xFFB3261E);

ThemeData buildTheme() {
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(seedColor: green, primary: green, surface: paper),
    scaffoldBackgroundColor: paper,
  );
  return base.copyWith(
    textTheme: GoogleFonts.tajawalTextTheme(base.textTheme),
    appBarTheme: const AppBarTheme(backgroundColor: green, foregroundColor: Colors.white, centerTitle: false),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(50),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(48),
        foregroundColor: green,
        side: const BorderSide(color: green, width: 1.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    ),
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 0,
      margin: const EdgeInsets.only(top: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFE4DDCC)),
      ),
    ),
  );
}

void showMsg(BuildContext context, String text, {bool error = false}) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(text),
    backgroundColor: error ? redInk : green,
    behavior: SnackBarBehavior.floating,
  ));
}

/// Runs [action], shows the Arabic error if it fails. Returns true on success.
Future<bool> attempt(BuildContext context, Future<void> Function() action, {String? success}) async {
  try {
    await action();
    if (success != null && context.mounted) showMsg(context, success);
    return true;
  } catch (e) {
    if (context.mounted) showMsg(context, errorText(e), error: true);
    return false;
  }
}

class Avatar extends StatelessWidget {
  final String name;
  final String? gender;
  final bool teacher;
  const Avatar(this.name, {super.key, this.gender, this.teacher = false});

  @override
  Widget build(BuildContext context) {
    final clean = name.replaceFirst(RegExp(r'^(الشيخ|أ\.|الحاج)\s*'), '').trim();
    final color = teacher ? const Color(0xFF7A5A1E) : gender == 'f' ? const Color(0xFFB0577A) : const Color(0xFF2F7D4F);
    return CircleAvatar(
      radius: 23,
      backgroundColor: color,
      child: Text(clean.isEmpty ? '؟' : clean.characters.first,
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 18)),
    );
  }
}

class Tag extends StatelessWidget {
  final String text;
  final Color bg, fg;
  const Tag(this.text, {super.key, this.bg = greenSoft, this.fg = green});
  factory Tag.warn(String t) => Tag(t, bg: amberSoft, fg: const Color(0xFF8A5A00));
  factory Tag.bad(String t) => Tag(t, bg: redSoft, fg: redInk);
  factory Tag.plain(String t) => Tag(t, bg: const Color(0xFFEEEEEE), fg: Colors.black54);

  factory Tag.status(String status) {
    final l = statusLabels[status] ?? status;
    switch (status) {
      case 'active':
        return Tag(l);
      case 'awaiting_assessment':
        return Tag.bad(l);
      case 'stopped':
        return Tag.plain(l);
      default:
        return Tag.warn(l);
    }
  }

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(99)),
        child: Text(text, style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 12.5)),
      );
}

class Section extends StatelessWidget {
  final String title;
  final Widget? trailing;
  const Section(this.title, {super.key, this.trailing});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 20, 4, 0),
        child: Row(children: [
          Expanded(child: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
          if (trailing != null) trailing!,
        ]),
      );
}

class KV extends StatelessWidget {
  final String k;
  final String v;
  const KV(this.k, this.v, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 110, child: Text(k, style: const TextStyle(color: Colors.black54))),
          Expanded(child: Text(v, style: const TextStyle(fontWeight: FontWeight.w700))),
        ]),
      );
}

class StatBox extends StatelessWidget {
  final String value, label;
  const StatBox(this.value, this.label, {super.key});
  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(children: [
            Text(value, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: green)),
            Text(label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 13, color: Colors.black54)),
          ]),
        ),
      );
}

class Stats extends StatelessWidget {
  final List<StatBox> boxes;
  const Stats(this.boxes, {super.key});
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final cols = c.maxWidth > 600 ? 4 : 2;
        final w = (c.maxWidth - (cols - 1) * 10) / cols;
        return Wrap(spacing: 10, children: [for (final b in boxes) SizedBox(width: w, child: b)]);
      });
}

class NavTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final Widget? leading;
  const NavTile(this.title, {super.key, this.icon = Icons.chevron_left, this.subtitle, this.trailing, this.onTap, this.leading});
  @override
  Widget build(BuildContext context) => Card(
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          leading: leading ?? Icon(icon, color: green),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: subtitle == null ? null : Text(subtitle!),
          trailing: trailing ?? (onTap == null ? null : const Icon(Icons.chevron_left)),
          onTap: onTap,
        ),
      );
}

class Note extends StatelessWidget {
  final String text;
  final bool error;
  const Note(this.text, {super.key, this.error = false});
  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: error ? redSoft : amberSoft, borderRadius: BorderRadius.circular(12)),
        child: Text(text, style: TextStyle(color: error ? redInk : Colors.black87)),
      );
}

class Empty extends StatelessWidget {
  final String text;
  const Empty(this.text, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 32),
        child: Center(child: Text(text, textAlign: TextAlign.center, style: const TextStyle(color: Colors.black54))),
      );
}

class ProgressBar extends StatelessWidget {
  final double value; // 0..1
  const ProgressBar(this.value, {super.key});
  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(99),
        child: LinearProgressIndicator(
            value: value.clamp(0, 1), minHeight: 10, backgroundColor: greenSoft, color: green),
      );
}

/// Loads data with [load] and rebuilds with [builder]; pull-to-refresh included.
class Loader<T> extends StatefulWidget {
  final Future<T> Function() load;
  final Widget Function(BuildContext context, T data, VoidCallback reload) builder;
  const Loader({super.key, required this.load, required this.builder});
  @override
  State<Loader<T>> createState() => _LoaderState<T>();
}

class _LoaderState<T> extends State<Loader<T>> {
  late Future<T> _future = widget.load();
  void reload() => setState(() => _future = widget.load());

  @override
  Widget build(BuildContext context) => FutureBuilder<T>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return ListView(padding: const EdgeInsets.all(16), children: [
              Note(errorText(snap.error!), error: true),
              const SizedBox(height: 12),
              OutlinedButton(onPressed: reload, child: const Text('إعادة المحاولة')),
            ]);
          }
          return RefreshIndicator(
            onRefresh: () async => reload(),
            child: widget.builder(context, snap.data as T, reload),
          );
        },
      );
}

/// Page body with consistent padding.
class Body extends StatelessWidget {
  final List<Widget> children;
  const Body(this.children, {super.key});
  @override
  Widget build(BuildContext context) => ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 32),
        children: children,
      );
}

// ───────────── Memorization picker ─────────────

/// Bottom sheet to pick a whole surah span, a juz span, or an ayah range.
/// When [scope] is given, ranges outside it are refused (teacher's approved scope).
Future<AyahRange?> pickRange(BuildContext context, {List<AyahRange>? scope}) {
  return showModalBottomSheet<AyahRange>(
    context: context,
    isScrollControlled: true,
    backgroundColor: paper,
    builder: (_) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: _RangeSheet(scope: scope),
    ),
  );
}

class _RangeSheet extends StatefulWidget {
  final List<AyahRange>? scope;
  const _RangeSheet({this.scope});
  @override
  State<_RangeSheet> createState() => _RangeSheetState();
}

class _RangeSheetState extends State<_RangeSheet> {
  int mode = 0; // 0 surah, 1 juz, 2 ayahs
  int s1 = 78, s2 = 78, j1 = 30, j2 = 30;
  final a1 = TextEditingController(text: '1'), a2 = TextEditingController(text: '10');
  String? err;

  List<DropdownMenuItem<int>> get surahItems => [
        for (var i = 1; i <= 114; i++) DropdownMenuItem(value: i, child: Text('$i. ${surahNames[i - 1]}')),
      ];
  List<DropdownMenuItem<int>> get juzItems => [
        for (var i = 1; i <= 30; i++) DropdownMenuItem(value: i, child: Text('الجزء $i')),
      ];

  Widget dd(String label, int value, List<DropdownMenuItem<int>> items, ValueChanged<int> on) => Expanded(
        child: DropdownButtonFormField<int>(
          key: ValueKey('$label$mode'),
          initialValue: value,
          isExpanded: true,
          decoration: InputDecoration(labelText: label),
          items: items,
          onChanged: (v) => setState(() => on(v ?? value)),
        ),
      );

  void submit() {
    AyahRange? r;
    if (mode == 0) {
      if (s1 > s2) return setState(() => err = 'سورة البداية بعد سورة النهاية');
      r = AyahRange.surahs(s1, s2);
    } else if (mode == 1) {
      if (j1 > j2) return setState(() => err = 'جزء البداية بعد جزء النهاية');
      r = AyahRange.juz(j1, j2);
    } else {
      final x = int.tryParse(a1.text) ?? 0, y = int.tryParse(a2.text) ?? 0;
      if (x < 1 || x > ayahCounts[s1 - 1] || y < 1 || y > ayahCounts[s2 - 1]) {
        return setState(() => err =
            'رقم الآية خارج السورة (${surahNames[s1 - 1]}: ${ayahCounts[s1 - 1]} آية، ${surahNames[s2 - 1]}: ${ayahCounts[s2 - 1]} آية)');
      }
      r = AyahRange(gi(s1, x), gi(s2, y));
      if (r.from > r.to) return setState(() => err = 'البداية بعد النهاية');
    }
    final scope = widget.scope;
    if (scope != null && !rangeWithin(r, scope)) {
      return setState(() => err = 'خارج نطاق اعتمادك (${scope.map((e) => e.label).join('، ')}). لا يمكنك اعتماد هذا الحفظ.');
    }
    Navigator.pop(context, r);
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('إضافة حفظ', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 0, label: Text('سورة')),
                ButtonSegment(value: 1, label: Text('جزء')),
                ButtonSegment(value: 2, label: Text('آيات')),
              ],
              selected: {mode},
              onSelectionChanged: (s) => setState(() {
                mode = s.first;
                err = null;
              }),
            ),
            const SizedBox(height: 14),
            if (mode == 0)
              Row(children: [
                dd('من سورة', s1, surahItems, (v) => s1 = v),
                const SizedBox(width: 10),
                dd('إلى سورة', s2, surahItems, (v) => s2 = v),
              ]),
            if (mode == 1)
              Row(children: [
                dd('من الجزء', j1, juzItems, (v) => j1 = v),
                const SizedBox(width: 10),
                dd('إلى الجزء', j2, juzItems, (v) => j2 = v),
              ]),
            if (mode == 2) ...[
              Row(children: [
                dd('من سورة', s1, surahItems, (v) => s1 = v),
                const SizedBox(width: 10),
                SizedBox(
                    width: 90,
                    child: TextField(
                        controller: a1,
                        keyboardType: TextInputType.number,
                        inputFormatters: const [LatinDigits()],
                        decoration: const InputDecoration(labelText: 'آية'))),
              ]),
              const SizedBox(height: 10),
              Row(children: [
                dd('إلى سورة', s2, surahItems, (v) => s2 = v),
                const SizedBox(width: 10),
                SizedBox(
                    width: 90,
                    child: TextField(
                        controller: a2,
                        keyboardType: TextInputType.number,
                        inputFormatters: const [LatinDigits()],
                        decoration: const InputDecoration(labelText: 'آية'))),
              ]),
            ],
            if (widget.scope != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text('نطاق اعتمادك: ${widget.scope!.map((e) => e.label).join('، ')}',
                    style: const TextStyle(color: Colors.black54, fontSize: 13)),
              ),
            if (err != null) Note(err!, error: true),
            const SizedBox(height: 14),
            FilledButton(onPressed: submit, child: const Text('إضافة')),
          ]),
        ),
      );
}

/// Editable list of ranges with an "add" button.
class RangeEditor extends StatelessWidget {
  final List<AyahRange> ranges;
  final ValueChanged<List<AyahRange>> onChanged;
  final List<AyahRange>? scope;
  final bool single;
  const RangeEditor({super.key, required this.ranges, required this.onChanged, this.scope, this.single = false});

  @override
  Widget build(BuildContext context) {
    final merged = mergeRanges(ranges);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (merged.isEmpty) const Text('لم يُضف شيء بعد', style: TextStyle(color: Colors.black54)),
      for (final r in merged)
        Container(
          margin: const EdgeInsets.only(top: 6),
          padding: const EdgeInsetsDirectional.only(start: 12),
          decoration: BoxDecoration(color: greenSoft, borderRadius: BorderRadius.circular(10)),
          child: Row(children: [
            Expanded(child: Text(r.label)),
            IconButton(
              tooltip: 'حذف',
              icon: const Icon(Icons.close, color: redInk),
              onPressed: () => onChanged([...merged]..remove(r)),
            ),
          ]),
        ),
      if (merged.isNotEmpty && !single)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text('${juzWord(juzEquivalent(merged))} • ${merged.fold<int>(0, (s, r) => s + r.length)} آية',
              style: const TextStyle(color: Colors.black54, fontSize: 13)),
        ),
      if (!single || merged.isEmpty)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            icon: const Icon(Icons.add),
            label: Text(single ? 'اختيار النطاق' : 'إضافة سورة أو جزء أو آيات'),
            onPressed: () async {
              final r = await pickRange(context, scope: scope);
              if (r != null) onChanged(single ? [r] : mergeRanges([...merged, r]));
            },
          ),
        ),
    ]);
  }
}


/// Turns Arabic-Indic and Persian digits into 0-9 as the user types, so ٠١٢ works like 012.
class LatinDigits extends TextInputFormatter {
  const LatinDigits();
  static String convert(String s) {
    final b = StringBuffer();
    for (final r in s.runes) {
      if (r >= 0x0660 && r <= 0x0669) {
        b.writeCharCode(0x30 + r - 0x0660);
      } else if (r >= 0x06F0 && r <= 0x06F9) {
        b.writeCharCode(0x30 + r - 0x06F0);
      } else {
        b.writeCharCode(r);
      }
    }
    return b.toString();
  }

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final t = convert(newValue.text);
    return t == newValue.text ? newValue : newValue.copyWith(text: t);
  }
}
