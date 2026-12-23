import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/quran.dart';
import '../ui/widgets.dart';
import 'guardian.dart';
import 'place.dart';
import 'supervisor.dart';
import 'teacher.dart';

/// Bottom navigation for the role in use. A user with several roles switches from "حسابي".
class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int tab = 0;
  String? lastRole;

  @override
  Widget build(BuildContext context) {
    final s = AppSession.instance;
    final role = s.activeRole ?? 'guardian';
    if (role != lastRole) {
      tab = 0;
      lastRole = role;
    }
    final pages = <(String, IconData, Widget)>[
      if (role == 'guardian') ...[
        ('الرئيسية', Icons.home_outlined, const GuardianHome()),
      ],
      if (role == 'teacher') ...[
        ('الرئيسية', Icons.home_outlined, const TeacherHome()),
        ('حلقتي', Icons.groups_outlined, const TeacherHalaqa()),
      ],
      if (role == 'admin') ...[
        ('القرى', Icons.location_city_outlined, const AdminHome()),
        ('الإعدادات', Icons.settings_outlined, const SettingsScreen()),
      ],
      if (role == 'supervisor') ...[
        ('الرئيسية', Icons.home_outlined, const SupervisorHome()),
        ('الحلقات', Icons.groups_outlined, const HalaqasScreen()),
        ('التقارير', Icons.bar_chart, const ExportScreen()),
      ],
      ('الإشعارات', Icons.notifications_outlined, const NotificationsScreen()),
      ('حسابي', Icons.person_outline, const AccountScreen()),
    ];
    if (tab >= pages.length) tab = 0;
    return Scaffold(
      appBar: AppBar(
        title: Text(pages[tab].$1 == 'الرئيسية' ? greeting(role) : pages[tab].$1),
      ),
      body: KeyedSubtree(key: ValueKey('$role$tab${s.currentVillage}'), child: pages[tab].$3),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (i) => setState(() => tab = i),
        destinations: [for (final p in pages) NavigationDestination(icon: Icon(p.$2), label: p.$1)],
      ),
    );
  }

  String greeting(String role) {
    final first = asStr(AppSession.instance.profile?['full_name']).split(' ').first;
    switch (role) {
      case 'teacher':
        return 'حساب المحفّظ';
      case 'supervisor':
        return 'لوحة المشرف';
      case 'admin':
        return 'المدير العام';
      default:
        return 'مرحباً $first';
    }
  }
}

class NotificationsScreen extends StatelessWidget {
  const NotificationsScreen({super.key});
  @override
  Widget build(BuildContext context) => Loader<List<Rec>>(
        load: () async {
          final rows = await db.from('notifications').select().order('created_at', ascending: false).limit(100);
          await db.rpc('mark_notifications_read');
          return rows;
        },
        builder: (context, rows, reload) => Body([
          if (rows.isEmpty) const Empty('لا توجد إشعارات'),
          for (final n in rows)
            Card(
              child: ListTile(
                leading: Icon(n['read_at'] == null ? Icons.notifications_active : Icons.notifications_none, color: green),
                title: Text(asStr(n['title']), style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text([asStr(n['body']), asStr(n['created_at']).split('T').first].where((x) => x.isNotEmpty).join('\n')),
              ),
            ),
        ]),
      );
}

class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppSession.instance;
    final p = s.profile ?? {};
    return Body([
      Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(children: [
            KV('الاسم', asStr(p['full_name'])),
            KV('الإيميل', asStr(p['email'])),
            KV('الموبايل', asStr(p['phone'])),
            KV('القرية', s.placeText),
            KV('الأدوار', [
              ...s.roles.map((r) => roleLabels[r] ?? r),
              for (final v in s.myVillages)
                if (!s.isAdmin) '${roleLabels[v['role']]} (${v['village']})',
            ].join('، ')),
          ]),
        ),
      ),
      if (s.usableRoles.length > 1) ...[
        const Section('استخدام التطبيق كـ'),
        const SizedBox(height: 8),
        SegmentedButton<String>(
          segments: [
            for (final r in s.usableRoles)
              ButtonSegment(
                  value: r,
                  label: Text(const {'guardian': 'ولي أمر', 'teacher': 'محفّظ', 'supervisor': 'مشرف', 'admin': 'المدير'}[r]!)),
          ],
          selected: {s.activeRole ?? 'guardian'},
          onSelectionChanged: (x) => s.useRole(x.first),
        ),
      ],
      const SizedBox(height: 16),
      OutlinedButton.icon(
        icon: const Icon(Icons.place_outlined),
        label: const Text('تغيير قريتي'),
        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ChangePlaceScreen())),
      ),
      const SizedBox(height: 10),
      if (!s.isTeacher)
        OutlinedButton.icon(
          icon: const Icon(Icons.volunteer_activism_outlined),
          label: const Text('أرغب في التحفيظ'),
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ApplyTeacherScreen())),
        ),
      if ((s.isTeacher && s.villageId != null) || s.isSupervisor) ...[
        const SizedBox(height: 10),
        OutlinedButton.icon(
          icon: const Icon(Icons.person_add_alt),
          label: const Text('تسجيل ولي أمر بالنيابة'),
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const RegisterOnBehalfScreen())),
        ),
      ],
      const SizedBox(height: 10),
      OutlinedButton.icon(
        icon: const Icon(Icons.logout),
        label: const Text('تسجيل الخروج'),
        onPressed: () => db.auth.signOut(),
      ),
    ]);
  }
}

class ApplyTeacherScreen extends StatefulWidget {
  const ApplyTeacherScreen({super.key});
  @override
  State<ApplyTeacherScreen> createState() => _ApplyTeacherScreenState();
}

class _ApplyTeacherScreenState extends State<ApplyTeacherScreen> {
  String gender = asStr(AppSession.instance.profile?['gender']).isEmpty ? 'm' : asStr(AppSession.instance.profile?['gender']);
  List<AyahRange> claimed = [];

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('طلب الانضمام كمحفّظ')),
        body: Loader<List<Rec>>(
          load: () => db.from('teacher_applications').select().order('created_at', ascending: false),
          builder: (context, apps, reload) {
            final open = apps.where((a) => ['pending', 'scheduled', 'retest'].contains(a['status'])).toList();
            if (open.isNotEmpty) {
              final a = open.first;
              return Body([
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('طلبك قيد المراجعة', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 8),
                      Text(a['status'] == 'scheduled'
                          ? 'تم تحديد موعد اختبارك، وستجد التفاصيل في الإشعارات. الاختبار مكالمة واتساب مع المشرف.'
                          : 'سيحدد المشرف موعد الاختبار ويصلك إشعار.'),
                    ]),
                  ),
                ),
              ]);
            }
            return Body([
              const Note('الاختبار مكالمة واتساب مع المشرف. بعد الاعتماد تُنشأ لك حلقة حتى 10 طلاب.'),
              const Section('أنا'),
              const SizedBox(height: 8),
              SegmentedButton<String>(
                segments: const [ButtonSegment(value: 'm', label: Text('محفّظ')), ButtonSegment(value: 'f', label: Text('محفّظة'))],
                selected: {gender},
                onSelectionChanged: (x) => setState(() => gender = x.first),
              ),
              const Section('مقدار الحفظ الذي أعلنه'),
              RangeEditor(ranges: claimed, onChanged: (r) => setState(() => claimed = r)),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: () async {
                  if (claimed.isEmpty) return showMsg(context, 'أضف مقدار حفظك', error: true);
                  final ok = await attempt(
                    context,
                    () => db.rpc('apply_as_teacher', params: {'p_gender': gender, 'p_claimed': rangesJson(claimed)}),
                    success: 'تم إرسال طلبك للمشرف',
                  );
                  if (ok) reload();
                },
                child: const Text('إرسال الطلب'),
              ),
            ]);
          },
        ),
      );
}

class RegisterOnBehalfScreen extends StatefulWidget {
  const RegisterOnBehalfScreen({super.key});
  @override
  State<RegisterOnBehalfScreen> createState() => _RegisterOnBehalfScreenState();
}

class _RegisterOnBehalfScreenState extends State<RegisterOnBehalfScreen> {
  final name = TextEditingController(), phone = TextEditingController(), email = TextEditingController();
  final childName = TextEditingController(), childYear = TextEditingController();
  String gender = 'm', childGender = 'm';
  int? area;
  List<Rec> areas = [];
  final s = AppSession.instance;
  late final int? village = s.activeRole == 'supervisor' ? s.currentVillage : s.villageId;

  @override
  void initState() {
    super.initState();
    if (village != null) villageAreas(village!).then((r) => mounted ? setState(() => areas = r) : null);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('تسجيل ولي أمر بالنيابة')),
      body: Body([
        const Note('لولي أمر بدون موبايل ذكي. أنت تتابع أبناءه، ولو كتبت إيميله يقدر يدخل بيه بعدين ويستلم الحساب.'),
        const SizedBox(height: 12),
        TextField(controller: name, decoration: const InputDecoration(labelText: 'اسم ولي الأمر')),
        const SizedBox(height: 10),
        TextField(
            controller: phone,
            keyboardType: TextInputType.phone,
            inputFormatters: const [LatinDigits()],
            textDirection: TextDirection.ltr,
            decoration: const InputDecoration(labelText: 'رقم موبايله', hintText: '010xxxxxxxx')),
        const SizedBox(height: 10),
        TextField(
            controller: email,
            keyboardType: TextInputType.emailAddress,
            textDirection: TextDirection.ltr,
            decoration: const InputDecoration(labelText: 'إيميله (اختياري)', hintText: 'name@gmail.com')),
        const Text('لو له إيميل، يقدر يدخل بيه بعدين ويستلم حسابه وأبناءه.', style: TextStyle(color: Colors.black54, fontSize: 13)),
        const SizedBox(height: 10),
        SegmentedButton<String>(
          segments: const [ButtonSegment(value: 'm', label: Text('ذكر')), ButtonSegment(value: 'f', label: Text('أنثى'))],
          selected: {gender},
          onSelectionChanged: (x) => setState(() => gender = x.first),
        ),
        const SizedBox(height: 10),
        KV('القرية', s.activeRole == 'supervisor' ? s.villageName : asStr(s.place?['name'])),
        if (areas.isNotEmpty)
        DropdownButtonFormField<int>(
          initialValue: area,
          decoration: const InputDecoration(labelText: 'المنطقة (اختياري)'),
          items: [for (final a in areas) DropdownMenuItem(value: asInt(a['id']), child: Text(asStr(a['name'])))],
          onChanged: (v) => setState(() => area = v),
        ),
        const Section('الطفل'),
        const SizedBox(height: 8),
        TextField(controller: childName, decoration: const InputDecoration(labelText: 'اسم الطفل')),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            child: SegmentedButton<String>(
              segments: const [ButtonSegment(value: 'm', label: Text('ولد')), ButtonSegment(value: 'f', label: Text('بنت'))],
              selected: {childGender},
              onSelectionChanged: (x) => setState(() => childGender = x.first),
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 130,
            child: TextField(
                controller: childYear,
                keyboardType: TextInputType.number,
                inputFormatters: const [LatinDigits()],
                decoration: const InputDecoration(labelText: 'سنة الميلاد')),
          ),
        ]),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: () async {
            if (village == null || name.text.trim().length < 2 || childName.text.trim().length < 2 || int.tryParse(childYear.text) == null) {
              return showMsg(context, 'أكمل كل البيانات', error: true);
            }
            final ok = await attempt(
              context,
              () => db.rpc('register_on_behalf', params: {
                'p_full_name': name.text.trim(),
                'p_phone': phone.text.trim(),
                'p_gender': gender,
                'p_village': village,
                'p_area': area,
                'p_email': email.text.trim().isEmpty ? null : email.text.trim(),
                'p_children': [
                  {'name': childName.text.trim(), 'gender': childGender, 'birth_year': int.parse(childYear.text)},
                ],
              }),
              success: 'تم إنشاء الحساب',
            );
            if (ok && context.mounted) Navigator.pop(context);
          },
          child: const Text('إنشاء الحساب'),
        ),
      ]),
    );
  }
}
