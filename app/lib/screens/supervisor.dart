import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/api.dart';
import '../data/quran.dart';
import '../ui/widgets.dart';
import 'progress.dart';
import 'guardian.dart';
import 'place.dart';

class SupervisorHome extends StatelessWidget {
  const SupervisorHome({super.key});

  @override
  Widget build(BuildContext context) => Loader<Rec>(
        load: () async => Map<String, dynamic>.from(
            await db.rpc('supervisor_dashboard', params: {'p_village': AppSession.instance.currentVillage}) as Map),
        builder: (context, d, reload) {
          final missing = (d['missing_reports'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
          Future<void> open(Widget w) async {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => w));
            reload();
          }

          return Body([
            const VillageSwitcher(),
            Stats([
              StatBox('${d['students']}', 'الطلاب (${d['awaiting_assessment']} في انتظار التقييم)'),
              StatBox('${d['teachers']}', 'المحفّظون (${d['pending_applications']} بانتظار الاعتماد)'),
              StatBox('${d['halaqas']}', 'الحلقات (${d['full_halaqas']} مكتملة)'),
              StatBox('${d['attendance_pct'] ?? '—'}%', 'متوسط الحضور (4 أسابيع)'),
            ]),
            NavTile('طلبات الانضمام للحلقات',
                icon: Icons.how_to_reg_outlined,
                trailing: asInt(d['pending_requests']) > 0 ? Tag.warn('${d['pending_requests']}') : Tag('0'),
                onTap: () => open(const RequestsScreen())),
            NavTile('طلاب يحتاجون متابعة',
                icon: Icons.warning_amber_outlined,
                trailing: asInt(d['open_alerts']) > 0 ? Tag.bad('${d['open_alerts']}') : Tag('0'),
                onTap: () => open(const AlertsScreen())),
            NavTile('طلبات المحفّظين واختباراتهم',
                icon: Icons.record_voice_over_outlined,
                trailing: asInt(d['pending_applications']) > 0 ? Tag.warn('${d['pending_applications']}') : Tag('0'),
                onTap: () => open(const ApplicationsScreen())),
            if (missing.isNotEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    const Text('تقارير هذا الأسبوع لم تُرفع', style: TextStyle(fontWeight: FontWeight.w800)),
                    for (final m in missing) KV(asStr(m['teacher']), '${m['students']} طالب • ${m['halaqa']}'),
                  ]),
                ),
              ),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  const Text('تقدم الحفظ في القرية', style: TextStyle(fontWeight: FontWeight.w800)),
                  KV('الأجزاء المعتمدة', '${asDouble(d['approved_juz_total']).round()}'),
                  KV('الطلاب النشطون', '${d['active_students']}'),
                ]),
              ),
            ),
            NavTile('لوحة الشرف', icon: Icons.emoji_events_outlined,
                onTap: () => open(HonorBoardScreen(village: AppSession.instance.currentVillage!))),
            if (AppSession.instance.isMainHere)
              NavTile('إدارة القرية: المناطق والمشرفون', icon: Icons.manage_accounts_outlined, onTap: () => open(const VillageManageScreen())),
          ]);
        },
      );
}

class RequestsScreen extends StatelessWidget {
  const RequestsScreen({super.key});

  Future<List<(Rec, List<String>)>> load() async {
    final rows = await db
        .from('halaqa_requests')
        .select('id, created_at, requested_by, student:students(id, full_name, gender, birth_year), halaqa:halaqas!inner(id, name, village_id)')
        .eq('status', 'pending')
        .eq('halaqa.village_id', AppSession.instance.currentVillage!)
        .order('created_at');
    final out = <(Rec, List<String>)>[];
    for (final r in rows) {
      final errs = await db.rpc('eligibility_errors', params: {
        'p_student': (r['student'] as Map)['id'],
        'p_halaqa': (r['halaqa'] as Map)['id'],
      });
      out.add((r, [for (final e in (errs as List? ?? [])) asStr(e)]));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('طلبات الانضمام')),
        body: Loader<List<(Rec, List<String>)>>(
          load: load,
          builder: (context, list, reload) => Body([
            const Text('يُحجز المقعد عند الموافقة.', style: TextStyle(color: Colors.black54)),
            if (list.isEmpty) const Empty('لا توجد طلبات معلقة'),
            for (final (r, errs) in list)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(children: [
                      Avatar(asStr((r['student'] as Map)['full_name']), gender: asStr((r['student'] as Map)['gender'])),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(asStr((r['student'] as Map)['full_name']), style: const TextStyle(fontWeight: FontWeight.w800)),
                          Text('${DateTime.now().year - asInt((r['student'] as Map)['birth_year'])} سنة ← ${(r['halaqa'] as Map)['name']}',
                              style: const TextStyle(color: Colors.black54)),
                        ]),
                      ),
                    ]),
                    if (errs.isNotEmpty) Note('لا يمكن الموافقة: ${errs.join('، ')}', error: true),
                    const SizedBox(height: 10),
                    Row(children: [
                      Expanded(
                        child: FilledButton(
                          onPressed: errs.isNotEmpty
                              ? null
                              : () async {
                                  if (await attempt(context, () => db.rpc('decide_request', params: {'p_request': r['id'], 'p_approve': true}),
                                      success: 'تمت الموافقة')) {
                                    reload();
                                  }
                                },
                          child: const Text('موافقة'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () async {
                            final reason = await askText(context, 'سبب الرفض', errs.isEmpty ? '' : errs.first);
                            if (reason == null) return;
                            if (await attempt(
                                context,
                                () => db.rpc('decide_request',
                                    params: {'p_request': r['id'], 'p_approve': false, 'p_reason': reason}),
                                success: 'تم الرفض وإبلاغ ولي الأمر')) {
                              reload();
                            }
                          },
                          child: const Text('رفض'),
                        ),
                      ),
                    ]),
                  ]),
                ),
              ),
          ]),
        ),
      );
}

Future<String?> askText(BuildContext context, String title, [String initial = '']) {
  final c = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (_) => AlertDialog(
      title: Text(title),
      content: TextField(controller: c, autofocus: true, maxLines: 3),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(context, c.text.trim()), child: const Text('تأكيد')),
      ],
    ),
  );
}

class ApplicationsScreen extends StatelessWidget {
  const ApplicationsScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('طلبات المحفّظين')),
        body: Loader<(List<Rec>, List<Rec>)>(
          load: () async => (
            await db
                .from('teacher_applications')
                .select('*, profile:profiles(full_name, phone), assessments:teacher_assessments(scheduled_at, created_at)')
                .eq('village_id', AppSession.instance.currentVillage!)
                .inFilter('status', ['pending', 'scheduled', 'retest'])
                .order('created_at'),
            await db.from('teacher_directory').select().eq('village_id', AppSession.instance.currentVillage!).order('full_name'),
          ),
          builder: (context, d, reload) => Body([
            const Note('الاختبار مكالمة واتساب خارج التطبيق. حدّد الموعد هنا ثم سجّل النتيجة.'),
            if (d.$1.isEmpty) const Empty('لا توجد طلبات'),
            for (final a in d.$1) _ApplicationCard(a: a, onChanged: reload),
            Section('المحفّظون المعتمدون (${d.$2.length})'),
            for (final t in d.$2)
              NavTile(asStr(t['full_name']),
                  leading: Avatar(asStr(t['full_name']), teacher: true), subtitle: t['gender'] == 'f' ? 'محفّظة' : 'محفّظ'),
          ]),
        ),
      );
}

class _ApplicationCard extends StatelessWidget {
  final Rec a;
  final VoidCallback onChanged;
  const _ApplicationCard({required this.a, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final p = Map<String, dynamic>.from(a['profile'] as Map? ?? {});
    final sched = (a['assessments'] as List? ?? [])
        .map((e) => asStr((e as Map)['scheduled_at']))
        .where((s) => s.isNotEmpty)
        .toList()
      ..sort();
    final at = sched.isEmpty ? null : DateTime.tryParse(sched.last)?.toLocal();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Avatar(asStr(p['full_name']), teacher: true),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(asStr(p['full_name']), style: const TextStyle(fontWeight: FontWeight.w800)),
                Text('${a['teacher_gender'] == 'f' ? 'محفّظة' : 'محفّظ'}${AppSession.instance.isAdmin ? ' • واتساب: ${p['phone']}' : ''}',
                    textDirection: TextDirection.rtl, style: const TextStyle(color: Colors.black54)),
              ]),
            ),
            a['status'] == 'scheduled' ? Tag.warn('موعد محدد') : Tag.bad('بانتظار موعد'),
          ]),
          if (at != null) KV('موعد الاختبار', '${ymd(at)} ${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}'),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () async {
                  final date = await showDatePicker(
                      context: context,
                      initialDate: DateTime.now().add(const Duration(days: 1)),
                      firstDate: DateTime.now(),
                      lastDate: DateTime.now().add(const Duration(days: 120)));
                  if (date == null || !context.mounted) return;
                  final time = await showTimePicker(context: context, initialTime: const TimeOfDay(hour: 19, minute: 0));
                  if (time == null || !context.mounted) return;
                  final when = DateTime(date.year, date.month, date.day, time.hour, time.minute);
                  if (await attempt(
                      context,
                      () => db.rpc('schedule_teacher_test',
                          params: {'p_application': a['id'], 'p_at': when.toUtc().toIso8601String()}),
                      success: 'تم إرسال الموعد')) {
                    onChanged();
                  }
                },
                child: Text(at == null ? 'تحديد الموعد' : 'تغيير الموعد'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton(
                onPressed: () async {
                  await Navigator.push(context, MaterialPageRoute(builder: (_) => TeacherResultScreen(application: a)));
                  onChanged();
                },
                child: const Text('تسجيل النتيجة'),
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}

class TeacherResultScreen extends StatefulWidget {
  final Rec application;
  const TeacherResultScreen({super.key, required this.application});
  @override
  State<TeacherResultScreen> createState() => _TeacherResultScreenState();
}

class _TeacherResultScreenState extends State<TeacherResultScreen> {
  String result = 'approved';
  List<AyahRange> scope = [];
  final notes = TextEditingController();

  @override
  void initState() {
    super.initState();
    db
        .from('memorization_ranges')
        .select('from_index, to_index')
        .eq('application_id', widget.application['id'])
        .then((rows) => setState(() => scope = mergeRanges(rows.map(AyahRange.fromJson))));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('نتيجة الاختبار')),
        body: Body([
          const SizedBox(height: 8),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'approved', label: Text('معتمد')),
              ButtonSegment(value: 'retest', label: Text('إعادة اختبار')),
              ButtonSegment(value: 'rejected', label: Text('غير معتمد')),
            ],
            selected: {result},
            onSelectionChanged: (x) => setState(() => result = x.first),
          ),
          if (result == 'approved') ...[
            const Section('النطاق المعتمد'),
            const Text('عدّله حسب ما ثبت في الاختبار. لن يعتمد المحفّظ لطلابه حفظاً خارجه.',
                style: TextStyle(color: Colors.black54)),
            RangeEditor(ranges: scope, onChanged: (r) => setState(() => scope = r)),
          ],
          const SizedBox(height: 12),
          TextField(controller: notes, maxLines: 3, decoration: const InputDecoration(labelText: 'ملاحظات')),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: () async {
              if (result == 'approved' && scope.isEmpty) return showMsg(context, 'أضف النطاق المعتمد', error: true);
              final ok = await attempt(
                context,
                () => db.rpc('record_teacher_result', params: {
                  'p_application': widget.application['id'],
                  'p_result': result,
                  'p_scope': result == 'approved' ? rangesJson(scope) : [{'f': 1, 't': 1}],
                  'p_notes': notes.text.trim(),
                }),
                success: 'تم حفظ النتيجة',
              );
              if (ok && context.mounted) Navigator.pop(context);
            },
            child: const Text('حفظ النتيجة'),
          ),
        ]),
      );
}

class HalaqasScreen extends StatelessWidget {
  const HalaqasScreen({super.key});

  @override
  Widget build(BuildContext context) => Loader<List<Rec>>(
        load: () => db.from('halaqa_overview').select().eq('village_id', AppSession.instance.currentVillage!).order('name'),
        builder: (context, list, reload) => Body([
          const VillageSwitcher(),
          Text('${list.length} حلقة • 10 طلاب كحد أقصى', style: const TextStyle(color: Colors.black54)),
          for (final h in list)
            NavTile(
              asStr(h['name']),
              leading: Avatar(asStr(h['teacher_name']), teacher: true),
              subtitle: '${h['teacher_name']} • ${groupLabels[h['student_group']]} ${h['age_band']} • ${h['level_name']}${h['area_name'] == null ? '' : ' • ${h['area_name']}'}',
              trailing: Text('${h['seats_taken']}/${h['capacity']}', style: const TextStyle(fontWeight: FontWeight.w800)),
              onTap: () async {
                await Navigator.push(context, MaterialPageRoute(builder: (_) => HalaqaDetailScreen(halaqa: h)));
                reload();
              },
            ),
          const SizedBox(height: 14),
          if (AppSession.instance.isMainHere)
            FilledButton.icon(
              icon: const Icon(Icons.add),
              label: const Text('إنشاء حلقة'),
              onPressed: () async {
                await Navigator.push(context, MaterialPageRoute(builder: (_) => const CreateHalaqaScreen()));
                reload();
              },
            ),
        ]),
      );
}

class HalaqaDetailScreen extends StatelessWidget {
  final Rec halaqa;
  const HalaqaDetailScreen({super.key, required this.halaqa});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(asStr(halaqa['name']))),
        body: Loader<(List<Rec>, List<Rec>)>(
          load: () async => (
            await db.from('student_overview').select().eq('halaqa_id', halaqa['id']).order('full_name'),
            await db.from('halaqa_overview').select().eq('markaz_id', halaqa['markaz_id']).neq('id', halaqa['id']).order('name'),
          ),
          builder: (context, d, reload) => Body([
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(children: [
                  KV('المحفّظ', asStr(halaqa['teacher_name'])),
                  KV('الطلاب', '${groupLabels[halaqa['student_group']]} • ${halaqa['age_band']} • ${halaqa['level_name']}'),
                  KV('المكان', '${halaqa['village_name']}${halaqa['area_name'] == null ? '' : ' • ${halaqa['area_name']}'}'),
                  KV('الموعد', '${daysText(halaqa['days'])} • ${timeText(halaqa['start_time'])}'),
                  KV('مكان الجلسة', asStr(halaqa['location_text'])),
                  KV('المقاعد', '${d.$1.length}/${halaqa['capacity']}'),
                ]),
              ),
            ),
            for (final s in d.$1)
              NavTile(
                asStr(s['full_name']),
                leading: Avatar(asStr(s['full_name']), gender: asStr(s['gender'])),
                subtitle: '${asInt(s['age'])} سنة • ${asStr(s['level_name'])}',
                trailing: TextButton(
                  onPressed: () => showModalBottomSheet(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => _TransferSheet(student: s, targets: d.$2, onDone: reload),
                  ),
                  child: const Text('نقل'),
                ),
              ),
          ]),
        ),
      );
}

class _TransferSheet extends StatelessWidget {
  final Rec student;
  final List<Rec> targets;
  final VoidCallback onDone;
  const _TransferSheet({required this.student, required this.targets, required this.onDone});

  @override
  Widget build(BuildContext context) => SafeArea(
        child: FutureBuilder<List<List<String>>>(
          future: Future.wait([
            for (final t in targets)
              db
                  .rpc('eligibility_errors', params: {'p_student': student['id'], 'p_halaqa': t['id']})
                  .then((v) => [for (final e in (v as List? ?? [])) asStr(e)]),
          ]),
          builder: (context, snap) {
            if (!snap.hasData) return const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()));
            final errs = snap.data!;
            return ListView(shrinkWrap: true, padding: const EdgeInsets.all(16), children: [
              Text('نقل ${student['full_name']}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const Text('التقارير القديمة تنتقل مع الطالب.', style: TextStyle(color: Colors.black54)),
              for (var i = 0; i < targets.length; i++)
                Card(
                  child: ListTile(
                    title: Text('${targets[i]['name']} • ${targets[i]['village_name']} (${targets[i]['seats_taken']}/${targets[i]['capacity']})'),
                    subtitle: Text(errs[i].isEmpty ? 'مسموح' : errs[i].join('، '),
                        style: TextStyle(color: errs[i].isEmpty ? green : redInk)),
                    trailing: FilledButton(
                      style: FilledButton.styleFrom(minimumSize: const Size(80, 40)),
                      onPressed: errs[i].isNotEmpty
                          ? null
                          : () async {
                              if (await attempt(
                                  context,
                                  () => db.rpc('transfer_student', params: {'p_student': student['id'], 'p_to': targets[i]['id']}),
                                  success: 'تم النقل')) {
                                if (context.mounted) Navigator.pop(context);
                                onDone();
                              }
                            },
                      child: const Text('نقل'),
                    ),
                  ),
                ),
            ]);
          },
        ),
      );
}

class CreateHalaqaScreen extends StatefulWidget {
  const CreateHalaqaScreen({super.key});
  @override
  State<CreateHalaqaScreen> createState() => _CreateHalaqaScreenState();
}

class _CreateHalaqaScreenState extends State<CreateHalaqaScreen> {
  final name = TextEditingController();
  String? teacher;
  String group = 'kids';

  /// Age bands that end before the female/male-teacher age (14 by default).
  List<Rec> kidsBands(AppSession s) {
    final limit = [asInt(s.settings['female_teacher_min_age'], 14), asInt(s.settings['male_teacher_min_age'], 14)]
        .reduce((a, b) => a < b ? a : b);
    return s.ageBands.where((b) => asInt(b['max_age']) < limit).toList();
  }

  int? band, level, area;
  List<Rec> areas = [];

  @override
  Widget build(BuildContext context) {
    final s = AppSession.instance;
    return Scaffold(
      appBar: AppBar(title: Text('إنشاء حلقة في ${s.villageName}')),
      body: Loader<List<Rec>>(
        load: () async {
          // Teachers of this markaz (a teacher may teach in a neighbouring village).
          final teachers = await db.from('teacher_directory').select().eq('markaz_id', s.village!['markaz_id']).order('full_name');
          final taken = await db.from('halaqas').select('teacher_id');
          final used = {for (final t in taken) asStr(t['teacher_id'])};
          areas = await villageAreas(s.currentVillage!);
          return teachers.where((t) => !used.contains(asStr(t['id']))).toList();
        },
        builder: (context, teachers, reload) => Body([
          if (teachers.isEmpty) const Note('كل المحفّظين المعتمدين لديهم حلقات. اعتمد محفّظاً جديداً أولاً.'),
          DropdownButtonFormField<String>(
            initialValue: teacher,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'المحفّظ'),
            items: [
              for (final t in teachers)
                DropdownMenuItem(value: asStr(t['id']), child: Text('${t['full_name']} (${t['gender'] == 'f' ? 'محفّظة' : 'محفّظ'} • ${t['village_name'] ?? ''})'))
            ],
            onChanged: (v) => setState(() => teacher = v),
          ),
          const SizedBox(height: 12),
          TextField(controller: name, decoration: const InputDecoration(labelText: 'اسم الحلقة', hintText: 'مثال: حلقة الفجر')),
          const SizedBox(height: 12),
          const Text('الطلاب', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final e in groupLabels.entries)
              ChoiceChip(
                label: Text(e.value),
                selected: group == e.key,
                onSelected: (_) => setState(() {
                  group = e.key;
                  if (group == 'kids' && !kidsBands(s).any((b) => asInt(b['id']) == band)) band = null;
                }),
              ),
          ]),
          if (group == 'kids')
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Note('حلقة مختلطة للأولاد والبنات تحت 14 سنة، ويحفّظها محفّظ أو محفّظة.'),
            ),
          const SizedBox(height: 12),
          for (final (label, list, value, assign) in [
            ('الفئة العمرية', group == 'kids' ? kidsBands(s) : s.ageBands, band, (int? v) => band = v),
            ('المستوى', s.levels, level, (int? v) => level = v),
            if (areas.isNotEmpty) ('المنطقة في القرية (اختياري)', areas, area, (int? v) => area = v),
          ]) ...[
            DropdownButtonFormField<int>(
              key: ValueKey('$label$group'),
              initialValue: value,
              decoration: InputDecoration(labelText: label),
              items: [for (final x in list) DropdownMenuItem(value: asInt(x['id']), child: Text(asStr(x['name'])))],
              onChanged: (v) => setState(() => assign(v)),
            ),
            const SizedBox(height: 12),
          ],
          const Note('السعة 10 طلاب. الموعد والمكان يحددهما المحفّظ من حسابه.'),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () async {
              if (teacher == null || band == null || level == null || name.text.trim().isEmpty) {
                return showMsg(context, 'أكمل كل البيانات', error: true);
              }
              final ok = await attempt(
                context,
                () => db.rpc('create_halaqa', params: {
                  'p_teacher': teacher,
                  'p_name': name.text.trim(),
                  'p_group': group,
                  'p_age_band': band,
                  'p_level': level,
                  'p_village': s.currentVillage,
                  'p_area': area,
                  'p_capacity': 10,
                }),
                success: 'تم إنشاء الحلقة وإبلاغ المحفّظ',
              );
              if (ok && context.mounted) Navigator.pop(context);
            },
            child: const Text('إنشاء'),
          ),
        ]),
      ),
    );
  }
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late int female = asInt(AppSession.instance.settings['female_teacher_min_age'], 14);
  late int male = asInt(AppSession.instance.settings['male_teacher_min_age'], 14);

  @override
  Widget build(BuildContext context) {
    final s = AppSession.instance;
    Widget ageRow(String label, int value, ValueChanged<int> on) => Card(
          child: ListTile(
            title: Text(label),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(onPressed: value > 6 ? () => setState(() => on(value - 1)) : null, icon: const Icon(Icons.remove)),
              Text('$value', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              IconButton(onPressed: value < 18 ? () => setState(() => on(value + 1)) : null, icon: const Icon(Icons.add)),
            ]),
          ),
        );
    return Body([
        const Section('قاعدة المحفّظ (لكل القرى)'),
        ageRow('البنات من سن (مع محفّظة فقط)', female, (v) => female = v),
        ageRow('البنين من سن (مع محفّظ فقط)', male, (v) => male = v),
        const SizedBox(height: 10),
        FilledButton(
          onPressed: () async {
            if (await attempt(context,
                () => db.rpc('update_settings', params: {'p_female_min_age': female, 'p_male_min_age': male}),
                success: 'تم الحفظ — القواعد تُطبَّق فوراً')) {
              await s.load();
            }
          },
          child: const Text('حفظ'),
        ),
        const Section('الفئات العمرية'),
        for (final b in s.ageBands) KV(asStr(b['name']), '${b['min_age']} – ${asInt(b['max_age']) > 100 ? '∞' : b['max_age']}'),
        const Section('المستويات (حسب الحفظ المعتمد)'),
        for (final l in s.levels) KV(asStr(l['name']), 'من ${l['min_juz']} إلى أقل من ${l['max_juz']} جزء'),
        const Section('مقياس الإتقان'),
        Text(s.mastery.map((m) => m['name']).join(' • ')),
      ]);
  }
}

class ExportScreen extends StatelessWidget {
  const ExportScreen({super.key});

  static String csv(List<List<Object?>> rows) => rows
      .map((r) => r.map((c) {
            final s = asStr(c).replaceAll('"', '""');
            return RegExp(r'[,"\n\t]').hasMatch(s) ? '"$s"' : s;
          }).join('\t'))
      .join('\n');

  @override
  Widget build(BuildContext context) => Loader<List<Rec>>(
        load: () => db.from('student_overview').select().eq('village_id', AppSession.instance.currentVillage!).order('full_name'),
        builder: (context, list, reload) {
          final rows = <List<Object?>>[
            ['الاسم', 'النوع', 'السن', 'الحلقة', 'المحفّظ', 'المستوى', 'المعتمد (جزء)', 'الحالة'],
            for (final s in list)
              [
                s['full_name'],
                s['gender'] == 'f' ? 'أنثى' : 'ذكر',
                s['age'],
                s['halaqa_name'],
                s['teacher_name'],
                s['level_name'],
                asDouble(s['approved_juz']).toStringAsFixed(1),
                statusLabels[s['status']] ?? s['status'],
              ],
          ];
          return Body([
            const VillageSwitcher(),
            Text('${list.length} طالب', style: const TextStyle(color: Colors.black54)),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columns: [for (final c in rows.first) DataColumn(label: Text(asStr(c)))],
                rows: [
                  for (final r in rows.skip(1).take(50))
                    DataRow(cells: [for (final c in r) DataCell(Text(asStr(c)))]),
                ],
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              icon: const Icon(Icons.copy),
              label: const Text('نسخ الجدول للصق في Excel'),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: csv(rows)));
                if (context.mounted) showMsg(context, 'تم النسخ — الصقه في Excel');
              },
            ),
            const Note('تصدير ملف Excel وPDF مباشرة سيُضاف في التحديث القادم.'),
          ]);
        },
      );
}
