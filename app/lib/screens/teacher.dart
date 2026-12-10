import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/quran.dart';
import '../ui/widgets.dart';
import 'progress.dart';
import 'guardian.dart';

class _TeacherData {
  final List<AyahRange> scope;
  final Rec? halaqa;
  final List<Rec> students;
  final Set<String> reportedThisWeek;
  final int attendancePct;
  final int awaiting;
  _TeacherData(this.scope, this.halaqa, this.students, this.reportedThisWeek, this.attendancePct, this.awaiting);
}

Future<_TeacherData> loadTeacher() async {
  final me = AppSession.instance.profileId;
  final scope = await teacherScope(me);
  final halaqa = await db.from('halaqa_overview').select().eq('teacher_id', me).maybeSingle();
  var students = <Rec>[];
  final reported = <String>{};
  var pct = 0;
  if (halaqa != null) {
    students = await db.from('student_overview').select().eq('halaqa_id', halaqa['id']).order('full_name');
    final week = ymd(weekStart());
    final reps = await db.from('weekly_reports').select('student_id, week_start, attendance_count, sessions_count').eq('teacher_id', me);
    for (final r in reps) {
      if (r['week_start'] == week) reported.add(asStr(r['student_id']));
    }
    final att = reps.fold<int>(0, (s, r) => s + asInt(r['attendance_count']));
    final ses = reps.fold<int>(0, (s, r) => s + asInt(r['sessions_count']));
    pct = ses == 0 ? 0 : (att * 100 / ses).round();
  }
  final waiting = await db.from('student_overview').select('id').eq('status', 'awaiting_assessment');
  return _TeacherData(scope, halaqa, students, reported, pct, waiting.length);
}

class TeacherHome extends StatelessWidget {
  const TeacherHome({super.key});

  @override
  Widget build(BuildContext context) => Loader<_TeacherData>(
        load: loadTeacher,
        builder: (context, d, reload) {
          final p = AppSession.instance.profile ?? {};
          final h = d.halaqa;
          final due = d.students.where((s) => !d.reportedThisWeek.contains(s['id'])).toList();
          Future<void> open(Widget w) async {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => w));
            reload();
          }

          return Body([
            Card(
              child: ListTile(
                leading: Avatar(asStr(p['full_name']), teacher: true),
                title: Text(asStr(p['full_name']), style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text('${p['gender'] == 'f' ? 'محفّظة معتمدة' : 'محفّظ معتمد'} • نطاق الاعتماد: ${d.scope.map((r) => r.label).join('، ')}'),
              ),
            ),
            if (h == null)
              const Note('لم تُنشأ لك حلقة بعد. سينشئها المشرف ويصلك إشعار.')
            else
              Stats([
                StatBox('${d.students.length}/${h['capacity']}', 'عدد الطلاب'),
                StatBox('${d.attendancePct}%', 'نسبة الحضور'),
                StatBox('${due.length}', 'تقارير مطلوبة هذا الأسبوع'),
                StatBox('${d.awaiting}', 'في انتظار التقييم'),
              ]),
            if (h != null) ...[
              OnlineHalaqaCard(halaqa: h),
              NavTile('إضافة تقرير أسبوعي',
                  icon: Icons.edit_note,
                  subtitle: 'الأسبوع: ${weekLabel(weekStart())}',
                  onTap: d.students.isEmpty
                      ? null
                      : () => open(WeeklyReportScreen(students: d.students, initial: (due.isEmpty ? d.students : due).first))),
              NavTile('تسجيل الحضور',
                  icon: Icons.how_to_reg_outlined,
                  subtitle: 'ولي أمر الغائب يصله إشعار فوراً',
                  onTap: d.students.isEmpty ? null : () => open(AttendanceScreen(students: d.students))),
              NavTile('موعد ومكان الحلقة', icon: Icons.schedule, onTap: () => open(HalaqaScheduleScreen(halaqa: h))),
              NavTile('لوحة الشرف', icon: Icons.emoji_events_outlined,
                  onTap: () => open(HonorBoardScreen(village: asInt(h['village_id'])))),
            ],
            NavTile('طلاب في انتظار التقييم (${d.awaiting})',
                icon: Icons.fact_check_outlined, onTap: () => open(AwaitingAssessmentScreen(scope: d.scope))),
          ]);
        },
      );
}

class TeacherHalaqa extends StatelessWidget {
  const TeacherHalaqa({super.key});

  @override
  Widget build(BuildContext context) => Loader<_TeacherData>(
        load: loadTeacher,
        builder: (context, d, reload) {
          final h = d.halaqa;
          if (h == null) return const Body([Empty('لم تُنشأ لك حلقة بعد')]);
          return Body([
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(asStr(h['name']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
                  Text('${groupLabels[h['student_group']]} • ${h['age_band']} • ${h['level_name']}',
                      style: const TextStyle(color: Colors.black54)),
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(child: ProgressBar(d.students.length / asInt(h['capacity'], 10))),
                    const SizedBox(width: 8),
                    Text('${d.students.length}/${h['capacity']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                  ]),
                  const SizedBox(height: 6),
                  Text('${daysText(h['days'])} • ${timeText(h['start_time'])} • ${asStr(h['location_text'])}',
                      style: const TextStyle(color: Colors.black54)),
                ]),
              ),
            ),
            if (d.students.isEmpty) const Empty('لا يوجد طلاب بعد'),
            for (final s in d.students)
              NavTile(
                asStr(s['full_name']),
                leading: Avatar(asStr(s['full_name']), gender: asStr(s['gender'])),
                subtitle: '${asInt(s['age'])} سنة • ${juzWord(asDouble(s['approved_juz']))} معتمد',
                trailing: d.reportedThisWeek.contains(s['id']) ? Tag('تقرير الأسبوع ✓') : Tag.warn('تقرير مطلوب'),
                onTap: () async {
                  await Navigator.push(context,
                      MaterialPageRoute(builder: (_) => TeacherStudentScreen(student: s, all: d.students, scope: d.scope)));
                  reload();
                },
              ),
          ]);
        },
      );
}

class TeacherStudentScreen extends StatelessWidget {
  final Rec student;
  final List<Rec> all;
  final List<AyahRange> scope;
  const TeacherStudentScreen({super.key, required this.student, required this.all, required this.scope});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(asStr(student['full_name']))),
        body: Loader<(List<AyahRange>, List<Rec>, Rec?)>(
          load: () async => (
            await studentRanges(asStr(student['id']), 'approved'),
            await db.from('weekly_reports').select().eq('student_id', student['id']).order('week_start', ascending: false).limit(8),
            await db.from('study_plans').select().eq('student_id', student['id']).maybeSingle(),
          ),
          builder: (context, d, reload) => Body([
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  KV('المعتمد', d.$1.isEmpty ? '—' : d.$1.map((r) => r.label).join('، ')),
                  KV('المستوى', asStr(student['level_name'])),
                  KV('الإتقان', asStr(student['mastery_name']).isEmpty ? '—' : asStr(student['mastery_name'])),
                ]),
              ),
            ),
            PlanCard(
              plan: d.$3,
              approved: d.$1,
              onEdit: () async {
                await Navigator.push(
                    context, MaterialPageRoute(builder: (_) => StudyPlanScreen(student: student, plan: d.$3)));
                reload();
              },
            ),
            if (d.$1.isNotEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    JuzGrid(d.$1),
                    if (khatmEstimate(asDouble(student['approved_juz']), d.$2, d.$3) case final k?) ...[
                      const SizedBox(height: 10),
                      Text(k, style: const TextStyle(color: Colors.black54)),
                    ],
                  ]),
                ),
              ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () async {
                await Navigator.push(
                    context, MaterialPageRoute(builder: (_) => WeeklyReportScreen(students: all, initial: student)));
                reload();
              },
              child: const Text('إضافة تقرير أسبوعي'),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              icon: const Icon(Icons.star_outline),
              label: const Text('إعطاء نجوم'),
              onPressed: () => giveStars(context, student),
            ),
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: () async {
                await Navigator.push(context, MaterialPageRoute(builder: (_) => AssessScreen(student: student, scope: scope)));
                reload();
              },
              child: const Text('تقييم / اعتماد حفظ'),
            ),
            RecitationsCard(student: student),
            const Section('آخر التقارير'),
            if (d.$2.isEmpty) const Empty('لا توجد تقارير'),
            for (final r in d.$2.take(6)) ReportCard(r),
          ]),
        ),
      );
}

class AwaitingAssessmentScreen extends StatelessWidget {
  final List<AyahRange> scope;
  const AwaitingAssessmentScreen({super.key, required this.scope});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('انتظار التقييم')),
        body: Loader<List<Rec>>(
          load: () => db.from('student_overview').select().eq('status', 'awaiting_assessment').order('full_name'),
          builder: (context, list, reload) => Body([
            const Text('يُختبر الطالب حضورياً، ثم تسجّل هنا حفظه المعتمد.', style: TextStyle(color: Colors.black54)),
            if (list.isEmpty) const Empty('لا يوجد طلاب في انتظار التقييم'),
            for (final s in list)
              NavTile(
                asStr(s['full_name']),
                leading: Avatar(asStr(s['full_name']), gender: asStr(s['gender'])),
                subtitle: '${asInt(s['age'])} سنة • المُعلن: ${juzWord(asDouble(s['claimed_juz']))}',
                onTap: () async {
                  await Navigator.push(context, MaterialPageRoute(builder: (_) => AssessScreen(student: s, scope: scope)));
                  reload();
                },
              ),
          ]),
        ),
      );
}

class AssessScreen extends StatefulWidget {
  final Rec student;
  final List<AyahRange> scope;
  const AssessScreen({super.key, required this.student, required this.scope});
  @override
  State<AssessScreen> createState() => _AssessScreenState();
}

class _AssessScreenState extends State<AssessScreen> {
  List<AyahRange> claimed = [], approved = [];
  int? mastery;
  final goal = TextEditingController();
  DateTime goalDate = DateTime.now().add(const Duration(days: 90));
  bool loading = true, busy = false;

  @override
  void initState() {
    super.initState();
    () async {
      final id = asStr(widget.student['id']);
      claimed = await studentRanges(id, 'claimed');
      approved = await studentRanges(id, 'approved');
      final g = await db.from('goals').select().eq('student_id', id).eq('status', 'active').maybeSingle();
      if (g != null) {
        goal.text = asStr(g['description']);
        goalDate = DateTime.tryParse(asStr(g['target_date'])) ?? goalDate;
      }
      mastery = AppSession.instance.mastery.isNotEmpty ? asInt(AppSession.instance.mastery[2 < AppSession.instance.mastery.length ? 2 : 0]['id']) : null;
      if (mounted) setState(() => loading = false);
    }();
  }

  Future<void> save() async {
    if (approved.isEmpty) return showMsg(context, 'أضف الحفظ المعتمد', error: true);
    setState(() => busy = true);
    final ok = await attempt(
      context,
      () => db.rpc('record_assessment', params: {
        'p_student': widget.student['id'],
        'p_approved': rangesJson(approved),
        'p_mastery': mastery,
        'p_goal': goal.text.trim().isEmpty ? null : goal.text.trim(),
        'p_goal_date': ymd(goalDate),
        'p_goal_from': null,
        'p_goal_to': null,
      }),
      success: 'تم حفظ الاعتماد',
    );
    if (mounted) setState(() => busy = false);
    if (ok && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('تقييم ${asStr(widget.student['full_name']).split(' ').first}')),
        body: loading
            ? const Center(child: CircularProgressIndicator())
            : Body([
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      const Text('المُعلن من ولي الأمر', style: TextStyle(fontWeight: FontWeight.w800)),
                      RangeChips(claimed),
                    ]),
                  ),
                ),
                const Section('الحفظ المعتمد بعد الاختبار'),
                RangeEditor(ranges: approved, scope: widget.scope, onChanged: (r) => setState(() => approved = r)),
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  initialValue: mastery,
                  decoration: const InputDecoration(labelText: 'مستوى الإتقان'),
                  items: [
                    for (final m in AppSession.instance.mastery)
                      DropdownMenuItem(value: asInt(m['id']), child: Text(asStr(m['name'])))
                  ],
                  onChanged: (v) => setState(() => mastery = v),
                ),
                const SizedBox(height: 12),
                TextField(controller: goal, decoration: const InputDecoration(labelText: 'الهدف التالي', hintText: 'مثال: إتقان جزء تبارك')),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  icon: const Icon(Icons.event),
                  label: Text('موعد الهدف: ${ymd(goalDate)}'),
                  onPressed: () async {
                    final d = await showDatePicker(
                        context: context,
                        initialDate: goalDate,
                        firstDate: DateTime.now(),
                        lastDate: DateTime.now().add(const Duration(days: 730)));
                    if (d != null) setState(() => goalDate = d);
                  },
                ),
                const Note('يُسجَّل كل تعديل باسمك والتاريخ في سجل التغييرات.'),
                const SizedBox(height: 16),
                FilledButton(onPressed: busy ? null : save, child: const Text('حفظ الاعتماد')),
              ]),
      );
}

class WeeklyReportScreen extends StatefulWidget {
  final List<Rec> students;
  final Rec initial;
  const WeeklyReportScreen({super.key, required this.students, required this.initial});
  @override
  State<WeeklyReportScreen> createState() => _WeeklyReportScreenState();
}

class _WeeklyReportScreenState extends State<WeeklyReportScreen> {
  late String studentId = asStr(widget.initial['id']);
  int sessions = 3, attendance = 3;
  int? mastery;
  List<AyahRange> newR = [], revR = [];
  final notes = TextEditingController(), next = TextEditingController();
  bool busy = false;
  final week = weekStart();

  @override
  void initState() {
    super.initState();
    final m = AppSession.instance.mastery;
    mastery = m.length > 1 ? asInt(m[1]['id']) : (m.isNotEmpty ? asInt(m.first['id']) : null);
    prefill();
  }

  /// Attendance counts from the daily register, and the week's portions from the plan.
  Future<void> prefill() async {
    final id = studentId;
    final att = await db
        .from('attendance')
        .select('status')
        .eq('student_id', id)
        .gte('session_date', ymd(week))
        .lte('session_date', ymd(week.add(const Duration(days: 6))));
    final plan = await db.from('study_plans').select().eq('student_id', id).maybeSingle();
    final approved = plan == null ? <AyahRange>[] : await studentRanges(id, 'approved');
    if (!mounted || id != studentId) return;
    setState(() {
      if (att.isNotEmpty) {
        sessions = att.length > 7 ? 7 : att.length;
        attendance = att.where((r) => r['status'] == 'present').length;
      }
      if (plan != null) {
        final (f, r) = planForWeek(plan, approved, week);
        if (newR.isEmpty && f != null) newR = [f];
        if (revR.isEmpty && r != null) revR = [r];
      }
    });
  }

  Future<void> save() async {
    setState(() => busy = true);
    final ok = await attempt(
      context,
      () => db.rpc('submit_weekly_report', params: {
        'p_student': studentId,
        'p_week_start': ymd(week),
        'p_attendance': attendance,
        'p_sessions': sessions,
        'p_new_from': newR.isEmpty ? null : newR.first.from,
        'p_new_to': newR.isEmpty ? null : newR.first.to,
        'p_rev_from': revR.isEmpty ? null : revR.first.from,
        'p_rev_to': revR.isEmpty ? null : revR.first.to,
        'p_mastery': mastery,
        'p_notes': notes.text,
        'p_next': next.text,
      }),
      success: 'تم حفظ التقرير وإبلاغ ولي الأمر',
    );
    if (mounted) setState(() => busy = false);
    if (!ok || !mounted) return;
    final idx = widget.students.indexWhere((s) => s['id'] == studentId);
    if (idx >= 0 && idx < widget.students.length - 1) {
      setState(() {
        studentId = asStr(widget.students[idx + 1]['id']);
        newR = [];
        revR = [];
        notes.clear();
        next.clear();
        attendance = sessions;
      });
      prefill();
    } else {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('التقرير الأسبوعي')),
        body: Body([
          Text('الأسبوع: ${weekLabel(week)}', style: const TextStyle(color: Colors.black54)),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            key: ValueKey(studentId),
            initialValue: studentId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'الطالب'),
            items: [
              for (final s in widget.students)
                DropdownMenuItem(value: asStr(s['id']), child: Text(asStr(s['full_name'])))
            ],
            onChanged: (v) {
              setState(() {
                studentId = v ?? studentId;
                newR = [];
                revR = [];
              });
              prefill();
            },
          ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: DropdownButtonFormField<int>(
                key: ValueKey('att$sessions$studentId'),
                initialValue: attendance > sessions ? sessions : attendance,
                decoration: const InputDecoration(labelText: 'الحضور'),
                items: [for (var i = sessions; i >= 0; i--) DropdownMenuItem(value: i, child: Text('$i من $sessions'))],
                onChanged: (v) => setState(() => attendance = v ?? attendance),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: DropdownButtonFormField<int>(
                initialValue: sessions,
                decoration: const InputDecoration(labelText: 'جلسات الأسبوع'),
                items: [for (var i = 1; i <= 7; i++) DropdownMenuItem(value: i, child: Text('$i'))],
                onChanged: (v) => setState(() => sessions = v ?? sessions),
              ),
            ),
          ]),
          const Text('الحضور والمقاطع مملوءة من سجل الحضور وخطة الطالب، ويمكنك تعديلها.',
              style: TextStyle(color: Colors.black54, fontSize: 13)),
          const Section('الحفظ الجديد'),
          RangeEditor(single: true, ranges: newR, onChanged: (r) => setState(() => newR = r)),
          const Section('المراجعة'),
          RangeEditor(single: true, ranges: revR, onChanged: (r) => setState(() => revR = r)),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            initialValue: mastery,
            decoration: const InputDecoration(labelText: 'مستوى الإتقان'),
            items: [
              for (final m in AppSession.instance.mastery) DropdownMenuItem(value: asInt(m['id']), child: Text(asStr(m['name'])))
            ],
            onChanged: (v) => setState(() => mastery = v),
          ),
          const SizedBox(height: 12),
          TextField(
              controller: notes,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'ملاحظات', hintText: 'مثال: يحتاج زيادة مراجعة سورة النازعات')),
          const SizedBox(height: 12),
          TextField(controller: next, decoration: const InputDecoration(labelText: 'الهدف / الواجب القادم')),
          const SizedBox(height: 20),
          FilledButton(onPressed: busy ? null : save, child: const Text('حفظ التقرير')),
        ]),
      );
}

class HalaqaScheduleScreen extends StatefulWidget {
  final Rec halaqa;
  const HalaqaScheduleScreen({super.key, required this.halaqa});
  @override
  State<HalaqaScheduleScreen> createState() => _HalaqaScheduleScreenState();
}

class _HalaqaScheduleScreenState extends State<HalaqaScheduleScreen> {
  late Set<int> days = {for (final d in (widget.halaqa['days'] as List? ?? [])) asInt(d)};
  late TimeOfDay time = () {
    final p = asStr(widget.halaqa['start_time']).split(':');
    return p.length >= 2 ? TimeOfDay(hour: asInt(p[0]), minute: asInt(p[1])) : const TimeOfDay(hour: 16, minute: 0);
  }();
  late int duration = asInt(widget.halaqa['duration_min'], 60);
  late final location = TextEditingController(text: asStr(widget.halaqa['location_text']));

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('موعد ومكان الحلقة')),
        body: Body([
          const Text('تتفق عليه مع طلابك، ويظهر لأولياء الأمور.', style: TextStyle(color: Colors.black54)),
          const Section('الأيام'),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (var i = 0; i < 7; i++)
              FilterChip(
                label: Text(dayNames[i]),
                selected: days.contains(i),
                onSelected: (v) => setState(() => v ? days.add(i) : days.remove(i)),
              ),
          ]),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            icon: const Icon(Icons.access_time),
            label: Text('الساعة: ${time.format(context)}'),
            onPressed: () async {
              final t = await showTimePicker(context: context, initialTime: time);
              if (t != null) setState(() => time = t);
            },
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            initialValue: [30, 45, 60, 75, 90, 120].contains(duration) ? duration : 60,
            decoration: const InputDecoration(labelText: 'المدة'),
            items: [for (final m in [30, 45, 60, 75, 90, 120]) DropdownMenuItem(value: m, child: Text('$m دقيقة'))],
            onChanged: (v) => setState(() => duration = v ?? duration),
          ),
          const SizedBox(height: 12),
          TextField(controller: location, decoration: const InputDecoration(labelText: 'المكان', hintText: 'مثال: مسجد الرحمة – الدور الأرضي')),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: () async {
              final ok = await attempt(
                context,
                () => db.rpc('update_my_halaqa_schedule', params: {
                  'p_days': (days.toList()..sort()),
                  'p_start': '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}',
                  'p_duration': duration,
                  'p_location': location.text,
                }),
                success: 'تم الحفظ وإبلاغ أولياء الأمور',
              );
              if (ok && context.mounted) Navigator.pop(context);
            },
            child: const Text('حفظ'),
          ),
        ]),
      );
}
