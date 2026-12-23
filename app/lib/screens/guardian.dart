import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/quran.dart';
import '../ui/widgets.dart';
import 'progress.dart';

Future<List<Rec>> myStudents() {
  final me = AppSession.instance.profileId;
  return db.from('student_overview').select().or('guardian_id.eq.$me,self_profile_id.eq.$me').order('birth_year');
}

String daysText(dynamic days) {
  final d = (days as List?)?.map((e) => asInt(e)).toList() ?? [];
  return d.isEmpty ? 'لم يُحدد' : d.map((i) => dayNames[i]).join('، ');
}

String timeText(dynamic t) {
  final s = asStr(t);
  return s.length >= 5 ? s.substring(0, 5) : s;
}

class GuardianHome extends StatelessWidget {
  const GuardianHome({super.key});

  @override
  Widget build(BuildContext context) => Loader<List<Rec>>(
        load: myStudents,
        builder: (context, kids, reload) {
          final hasSelf = kids.any((k) => k['self_profile_id'] == AppSession.instance.profileId);
          Future<void> open(Widget w) async {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => w));
            reload();
          }

          return Body([
            Section('أبنائي (${kids.length})'),
            if (kids.isEmpty) const Empty('لم تُضف أبناء بعد.\nأضف طفلك وسجّل حفظه، ثم يختبره محفّظ حضورياً.'),
            for (final k in kids)
              NavTile(
                asStr(k['full_name']),
                leading: Avatar(asStr(k['full_name']), gender: asStr(k['gender'])),
                subtitle: [
                  '${asInt(k['age'])} سنة',
                  if (k['halaqa_name'] != null) asStr(k['halaqa_name']),
                  if (k['level_name'] != null) asStr(k['level_name']),
                ].join(' • '),
                trailing: Tag.status(asStr(k['status'])),
                onTap: () => open(StudentScreen(studentId: asStr(k['id']))),
              ),
            const SizedBox(height: 14),
            FilledButton.icon(
              icon: const Icon(Icons.add),
              label: const Text('إضافة طفل'),
              onPressed: () => open(const AddStudentScreen()),
            ),
            if (!hasSelf) ...[
              const SizedBox(height: 10),
              OutlinedButton(onPressed: () => open(const AddStudentScreen(self: true)), child: const Text('أضفني كطالب')),
            ],
            if (AppSession.instance.villageId != null)
              NavTile('لوحة الشرف', icon: Icons.emoji_events_outlined,
                  onTap: () => open(HonorBoardScreen(village: AppSession.instance.villageId!))),
          ]);
        },
      );
}

class AddStudentScreen extends StatefulWidget {
  final bool self;
  const AddStudentScreen({super.key, this.self = false});
  @override
  State<AddStudentScreen> createState() => _AddStudentScreenState();
}

class _AddStudentScreenState extends State<AddStudentScreen> {
  final name = TextEditingController(), year = TextEditingController();
  String gender = 'm';
  List<AyahRange> claimed = [];
  bool busy = false;

  Future<void> save() async {
    if (!widget.self && (name.text.trim().length < 2 || int.tryParse(year.text) == null)) {
      return showMsg(context, 'اكتب الاسم وسنة الميلاد', error: true);
    }
    if (claimed.isEmpty) return showMsg(context, 'أضف الحفظ الحالي (ولو سورة الفاتحة)', error: true);
    setState(() => busy = true);
    final ok = await attempt(
      context,
      () => db.rpc('add_student', params: {
        'p_full_name': widget.self ? asStr(AppSession.instance.profile?['full_name']) : name.text.trim(),
        'p_gender': widget.self ? asStr(AppSession.instance.profile?['gender']) : gender,
        'p_birth_year': widget.self ? asInt(AppSession.instance.profile?['birth_year']) : int.parse(year.text),
        'p_claimed': rangesJson(claimed),
        'p_self': widget.self,
      }),
      success: 'تمت الإضافة • بانتظار الاختبار الحضوري',
    );
    if (mounted) setState(() => busy = false);
    if (ok && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.self ? 'أضفني كطالب' : 'إضافة طفل')),
        body: Body([
          if (widget.self)
            Note('ستُضاف كطالب بالغ باسم ${asStr(AppSession.instance.profile?['full_name'])}.')
          else ...[
            const SizedBox(height: 8),
            TextField(controller: name, decoration: const InputDecoration(labelText: 'اسم الطفل')),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: SegmentedButton<String>(
                  segments: const [ButtonSegment(value: 'm', label: Text('ولد')), ButtonSegment(value: 'f', label: Text('بنت'))],
                  selected: {gender},
                  onSelectionChanged: (x) => setState(() => gender = x.first),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 130,
                child: TextField(
                    controller: year,
                    keyboardType: TextInputType.number,
                    inputFormatters: const [LatinDigits()],
                    decoration: const InputDecoration(labelText: 'سنة الميلاد')),
              ),
            ]),
          ],
          const Section('الحفظ الحالي (المُعلن)'),
          const SizedBox(height: 6),
          RangeEditor(ranges: claimed, onChanged: (r) => setState(() => claimed = r)),
          const Note('الحفظ المُعلن بداية للاختبار فقط، ولا يصبح معتمداً إلا بعد اختبار حضوري مع محفّظ.'),
          const SizedBox(height: 20),
          FilledButton(onPressed: busy ? null : save, child: const Text('حفظ')),
        ]),
      );
}

class _StudentData {
  final Rec s;
  final List<AyahRange> claimed, approved;
  final Rec? goal, halaqa, request, lastRejected;
  final List<Rec> reports;
  final Rec? month, plan;
  final List<Rec> stars, attendance;
  _StudentData(this.s, this.claimed, this.approved, this.goal, this.halaqa, this.request, this.lastRejected, this.reports,
      this.month, this.plan, this.stars, this.attendance);
}

class StudentScreen extends StatefulWidget {
  final String studentId;
  const StudentScreen({super.key, required this.studentId});
  @override
  State<StudentScreen> createState() => _StudentScreenState();
}

class _StudentScreenState extends State<StudentScreen> {
  int tab = 0;

  Future<_StudentData> load() async {
    final id = widget.studentId;
    final s = await db.from('student_overview').select().eq('id', id).single();
    final claimed = await studentRanges(id, 'claimed');
    final approved = await studentRanges(id, 'approved');
    final goal = await db.from('goals').select().eq('student_id', id).eq('status', 'active').maybeSingle();
    final halaqaId = s['halaqa_id'] ?? s['pending_halaqa_id'];
    final halaqa = halaqaId == null ? null : await db.from('halaqa_overview').select().eq('id', halaqaId).maybeSingle();
    final reqs = await db.from('halaqa_requests').select().eq('student_id', id).order('created_at', ascending: false).limit(3);
    final reports = await db.from('weekly_reports').select().eq('student_id', id).order('week_start', ascending: false).limit(20);
    final now = DateTime.now();
    final month = await db.rpc('monthly_report', params: {'p_student': id, 'p_month': ymd(DateTime(now.year, now.month, 1))});
    final m = (month is List && month.isNotEmpty) ? Map<String, dynamic>.from(month.first as Map) : null;
    Rec? pending, rejected;
    for (final r in reqs) {
      if (r['status'] == 'pending') pending ??= r;
      if (r['status'] == 'rejected') rejected ??= r;
    }
    final plan = await db.from('study_plans').select().eq('student_id', id).maybeSingle();
    final stars = await db.from('student_stars').select().eq('student_id', id).order('created_at', ascending: false).limit(30);
    final att = await db
        .from('attendance')
        .select('session_date, status')
        .eq('student_id', id)
        .gte('session_date', ymd(now.subtract(const Duration(days: 30))))
        .order('session_date', ascending: false);
    return _StudentData(s, claimed, approved, goal, halaqa, pending, rejected, reports, m, plan, stars, att);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('ملف الطالب')),
        body: Loader<_StudentData>(
          load: load,
          builder: (context, d, reload) {
            final s = d.s;
            return Body([
              Card(
                child: ListTile(
                  leading: Avatar(asStr(s['full_name']), gender: asStr(s['gender'])),
                  title: Text(asStr(s['full_name']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
                  subtitle: Text('${asInt(s['age'])} سنة (مواليد ${s['birth_year']}) • ${asStr(s['level_name']).isEmpty ? 'لم يُحدد المستوى' : s['level_name']}'),
                  trailing: Tag.status(asStr(s['status'])),
                ),
              ),
              if (s['halaqa_id'] != null) OnlineBanner(asStr(s['halaqa_id'])),
              const SizedBox(height: 12),
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 0, label: Text('الملخص')),
                  ButtonSegment(value: 1, label: Text('التقارير')),
                  ButtonSegment(value: 2, label: Text('الخطة')),
                  ButtonSegment(value: 3, label: Text('التسميع')),
                ],
                selected: {tab},
                onSelectionChanged: (x) => setState(() => tab = x.first),
              ),
              if (tab == 0) ..._summary(context, d, reload),
              if (tab == 1) ..._reports(d),
              if (tab == 2) ..._plan(d),
              if (tab == 3) ...[
                RecitationsCard(student: s),
                StarsCard(d.stars),
              ],
            ]);
          },
        ),
      );

  List<Widget> _summary(BuildContext context, _StudentData d, VoidCallback reload) {
    final s = d.s, h = d.halaqa;
    return [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('مستوى الحفظ', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            KV('الحفظ المُعلن', juzWord(asDouble(s['claimed_juz']))),
            KV('الحفظ المعتمد', d.approved.isEmpty ? 'بانتظار الاختبار' : juzWord(asDouble(s['approved_juz']))),
            if (s['mastery_name'] != null) KV('مستوى الإتقان', asStr(s['mastery_name'])),
          ]),
        ),
      ),
      if (s['halaqa_id'] != null) AttendanceStrip(d.attendance),
      if (d.goal != null)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('الهدف التالي', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              const SizedBox(height: 6),
              Text(asStr(d.goal!['description'])),
              if (d.goal!['target_date'] != null)
                Text('حتى ${d.goal!['target_date']}', style: const TextStyle(color: Colors.black54)),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: ProgressBar(asInt(d.goal!['progress']) / 100)),
                const SizedBox(width: 8),
                Text('${asInt(d.goal!['progress'])}%', style: const TextStyle(fontWeight: FontWeight.w800)),
              ]),
            ]),
          ),
        ),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('الحلقة', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            if (s['halaqa_id'] != null && h != null) ...[
              KV(h['teacher_gender'] == 'f' ? 'المحفّظة' : 'المحفّظ', asStr(h['teacher_name'])),
              KV('الحلقة', asStr(h['name'])),
              KV('الموعد', '${daysText(h['days'])} • ${timeText(h['start_time'])}'),
              KV('المكان', asStr(h['location_text']).isEmpty ? 'لم يُحدد' : asStr(h['location_text'])),
            ] else if (d.request != null) ...[
              const SizedBox(height: 6),
              Text('طلبت الانضمام إلى «${asStr(h?['name'])}» — بانتظار موافقة المشرف'),
              TextButton(
                onPressed: () async {
                  if (await attempt(context, () => db.rpc('cancel_request', params: {'p_request': d.request!['id']}),
                      success: 'تم إلغاء الطلب')) {
                    reload();
                  }
                },
                child: const Text('إلغاء الطلب'),
              ),
            ] else if (d.approved.isNotEmpty) ...[
              const SizedBox(height: 6),
              const Text('جاهز للانضمام لحلقة'),
              if (d.lastRejected != null) Note('رُفض الطلب السابق: ${asStr(d.lastRejected!['decision_reason'])}'),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: () async {
                  await Navigator.push(
                      context, MaterialPageRoute(builder: (_) => RequestHalaqaScreen(student: s)));
                  reload();
                },
                child: const Text('طلب الانضمام لحلقة'),
              ),
            ] else
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text('يُختبر الطالب حضورياً بواسطة محفّظ معتمد، ثم تختار له حلقة مناسبة.'),
              ),
          ]),
        ),
      ),
    ];
  }

  List<Widget> _reports(_StudentData d) => [
        if (d.month != null && asInt(d.month!['weeks']) > 0)
          Card(
            color: greenSoft,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Text('تقرير هذا الشهر', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                Stats([
                  StatBox('${asInt(d.month!['attendance_pct'])}%', 'الحضور'),
                  StatBox('${asInt(d.month!['new_ayahs'])}', 'آية حفظ جديد'),
                  StatBox(asStr(d.month!['last_mastery']).isEmpty ? '—' : asStr(d.month!['last_mastery']), 'آخر إتقان'),
                  StatBox('${asInt(d.month!['weeks'])}', 'أسابيع'),
                ]),
              ]),
            ),
          ),
        if (d.reports.isEmpty) const Empty('لا توجد تقارير بعد'),
        for (final r in d.reports) ReportCard(r),
      ];

  List<Widget> _plan(_StudentData d) => [
        if (d.s['halaqa_id'] != null) PlanCard(plan: d.plan, approved: d.approved),
        if (d.approved.isNotEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Text('خريطة الأجزاء', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                const SizedBox(height: 8),
                JuzGrid(d.approved),
                if (khatmEstimate(asDouble(d.s['approved_juz']), d.reports, d.plan) case final k?) ...[
                  const SizedBox(height: 10),
                  Note(k),
                ],
              ]),
            ),
          ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('الحفظ المعتمد', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              if (d.approved.isEmpty) const Text('لم يُعتمد بعد', style: TextStyle(color: Colors.black54)),
              RangeChips(d.approved),
            ]),
          ),
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('الحفظ المُعلن', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              RangeChips(d.claimed),
              const SizedBox(height: 6),
              const Text('لا يتحول لمعتمد إلا بعد اختبار', style: TextStyle(color: Colors.black54, fontSize: 13)),
            ]),
          ),
        ),
      ];
}

class RangeChips extends StatelessWidget {
  final List<AyahRange> ranges;
  const RangeChips(this.ranges, {super.key});
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final r in ranges)
          Container(
            margin: const EdgeInsets.only(top: 6),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(color: greenSoft, borderRadius: BorderRadius.circular(10)),
            child: Text(r.label),
          ),
        if (ranges.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('${juzWord(juzEquivalent(ranges))} • ${ranges.fold<int>(0, (s, r) => s + r.length)} آية',
                style: const TextStyle(color: Colors.black54, fontSize: 13)),
          ),
      ]);
}

class ReportCard extends StatelessWidget {
  final Rec r;
  final String? studentName;
  const ReportCard(this.r, {super.key, this.studentName});

  String rangeOf(dynamic f, dynamic t) => f == null ? '—' : AyahRange(asInt(f), asInt(t)).label;

  @override
  Widget build(BuildContext context) {
    final week = DateTime.tryParse(asStr(r['week_start'])) ?? DateTime.now();
    final mastery = AppSession.instance.mastery
        .firstWhere((m) => m['id'] == r['mastery_level_id'], orElse: () => {'name': ''})['name'];
    return Card(
      child: Container(
        decoration: const BoxDecoration(border: BorderDirectional(start: BorderSide(color: green, width: 4))),
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
                child: Text(studentName ?? 'الأسبوع: ${weekLabel(week)}',
                    style: const TextStyle(fontWeight: FontWeight.w800))),
            if (asStr(mastery).isNotEmpty) Tag(asStr(mastery)),
          ]),
          if (studentName != null) Text(weekLabel(week), style: const TextStyle(color: Colors.black54)),
          KV('الحضور', '${r['attendance_count']} من ${r['sessions_count']}'),
          KV('الحفظ الجديد', rangeOf(r['new_from'], r['new_to'])),
          KV('المراجعة', rangeOf(r['revision_from'], r['revision_to'])),
          if (asStr(r['notes']).isNotEmpty) KV('ملاحظات', asStr(r['notes'])),
          if (asStr(r['next_target']).isNotEmpty) KV('القادم', asStr(r['next_target'])),
        ]),
      ),
    );
  }
}

class RequestHalaqaScreen extends StatelessWidget {
  final Rec student;
  const RequestHalaqaScreen({super.key, required this.student});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('طلب حلقة لـ${asStr(student['full_name']).split(' ').first}')),
        body: Loader<List<dynamic>>(
          load: () async => (await db.rpc('eligible_halaqas', params: {'p_student': student['id']})) as List<dynamic>,
          builder: (context, list, reload) => Body([
            Text(
                'تظهر هنا الحلقات المناسبة فقط: نفس الفئة، والسن، والمستوى، وقاعدة المحفّظ، وبها مقاعد متاحة. حلقات قريتك أولاً ثم قرى نفس المركز.',
                style: const TextStyle(color: Colors.black54)),
            if (list.isEmpty) const Empty('لا توجد حلقة مناسبة بمقاعد متاحة حالياً.\nتواصل مع المشرف.'),
            for (final raw in list)
              Builder(builder: (context) {
                final h = Map<String, dynamic>.from(raw as Map);
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Row(children: [
                        Avatar(asStr(h['teacher_name']), teacher: true),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(asStr(h['name']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                            Text(asStr(h['teacher_name']), style: const TextStyle(color: Colors.black54)),
                          ]),
                        ),
                        Text('${h['seats_taken']}/${h['capacity']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                      ]),
                      KV('المكان', [
                        '${h['village']}${h['same_village'] == true ? ' (قريتك)' : ''}',
                        if (h['area'] != null) '${h['area']}${h['same_area'] == true ? ' ✓' : ''}',
                      ].join(' • ')),
                      KV('الموعد', '${daysText(h['days'])} • ${timeText(h['start_time'])}'),
                      KV('المكان', asStr(h['location_text']).isEmpty ? 'لم يُحدد' : asStr(h['location_text'])),
                      const SizedBox(height: 8),
                      FilledButton(
                        onPressed: () async {
                          final ok = await attempt(
                            context,
                            () => db.rpc('request_halaqa', params: {'p_student': student['id'], 'p_halaqa': h['halaqa_id']}),
                            success: 'تم إرسال الطلب للمشرف',
                          );
                          if (ok && context.mounted) Navigator.pop(context);
                        },
                        child: const Text('اطلب هذه الحلقة'),
                      ),
                    ]),
                  ),
                );
              }),
          ]),
        ),
      );
}
