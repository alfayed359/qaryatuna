import 'dart:async';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:cross_file/cross_file.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/api.dart';
import '../data/quran.dart';
import '../ui/widgets.dart';

// ───────────── Juz map ─────────────

/// 30 tiles; each is filled by the share of that juz that is approved.
class JuzGrid extends StatelessWidget {
  final List<AyahRange> approved;
  const JuzGrid(this.approved, {super.key});

  static double share(List<AyahRange> ranges, int juz) {
    final a = juzStarts[juz - 1], b = juzEnd(juz);
    var covered = 0;
    for (final r in mergeRanges(ranges)) {
      final lo = math.max(r.from, a), hi = math.min(r.to, b);
      if (hi >= lo) covered += hi - lo + 1;
    }
    return covered / (b - a + 1);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final size = (c.maxWidth - 5 * 6) / 6;
        return Wrap(spacing: 6, runSpacing: 6, textDirection: TextDirection.rtl, children: [
          for (var j = 1; j <= 30; j++)
            Builder(builder: (_) {
              final f = share(approved, j);
              return Container(
                width: size,
                height: size * 0.8,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: f > 0 ? green : const Color(0xFFE4DDCC)),
                  color: f == 0 ? Colors.white : Color.lerp(greenSoft, green, f),
                ),
                alignment: Alignment.center,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text('$j', style: TextStyle(fontWeight: FontWeight.w800, color: f > 0.55 ? Colors.white : Colors.black87)),
                  if (f > 0 && f < 1)
                    Text('${(f * 100).round()}%', style: TextStyle(fontSize: 10, color: f > 0.55 ? Colors.white : Colors.black54)),
                ]),
              );
            }),
        ]);
      });
}

// ───────────── Khatm estimate ─────────────

/// "At this pace he completes the Quran in about ...", from the last 8 weekly reports (or the plan).
String? khatmEstimate(double approvedJuz, List<Rec> reports, Rec? plan) {
  final remaining = 30 - approvedJuz;
  if (remaining <= 0.05) return 'أتمّ حفظ القرآن كاملاً، ما شاء الله 🎉';
  final recent = reports.take(8).toList();
  final newR = [
    for (final r in recent)
      if (r['new_from'] != null) AyahRange(asInt(r['new_from']), asInt(r['new_to'])),
  ];
  var pace = recent.isEmpty ? 0.0 : juzEquivalent(newR) / recent.length; // juz per week
  var basis = 'بمعدله في آخر ${recent.length} أسابيع';
  if (pace <= 0 && plan != null) {
    pace = asInt(plan['new_per_week']) / (totalAyahs / 30);
    basis = 'إذا التزم بخطته';
  }
  if (pace <= 0) return null;
  final weeks = remaining / pace;
  final months = weeks / 4.345;
  final when = DateTime.now().add(Duration(days: (weeks * 7).round()));
  final span = months < 1
      ? 'أقل من شهر'
      : months < 12
          ? 'حوالي ${months.round()} شهر'
          : 'حوالي ${(months / 12).toStringAsFixed(1)} سنة';
  return '$basis يختم القرآن خلال $span (${_monthsAr[when.month - 1]} ${when.year}).';
}

const _monthsAr = ['يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو', 'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'];

// ───────────── Weekly plan ─────────────

/// This week's suggested new portion and revision portion, worked out from the plan and the approved ranges.
(AyahRange?, AyahRange?) planForWeek(Rec plan, List<AyahRange> approved, [DateTime? week]) {
  final merged = mergeRanges(approved);
  bool has(int i) => merged.any((r) => i >= r.from && i <= r.to);
  final n = asInt(plan['new_per_week'], 10);

  AyahRange? fresh;
  final backward = plan['direction'] != 'forward';
  for (var k = 0; k < 114 && fresh == null; k++) {
    final s = backward ? 114 - k : k + 1;
    final first = gi(s, 1), last = gi(s, ayahCounts[s - 1]);
    for (var i = first; i <= last; i++) {
      if (!has(i)) {
        final end = backward ? math.min(i + n - 1, last) : math.min(i + n - 1, totalAyahs);
        fresh = AyahRange(i, end);
        break;
      }
    }
  }

  AyahRange? rev;
  final r = asInt(plan['revision_per_week']);
  if (r > 0 && merged.isNotEmpty) {
    final chunks = <AyahRange>[];
    for (final m in merged) {
      for (var i = m.from; i <= m.to; i += r) {
        chunks.add(AyahRange(i, math.min(i + r - 1, m.to)));
      }
    }
    final w = weekStart(week).difference(DateTime(2024, 1, 6)).inDays ~/ 7;
    rev = chunks[w % chunks.length];
  }
  return (fresh, rev);
}

class PlanCard extends StatelessWidget {
  final Rec? plan;
  final List<AyahRange> approved;
  final VoidCallback? onEdit;
  const PlanCard({super.key, required this.plan, required this.approved, this.onEdit});

  @override
  Widget build(BuildContext context) {
    final p = plan;
    final (fresh, rev) = p == null ? (null, null) : planForWeek(p, approved);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Expanded(child: Text('خطة الأسبوع', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
            if (onEdit != null) TextButton(onPressed: onEdit, child: Text(p == null ? 'وضع خطة' : 'تعديل')),
          ]),
          if (p == null)
            const Text('لم يضع المحفّظ خطة بعد.', style: TextStyle(color: Colors.black54))
          else ...[
            Text('حفظ ${p['new_per_week']} آية ومراجعة ${p['revision_per_week']} آية أسبوعياً '
                '(${p['direction'] == 'forward' ? 'من البقرة' : 'من جزء عمّ'})',
                style: const TextStyle(color: Colors.black54)),
            const SizedBox(height: 6),
            KV('الحفظ الجديد', fresh?.label ?? 'أتمّ الحفظ'),
            KV('المراجعة', rev?.label ?? '—'),
          ],
        ]),
      ),
    );
  }
}

class StudyPlanScreen extends StatefulWidget {
  final Rec student;
  final Rec? plan;
  const StudyPlanScreen({super.key, required this.student, this.plan});
  @override
  State<StudyPlanScreen> createState() => _StudyPlanScreenState();
}

class _StudyPlanScreenState extends State<StudyPlanScreen> {
  late int fresh = asInt(widget.plan?['new_per_week'], 15);
  late int rev = asInt(widget.plan?['revision_per_week'], 60);
  late String dir = asStr(widget.plan?['direction']).isEmpty ? 'backward' : asStr(widget.plan?['direction']);

  Widget stepper(String label, int value, int step, int min, int max, ValueChanged<int> on) => Card(
        child: ListTile(
          title: Text(label),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(onPressed: value - step >= min ? () => setState(() => on(value - step)) : null, icon: const Icon(Icons.remove)),
            SizedBox(width: 44, child: Text('$value', textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
            IconButton(onPressed: value + step <= max ? () => setState(() => on(value + step)) : null, icon: const Icon(Icons.add)),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('خطة ${asStr(widget.student['full_name']).split(' ').first}')),
        body: Body([
          const Note('الخطة بالآيات في الأسبوع. التطبيق يقترح كل أسبوع المقطع الجديد ومقطع المراجعة، ويظهر لولي الأمر.'),
          stepper('حفظ جديد (آية/أسبوع)', fresh, 5, 5, 300, (v) => fresh = v),
          stepper('مراجعة (آية/أسبوع)', rev, 10, 0, 2000, (v) => rev = v),
          const SizedBox(height: 10),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'backward', label: Text('من جزء عمّ')),
              ButtonSegment(value: 'forward', label: Text('من البقرة')),
            ],
            selected: {dir},
            onSelectionChanged: (x) => setState(() => dir = x.first),
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: () async {
              final ok = await attempt(
                context,
                () => db.rpc('set_study_plan', params: {
                  'p_student': widget.student['id'],
                  'p_new': fresh,
                  'p_revision': rev,
                  'p_direction': dir,
                }),
                success: 'تم حفظ الخطة وإبلاغ ولي الأمر',
              );
              if (ok && context.mounted) Navigator.pop(context);
            },
            child: const Text('حفظ الخطة'),
          ),
        ]),
      );
}

// ───────────── Stars ─────────────

class StarsCard extends StatelessWidget {
  final List<Rec> stars;
  const StarsCard(this.stars, {super.key});
  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final month = stars.where((s) {
      final d = DateTime.tryParse(asStr(s['created_at']))?.toLocal();
      return d != null && d.year == now.year && d.month == now.month;
    }).fold<int>(0, (a, s) => a + asInt(s['stars']));
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Expanded(child: Text('النجوم', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
            Text('$month ⭐ هذا الشهر', style: const TextStyle(fontWeight: FontWeight.w800, color: gold)),
          ]),
          if (stars.isEmpty) const Text('لا توجد نجوم بعد', style: TextStyle(color: Colors.black54)),
          for (final s in stars.take(5))
            KV('⭐' * asInt(s['stars']), asStr(s['reason'])),
        ]),
      ),
    );
  }
}

Future<void> giveStars(BuildContext context, Rec student) async {
  var n = 1;
  final reason = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (_) => StatefulBuilder(
      builder: (context, set) => AlertDialog(
        title: Text('نجوم لـ${asStr(student['full_name']).split(' ').first}'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 1, label: Text('⭐')),
              ButtonSegment(value: 2, label: Text('⭐⭐')),
              ButtonSegment(value: 3, label: Text('⭐⭐⭐')),
            ],
            selected: {n},
            onSelectionChanged: (x) => set(() => n = x.first),
          ),
          const SizedBox(height: 10),
          TextField(controller: reason, decoration: const InputDecoration(labelText: 'السبب', hintText: 'مثال: حفظ متقن')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('إعطاء')),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted) return;
  await attempt(
    context,
    () => db.rpc('give_stars', params: {'p_student': student['id'], 'p_stars': n, 'p_reason': reason.text.trim()}),
    success: 'تم وإبلاغ ولي الأمر',
  );
}

// ───────────── Honor board ─────────────

class HonorBoardScreen extends StatelessWidget {
  final int village;
  const HonorBoardScreen({super.key, required this.village});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('لوحة الشرف')),
        body: Loader<(List<dynamic>, List<dynamic>)>(
          load: () async => (
            await db.rpc('honor_board', params: {'p_village': village}) as List<dynamic>,
            await db.rpc('villages_board', params: {'p_village': village}) as List<dynamic>,
          ),
          builder: (context, d, reload) => Body([
            const Note('نقاط الشهر: كل نجمة = 3، كل حضور = 1، كل 10 آيات حفظ جديد = 1.'),
            Section('الأوائل هذا الشهر'),
            if (d.$1.isEmpty) const Empty('لا توجد نقاط هذا الشهر بعد'),
            for (final raw in d.$1)
              Builder(builder: (_) {
                final r = Map<String, dynamic>.from(raw as Map);
                final rank = asInt(r['rank']);
                return Card(
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: rank <= 3 ? gold : greenSoft,
                      child: Text(rank <= 3 ? ['🥇', '🥈', '🥉'][rank - 1] : '$rank'),
                    ),
                    title: Text(asStr(r['student_name']), style: const TextStyle(fontWeight: FontWeight.w800)),
                    subtitle: Text(asStr(r['halaqa'])),
                    trailing: Text('${r['points']} نقطة', style: const TextStyle(fontWeight: FontWeight.w800, color: green)),
                  ),
                );
              }),
            if (d.$2.length > 1) ...[
              const Section('منافسة قرى المركز'),
              const Text('متوسط نقاط الطالب في كل قرية', style: TextStyle(color: Colors.black54)),
              for (final raw in d.$2)
                Builder(builder: (_) {
                  final v = Map<String, dynamic>.from(raw as Map);
                  return KV('${v['village']}${v['is_mine'] == true ? ' (قريتك)' : ''}',
                      '${v['avg_points']} • ${v['students']} طالب');
                }),
            ],
          ]),
        ),
      );
}

// ───────────── Attendance (teacher) ─────────────

class AttendanceScreen extends StatefulWidget {
  final List<Rec> students;
  const AttendanceScreen({super.key, required this.students});
  @override
  State<AttendanceScreen> createState() => _AttendanceScreenState();
}

class _AttendanceScreenState extends State<AttendanceScreen> {
  DateTime day = DateTime.now();
  final status = <String, String>{};
  bool loading = true, busy = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() => loading = true);
    final rows = await db
        .from('attendance')
        .select('student_id, status')
        .eq('session_date', ymd(day))
        .inFilter('student_id', [for (final s in widget.students) s['id']]);
    status
      ..clear()
      ..addAll({for (final s in widget.students) asStr(s['id']): 'present'})
      ..addAll({for (final r in rows) asStr(r['student_id']): asStr(r['status'])});
    if (mounted) setState(() => loading = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('الحضور')),
        body: Body([
          Card(
            child: ListTile(
              leading: const Icon(Icons.event, color: green),
              title: Text('${dayNames[(day.weekday + 1) % 7]} ${dayMonth(day)}'),
              trailing: const Text('تغيير'),
              onTap: () async {
                final d = await showDatePicker(
                    context: context,
                    initialDate: day,
                    firstDate: DateTime.now().subtract(const Duration(days: 14)),
                    lastDate: DateTime.now());
                if (d != null) {
                  day = d;
                  load();
                }
              },
            ),
          ),
          const Text('الكل حاضر افتراضياً. ولي أمر الغائب يصله إشعار فوراً.', style: TextStyle(color: Colors.black54)),
          if (loading) const Padding(padding: EdgeInsets.all(30), child: Center(child: CircularProgressIndicator())),
          if (!loading)
            for (final s in widget.students)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Text(asStr(s['full_name']), style: const TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: 'present', label: Text('حاضر')),
                        ButtonSegment(value: 'absent', label: Text('غائب')),
                        ButtonSegment(value: 'excused', label: Text('بعذر')),
                      ],
                      selected: {status[asStr(s['id'])] ?? 'present'},
                      onSelectionChanged: (x) => setState(() => status[asStr(s['id'])] = x.first),
                    ),
                  ]),
                ),
              ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: busy || loading
                ? null
                : () async {
                    setState(() => busy = true);
                    final ok = await attempt(
                      context,
                      () => db.rpc('record_attendance', params: {
                        'p_date': ymd(day),
                        'p_absent': [for (final e in status.entries) if (e.value == 'absent') e.key],
                        'p_excused': [for (final e in status.entries) if (e.value == 'excused') e.key],
                      }),
                      success: 'تم حفظ الحضور',
                    );
                    if (mounted) setState(() => busy = false);
                    if (ok && context.mounted) Navigator.pop(context);
                  },
            child: const Text('حفظ الحضور'),
          ),
        ]),
      );
}

/// Attendance of a student in the last 30 days, as small dots.
class AttendanceStrip extends StatelessWidget {
  final List<Rec> rows; // newest first
  const AttendanceStrip(this.rows, {super.key});
  @override
  Widget build(BuildContext context) {
    final absent = rows.where((r) => r['status'] == 'absent').length;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Expanded(child: Text('الحضور (آخر 30 يوماً)', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
            Text(rows.isEmpty ? '—' : 'غياب $absent من ${rows.length}'),
          ]),
          const SizedBox(height: 8),
          if (rows.isEmpty) const Text('لم يُسجَّل حضور بعد', style: TextStyle(color: Colors.black54)),
          Wrap(spacing: 4, runSpacing: 4, children: [
            for (final r in rows.reversed)
              Tooltip(
                message: asStr(r['session_date']),
                child: Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: r['status'] == 'present' ? green : r['status'] == 'excused' ? gold : redInk,
                  ),
                ),
              ),
          ]),
        ]),
      ),
    );
  }
}

// ───────────── Alerts (supervisor) ─────────────

const alertLabels = {'absences': 'غياب متكرر', 'weak_mastery': 'ضعف الإتقان', 'no_progress': 'توقف الحفظ'};

class AlertsScreen extends StatelessWidget {
  const AlertsScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('طلاب يحتاجون متابعة')),
        body: Loader<List<Rec>>(
          load: () => db
              .from('student_alerts')
              .select('*, student:students!inner(id, full_name, gender, village_id, guardian:profiles!students_guardian_id_fkey(full_name, phone))')
              .isFilter('resolved_at', null)
              .eq('student.village_id', AppSession.instance.currentVillage!)
              .order('created_at', ascending: false),
          builder: (context, list, reload) => Body([
            const Text('تنبيه تلقائي عند: الغياب 3 مرات متتالية، أو «يحتاج مراجعة» 3 أسابيع، أو 4 أسابيع بلا حفظ جديد.',
                style: TextStyle(color: Colors.black54)),
            if (list.isEmpty) const Empty('لا يوجد طلاب متعثرون حالياً'),
            for (final a in list)
              Builder(builder: (_) {
                final s = Map<String, dynamic>.from(a['student'] as Map);
                final g = Map<String, dynamic>.from(s['guardian'] as Map? ?? {});
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Row(children: [
                        Avatar(asStr(s['full_name']), gender: asStr(s['gender'])),
                        const SizedBox(width: 12),
                        Expanded(child: Text(asStr(s['full_name']), style: const TextStyle(fontWeight: FontWeight.w800))),
                        Tag.bad(alertLabels[a['kind']] ?? asStr(a['kind'])),
                      ]),
                      KV('التفاصيل', asStr(a['detail'])),
                      KV('ولي الأمر', AppSession.instance.isAdmin ? '${g['full_name'] ?? ''} • ${g['phone'] ?? ''}' : '${g['full_name'] ?? ''}'),
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: TextButton(
                          onPressed: () async {
                            if (await attempt(context, () => db.rpc('resolve_alert', params: {'p_alert': a['id']}),
                                success: 'تمت المتابعة')) {
                              reload();
                            }
                          },
                          child: const Text('تمت المتابعة'),
                        ),
                      ),
                    ]),
                  ),
                );
              }),
          ]),
        ),
      );
}

// ───────────── Recorded recitations ─────────────

class RecitationsCard extends StatefulWidget {
  final Rec student;
  final bool canRecord;
  const RecitationsCard({super.key, required this.student, this.canRecord = true});
  @override
  State<RecitationsCard> createState() => _RecitationsCardState();
}

class _RecitationsCardState extends State<RecitationsCard> {
  final player = AudioPlayer();
  String? playing;
  List<Rec> items = [];

  @override
  void initState() {
    super.initState();
    player.onPlayerComplete.listen((_) => mounted ? setState(() => playing = null) : null);
    load();
  }

  @override
  void dispose() {
    player.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final r = await db
        .from('recitations')
        .select('*, by:profiles!recitations_recorded_by_fkey(full_name)')
        .eq('student_id', widget.student['id'])
        .order('created_at', ascending: false)
        .limit(20);
    if (mounted) setState(() => items = r);
  }

  Future<void> toggle(Rec r) async {
    if (playing == r['id']) {
      await player.stop();
      setState(() => playing = null);
      return;
    }
    try {
      final url = await db.storage.from('recitations').createSignedUrl(asStr(r['storage_path']), 3600);
      await player.stop();
      await player.play(UrlSource(url));
      setState(() => playing = asStr(r['id']));
    } catch (e) {
      if (mounted) showMsg(context, errorText(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('تسجيلات التسميع', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            if (items.isEmpty) const Text('لا توجد تسجيلات بعد', style: TextStyle(color: Colors.black54)),
            for (final r in items)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: IconButton.filledTonal(
                  icon: Icon(playing == r['id'] ? Icons.stop : Icons.play_arrow),
                  onPressed: () => toggle(r),
                ),
                title: Text(r['from_index'] == null
                    ? (asStr(r['note']).isEmpty ? 'تسميع' : asStr(r['note']))
                    : AyahRange(asInt(r['from_index']), asInt(r['to_index'])).label),
                subtitle: Text([
                  asStr((r['by'] as Map?)?['full_name']),
                  asStr(r['created_at']).split('T').first,
                  if (r['duration_sec'] != null) '${r['duration_sec']} ث',
                ].where((x) => x.isNotEmpty).join(' • ')),
                trailing: r['recorded_by'] == AppSession.instance.profileId
                    ? IconButton(
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () async {
                          final ok = await attempt(context, () async {
                            final path = await db.rpc('delete_recitation', params: {'p_id': r['id']});
                            await db.storage.from('recitations').remove([asStr(path)]);
                          }, success: 'تم الحذف');
                          if (ok) load();
                        },
                      )
                    : null,
              ),
            if (widget.canRecord) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.mic),
                label: const Text('تسجيل تسميع جديد'),
                onPressed: () async {
                  await Navigator.push(
                      context, MaterialPageRoute(builder: (_) => RecordRecitationScreen(student: widget.student)));
                  load();
                },
              ),
            ],
          ]),
        ),
      );
}

class RecordRecitationScreen extends StatefulWidget {
  final Rec student;
  const RecordRecitationScreen({super.key, required this.student});
  @override
  State<RecordRecitationScreen> createState() => _RecordRecitationScreenState();
}

class _RecordRecitationScreenState extends State<RecordRecitationScreen> {
  final rec = AudioRecorder();
  final note = TextEditingController();
  List<AyahRange> range = [];
  bool recording = false, busy = false;
  String? file;
  int seconds = 0;
  Timer? timer;

  @override
  void dispose() {
    timer?.cancel();
    rec.dispose();
    super.dispose();
  }

  Future<void> start() async {
    if (!await rec.hasPermission()) {
      if (mounted) showMsg(context, 'اسمح للتطبيق باستخدام الميكروفون من الإعدادات', error: true);
      return;
    }
    var path = '';
    if (!kIsWeb) {
      final dir = await getTemporaryDirectory();
      path = '${dir.path}/tasmee_${DateTime.now().millisecondsSinceEpoch}.m4a';
    }
    await rec.start(RecordConfig(encoder: kIsWeb ? AudioEncoder.opus : AudioEncoder.aacLc), path: path);
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => seconds++);
      if (seconds >= 600) stop(); // 10 minutes max
    });
    setState(() {
      recording = true;
      seconds = 0;
      file = null;
    });
  }

  Future<void> stop() async {
    timer?.cancel();
    final out = await rec.stop();
    if (mounted) {
      setState(() {
        recording = false;
        file = out;
      });
    }
  }

  Future<void> upload() async {
    if (file == null) return;
    setState(() => busy = true);
    final ext = kIsWeb ? 'webm' : 'm4a';
    final path = '${widget.student['id']}/${DateTime.now().millisecondsSinceEpoch}.$ext';
    final ok = await attempt(context, () async {
      final bytes = await XFile(file!).readAsBytes();
      await db.storage.from('recitations').uploadBinary(path, bytes,
          fileOptions: FileOptions(contentType: kIsWeb ? 'audio/webm' : 'audio/mp4'));
      await db.rpc('add_recitation', params: {
        'p_student': widget.student['id'],
        'p_path': path,
        'p_from': range.isEmpty ? null : range.first.from,
        'p_to': range.isEmpty ? null : range.first.to,
        'p_duration': seconds,
        'p_note': note.text.trim(),
      });
    }, success: 'تم إرسال التسجيل');
    if (mounted) setState(() => busy = false);
    if (ok && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('تسميع ${asStr(widget.student['full_name']).split(' ').first}')),
        body: Body([
          const SizedBox(height: 20),
          Center(
            child: Text('${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}',
                style: const TextStyle(fontSize: 40, fontWeight: FontWeight.w800)),
          ),
          const SizedBox(height: 16),
          Center(
            child: SizedBox(
              width: 96,
              height: 96,
              child: FilledButton(
                style: FilledButton.styleFrom(shape: const CircleBorder(), backgroundColor: recording ? redInk : green),
                onPressed: busy ? null : (recording ? stop : start),
                child: Icon(recording ? Icons.stop : Icons.mic, size: 40),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Center(
            child: Text(recording ? 'جارٍ التسجيل… اضغط للإيقاف' : file == null ? 'اضغط للتسجيل (حتى 10 دقائق)' : 'تم التسجيل ✓',
                style: const TextStyle(color: Colors.black54)),
          ),
          if (file != null && !recording) ...[
            const Section('ماذا سمّع؟ (اختياري)'),
            RangeEditor(single: true, ranges: range, onChanged: (r) => setState(() => range = r)),
            const SizedBox(height: 10),
            TextField(controller: note, decoration: const InputDecoration(labelText: 'ملاحظة')),
            const SizedBox(height: 16),
            FilledButton(onPressed: busy ? null : upload, child: const Text('إرسال')),
          ],
        ]),
      );
}

// ───────────── Online halaqa (Jitsi Meet) ─────────────

String meetUrl(String room) => 'https://meet.jit.si/$room';

Future<void> openRoom(BuildContext context, String room) async {
  final ok = await launchUrl(Uri.parse(meetUrl(room)), mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) showMsg(context, 'تعذّر فتح الحلقة', error: true);
}

/// Teacher: start, join, or end the online halaqa.
class OnlineHalaqaCard extends StatefulWidget {
  final Rec halaqa;
  const OnlineHalaqaCard({super.key, required this.halaqa});
  @override
  State<OnlineHalaqaCard> createState() => _OnlineHalaqaCardState();
}

class _OnlineHalaqaCardState extends State<OnlineHalaqaCard> {
  String? room;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    db
        .from('online_sessions')
        .select('room')
        .eq('halaqa_id', widget.halaqa['id'])
        .isFilter('ended_at', null)
        .maybeSingle()
        .then((r) => mounted ? setState(() => room = r == null ? null : asStr(r['room'])) : null);
  }

  @override
  Widget build(BuildContext context) => Card(
        color: room == null ? null : greenSoft,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              const Icon(Icons.videocam_outlined, color: green),
              const SizedBox(width: 8),
              Expanded(
                  child: Text(room == null ? 'حلقة أونلاين' : 'الحلقة أونلاين الآن',
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
            ]),
            const SizedBox(height: 4),
            Text(
                room == null
                    ? 'مكالمة صوت وصورة مجانية. أولياء أمور طلابك يصلهم إشعار ويدخلون من ملف الطالب.'
                    : 'طلابك يدخلون من ملف الطالب. أنهِ الحلقة عند الانتهاء.',
                style: const TextStyle(color: Colors.black54)),
            const SizedBox(height: 10),
            if (room == null)
              FilledButton.icon(
                icon: const Icon(Icons.play_arrow),
                label: const Text('ابدأ حلقة أونلاين'),
                onPressed: busy
                    ? null
                    : () async {
                        setState(() => busy = true);
                        String? r;
                        final ok = await attempt(context, () async => r = asStr(await db.rpc('start_online_session')),
                            success: 'تم إبلاغ أولياء الأمور');
                        if (mounted) setState(() => busy = false);
                        if (ok && r != null && context.mounted) {
                          setState(() => room = r);
                          await openRoom(context, r!);
                        }
                      },
              )
            else
              Row(children: [
                Expanded(
                    child: FilledButton(onPressed: () => openRoom(context, room!), child: const Text('ادخل الحلقة'))),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      if (await attempt(context, () => db.rpc('end_online_session'), success: 'انتهت الحلقة')) {
                        setState(() => room = null);
                      }
                    },
                    child: const Text('إنهاء'),
                  ),
                ),
              ]),
          ]),
        ),
      );
}

/// Guardian: a banner while his child's halaqa is online.
class OnlineBanner extends StatelessWidget {
  final String halaqaId;
  const OnlineBanner(this.halaqaId, {super.key});
  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, dynamic>?>(
        future: db.from('online_sessions').select('room').eq('halaqa_id', halaqaId).isFilter('ended_at', null).maybeSingle(),
        builder: (context, snap) {
          final r = snap.data;
          if (r == null) return const SizedBox.shrink();
          return Card(
            color: greenSoft,
            child: ListTile(
              leading: const Icon(Icons.videocam, color: green),
              title: const Text('الحلقة أونلاين الآن', style: TextStyle(fontWeight: FontWeight.w800)),
              subtitle: const Text('اضغط للدخول'),
              trailing: FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(80, 40)),
                onPressed: () => openRoom(context, asStr(r['room'])),
                child: const Text('ادخل'),
              ),
            ),
          );
        },
      );
}
