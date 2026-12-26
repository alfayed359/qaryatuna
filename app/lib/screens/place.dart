import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/api.dart';
import '../ui/widgets.dart';

/// What the user picked: an existing village (and maybe an area), or a request for a new one.
class PlaceChoice {
  int? governorate, markaz, village, area;
  bool missing = false; // "قريتي مش موجودة"
  final markazText = TextEditingController(), villageText = TextEditingController();

  bool get ready => missing
      ? governorate != null && markazText.text.trim().length >= 2 && villageText.text.trim().length >= 2
      : village != null;

  Future<void> sendRequest() => db.rpc('request_village', params: {
        'p_governorate': governorate,
        'p_markaz': markazText.text.trim(),
        'p_village': villageText.text.trim(),
      });
}

/// Governorate › markaz/city › village › area, with a way to ask for a village that is not listed yet.
class PlacePicker extends StatefulWidget {
  final PlaceChoice choice;
  final bool allowMissing;
  const PlacePicker({super.key, required this.choice, this.allowMissing = true});
  @override
  State<PlacePicker> createState() => _PlacePickerState();
}

class _PlacePickerState extends State<PlacePicker> {
  List<Rec> govs = [], markazes = [], villages = [], areas = [];
  PlaceChoice get c => widget.choice;

  @override
  void initState() {
    super.initState();
    db.from('governorates').select().order('id').then((r) => mounted ? setState(() => govs = r) : null);
  }

  Future<void> pickGov(int? id) async {
    setState(() {
      c.governorate = id;
      c.markaz = c.village = c.area = null;
      markazes = villages = areas = [];
    });
    if (id == null) return;
    final r = await db.from('markazes').select().eq('governorate_id', id).order('name');
    if (mounted) setState(() => markazes = r);
  }

  Future<void> pickMarkaz(int? id) async {
    setState(() {
      c.markaz = id;
      c.village = c.area = null;
      villages = areas = [];
      c.markazText.text = asStr(markazes.where((m) => m['id'] == id).firstOrNull?['name']);
    });
    if (id == null) return;
    final r = await db.from('villages').select().eq('markaz_id', id).eq('status', 'active').order('name');
    if (mounted) setState(() => villages = r);
  }

  Future<void> pickVillage(int? id) async {
    setState(() {
      c.village = id;
      c.area = null;
      areas = [];
    });
    if (id == null) return;
    final r = await villageAreas(id);
    if (mounted) setState(() => areas = r);
  }

  Widget drop(String label, List<Rec> items, int? value, ValueChanged<int?> on) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: DropdownButtonFormField<int>(
          key: ValueKey('$label${items.length}'),
          initialValue: value,
          isExpanded: true,
          decoration: InputDecoration(labelText: label),
          items: [for (final x in items) DropdownMenuItem(value: asInt(x['id']), child: Text(asStr(x['name'])))],
          onChanged: on,
        ),
      );

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        drop('المحافظة', govs, c.governorate, pickGov),
        if (!c.missing) ...[
          if (c.governorate != null && markazes.isEmpty)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: Note('لا توجد قرى مسجلة في هذه المحافظة بعد.'),
            ),
          if (markazes.isNotEmpty) drop('المركز أو المدينة', markazes, c.markaz, pickMarkaz),
          if (villages.isNotEmpty) drop('القرية', villages, c.village, pickVillage),
          if (areas.isNotEmpty) drop('المنطقة في القرية (اختياري)', areas, c.area, (v) => setState(() => c.area = v)),
        ],
        if (widget.allowMissing && c.governorate != null)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: c.missing,
            title: const Text('قريتي مش موجودة في القائمة'),
            onChanged: (v) => setState(() => c.missing = v ?? false),
          ),
        if (c.missing) ...[
          TextField(controller: c.markazText, decoration: const InputDecoration(labelText: 'المركز أو المدينة')),
          const SizedBox(height: 10),
          TextField(controller: c.villageText, decoration: const InputDecoration(labelText: 'اسم القرية')),
          if (widget.allowMissing) ...[
            const SizedBox(height: 8),
            const Note('سيُرسل طلب إضافة القرية للمدير العام. بعد الموافقة تصبح المشرف الرئيسي لقريتك.'),
          ],
        ],
      ]);
}

/// Shown while the user has no village yet (his request is waiting, or was refused).
class PendingVillageScreen extends StatelessWidget {
  final VoidCallback onRefresh;
  const PendingVillageScreen({super.key, required this.onRefresh});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('القرآن يحفظ قريتنا'),
          actions: [TextButton(onPressed: () => db.auth.signOut(), child: const Text('خروج', style: TextStyle(color: Colors.white)))],
        ),
        body: Loader<List<Rec>>(
          load: () => db.from('village_requests').select().order('created_at', ascending: false).limit(1),
          builder: (context, reqs, reload) {
            final r = reqs.firstOrNull;
            return Body([
              const SizedBox(height: 12),
              if (r != null && r['status'] == 'pending')
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('طلب إضافة قريتك قيد المراجعة', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 8),
                      KV('القرية', asStr(r['village_name'])),
                      KV('المركز', asStr(r['markaz_name'])),
                      const SizedBox(height: 6),
                      const Text('سيصلك إشعار عند الموافقة، وتصبح المشرف الرئيسي للقرية.'),
                    ]),
                  ),
                ),
              if (r != null && r['status'] == 'rejected')
                Note('لم تتم الموافقة على إضافة ${r['village_name']}. ${asStr(r['decision_reason'])}', error: true),
              const SizedBox(height: 12),
              FilledButton.icon(
                icon: const Icon(Icons.refresh),
                label: const Text('تحديث'),
                onPressed: onRefresh,
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                icon: const Icon(Icons.place_outlined),
                label: const Text('اختيار قرية موجودة أو طلب جديد'),
                onPressed: () async {
                  await Navigator.push(context, MaterialPageRoute(builder: (_) => const ChangePlaceScreen()));
                  onRefresh();
                },
              ),
            ]);
          },
        ),
      );
}

class ChangePlaceScreen extends StatefulWidget {
  const ChangePlaceScreen({super.key});
  @override
  State<ChangePlaceScreen> createState() => _ChangePlaceScreenState();
}

class _ChangePlaceScreenState extends State<ChangePlaceScreen> {
  final choice = PlaceChoice();

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('قريتي')),
        body: Body([
          const SizedBox(height: 8),
          PlacePicker(choice: choice),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () async {
              if (!choice.ready) return showMsg(context, 'أكمل اختيار القرية', error: true);
              final ok = await attempt(
                context,
                () => choice.missing
                    ? choice.sendRequest()
                    : db.rpc('set_my_place', params: {'p_village': choice.village, 'p_area': choice.area}),
                success: choice.missing ? 'تم إرسال طلب إضافة القرية' : 'تم الحفظ',
              );
              if (ok) {
                await AppSession.instance.load();
                if (context.mounted) Navigator.pop(context);
              }
            },
            child: const Text('حفظ'),
          ),
        ]),
      );
}

/// Shown at the top of supervisor screens when he supervises more than one village.
class VillageSwitcher extends StatelessWidget {
  const VillageSwitcher({super.key});
  @override
  Widget build(BuildContext context) {
    final s = AppSession.instance;
    if (s.myVillages.length < 2) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text('قرية ${s.villageName}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: DropdownButtonFormField<int>(
        initialValue: s.currentVillage,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'القرية'),
        items: [
          for (final v in s.myVillages)
            DropdownMenuItem(value: asInt(v['village_id']), child: Text('${v['village']} • ${v['markaz']}')),
        ],
        onChanged: (v) => v == null ? null : s.useVillage(v),
      ),
    );
  }
}

/// Main supervisor: the village's areas and its supervisors.
class VillageManageScreen extends StatelessWidget {
  const VillageManageScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppSession.instance;
    final v = s.currentVillage!;
    return Scaffold(
      appBar: AppBar(title: Text('إدارة ${s.villageName}')),
      body: Loader<(List<Rec>, List<Rec>)>(
        load: () async => (
          await villageAreas(v),
          await db
              .from('village_supervisors')
              .select('role, profile_id, profile:profiles!village_supervisors_profile_id_fkey(full_name, phone)')
              .eq('village_id', v)
              .order('role'),
        ),
        builder: (context, d, reload) => Body([
          const Section('مناطق القرية'),
          if (d.$1.isEmpty) const Text('لم تُضف مناطق بعد. المناطق اختيارية وتساعد في ترتيب الحلقات الأقرب.'),
          Wrap(spacing: 8, runSpacing: 8, children: [for (final a in d.$1) Chip(label: Text(asStr(a['name'])))]),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            icon: const Icon(Icons.add_location_alt_outlined),
            label: const Text('إضافة منطقة'),
            onPressed: () async {
              final name = await askLine(context, 'اسم المنطقة', 'مثال: الشرقية');
              if (name == null || name.isEmpty || !context.mounted) return;
              if (await attempt(context, () => db.rpc('add_area', params: {'p_village': v, 'p_name': name}), success: 'تمت الإضافة')) {
                reload();
              }
            },
          ),
          if (s.isAdmin) Card(
            child: ListTile(
              leading: const Icon(Icons.contact_phone_outlined),
              title: const Text('أولياء الأمور'),
              subtitle: const Text('أرقام الموبايل مع زرار اتصال وواتساب'),
              trailing: const Icon(Icons.chevron_left),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => GuardiansScreen(village: v))),
            ),
          ),
          const Section('المشرفون'),
          for (final x in d.$2)
            Card(
              child: ListTile(
                title: Text(asStr((x['profile'] as Map?)?['full_name'])),
                subtitle: Text(s.isAdmin ? '${roleLabels[x['role']]} • ${(x['profile'] as Map?)?['phone'] ?? ''}' : '${roleLabels[x['role']]}'),
                trailing: asStr(x['profile_id']) == s.profileId
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.edit_outlined),
                        onPressed: () async {
                          await Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) =>
                                      SupervisorFormScreen(village: v, phone: asStr((x['profile'] as Map?)?['phone']))));
                          reload();
                        },
                      ),
              ),
            ),
          const SizedBox(height: 8),
          FilledButton.icon(
            icon: const Icon(Icons.person_add_alt),
            label: const Text('إضافة مشرف'),
            onPressed: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => SupervisorFormScreen(village: v)));
              reload();
            },
          ),
        ]),
      ),
    );
  }
}

class SupervisorFormScreen extends StatefulWidget {
  final int village;
  final String phone;
  const SupervisorFormScreen({super.key, required this.village, this.phone = ''});
  @override
  State<SupervisorFormScreen> createState() => _SupervisorFormScreenState();
}

class _SupervisorFormScreenState extends State<SupervisorFormScreen> {
  late final phone = TextEditingController(text: widget.phone.replaceFirst('+20', '0'));
  String role = 'assistant';
  final perms = <String>{'decide_requests'};

  Future<void> save(String r) async {
    if (phone.text.trim().length < 10) return showMsg(context, 'اكتب رقم الموبايل', error: true);
    final ok = await attempt(
      context,
      () => db.rpc('set_village_supervisor', params: {
        'p_village': widget.village,
        'p_phone': phone.text.trim(),
        'p_role': r,
        'p_permissions': perms.toList(),
      }),
      success: r == 'none' ? 'تم إلغاء الإشراف' : 'تم الحفظ وإبلاغه',
    );
    if (ok && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('مشرف للقرية')),
        body: Body([
          const Note('يجب أن يكون صاحب الرقم قد سجّل في التطبيق أولاً.'),
          const SizedBox(height: 12),
          TextField(
            controller: phone,
            keyboardType: TextInputType.phone,
            inputFormatters: const [LatinDigits()],
            textDirection: TextDirection.ltr,
            decoration: const InputDecoration(labelText: 'رقم موبايله', hintText: '010xxxxxxxx'),
          ),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'assistant', label: Text('مشرف مساعد')),
              ButtonSegment(value: 'main', label: Text('مشرف رئيسي')),
            ],
            selected: {role},
            onSelectionChanged: (x) => setState(() => role = x.first),
          ),
          if (role == 'assistant') ...[
            const Section('صلاحياته'),
            for (final e in permissionLabels.entries)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: perms.contains(e.key),
                title: Text(e.value),
                onChanged: (v) => setState(() => v == true ? perms.add(e.key) : perms.remove(e.key)),
              ),
          ],
          const SizedBox(height: 16),
          FilledButton(onPressed: () => save(role), child: const Text('حفظ')),
          if (widget.phone.isNotEmpty) ...[
            const SizedBox(height: 10),
            OutlinedButton(onPressed: () => save('none'), child: const Text('إلغاء إشرافه على القرية')),
          ],
        ]),
      );
}

/// General manager: village requests and the list of villages.
class AdminHome extends StatelessWidget {
  const AdminHome({super.key});

  @override
  Widget build(BuildContext context) => Loader<(List<Rec>, List<Rec>)>(
        load: () async => (
          await db
              .from('village_requests')
              .select('*, requester:profiles!village_requests_requested_by_fkey(full_name, phone), gov:governorates(name)')
              .eq('status', 'pending')
              .order('created_at'),
          await db.from('village_directory').select().order('governorate_id').order('markaz_name').order('name'),
        ),
        builder: (context, d, reload) => Body([
          Section('طلبات إضافة القرى (${d.$1.length})'),
          if (d.$1.isEmpty) const Text('لا توجد طلبات جديدة', style: TextStyle(color: Colors.black54)),
          for (final r in d.$1)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(asStr(r['village_name']), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                  KV('المركز', asStr(r['markaz_name'])),
                  KV('المحافظة', asStr((r['gov'] as Map?)?['name'])),
                  KV('الطالب', '${(r['requester'] as Map?)?['full_name'] ?? ''} • ${(r['requester'] as Map?)?['phone'] ?? ''}'),
                  const Text('عند الموافقة يصبح صاحب الطلب المشرف الرئيسي للقرية.', style: TextStyle(color: Colors.black54)),
                  const SizedBox(height: 8),
                  Row(children: [
                    Expanded(
                      child: FilledButton(
                        onPressed: () async {
                          if (await attempt(context, () => db.rpc('decide_village_request', params: {'p_request': r['id'], 'p_approve': true}),
                              success: 'تمت إضافة القرية')) {
                            await AppSession.instance.load();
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
                          final reason = await askLine(context, 'سبب الرفض', 'مثال: القرية مسجلة باسم آخر');
                          if (reason == null || !context.mounted) return;
                          if (await attempt(
                              context,
                              () => db.rpc('decide_village_request',
                                  params: {'p_request': r['id'], 'p_approve': false, 'p_reason': reason}),
                              success: 'تم الرفض وإبلاغه')) {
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
          Section('القرى (${d.$2.length})'),
          for (final v in d.$2)
            NavTile(asStr(v['name']),
                icon: Icons.location_on_outlined,
                subtitle: '${v['markaz_name']} • ${v['governorate_name']}',
                trailing: Text('${v['halaqas']} حلقة')),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            icon: const Icon(Icons.add),
            label: const Text('إضافة قرية مباشرة'),
            onPressed: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => const AddVillageScreen()));
              await AppSession.instance.load();
              reload();
            },
          ),
        ]),
      );
}

class AddVillageScreen extends StatefulWidget {
  const AddVillageScreen({super.key});
  @override
  State<AddVillageScreen> createState() => _AddVillageScreenState();
}

class _AddVillageScreenState extends State<AddVillageScreen> {
  final choice = PlaceChoice()..missing = true;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('إضافة قرية')),
        body: Body([
          const SizedBox(height: 8),
          PlacePicker(choice: choice, allowMissing: false),
          const SizedBox(height: 8),
          const Note('بعد الإضافة عيّن مشرفها الرئيسي من لوحة المشرف ← إدارة القرية.'),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () async {
              if (!choice.ready) return showMsg(context, 'أكمل البيانات', error: true);
              final ok = await attempt(
                context,
                () => db.rpc('add_village', params: {
                  'p_governorate': choice.governorate,
                  'p_markaz': choice.markazText.text.trim(),
                  'p_village': choice.villageText.text.trim(),
                }),
                success: 'تمت إضافة القرية',
              );
              if (ok && context.mounted) Navigator.pop(context);
            },
            child: const Text('إضافة'),
          ),
        ]),
      );
}

Future<String?> askLine(BuildContext context, String title, [String hint = '']) {
  final c = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (_) => AlertDialog(
      title: Text(title),
      content: TextField(controller: c, autofocus: true, decoration: InputDecoration(hintText: hint)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(context, c.text.trim()), child: const Text('تأكيد')),
      ],
    ),
  );
}


/// Guardians of the village with call / WhatsApp buttons (village supervisors only).
class GuardiansScreen extends StatefulWidget {
  final int village;
  const GuardiansScreen({super.key, required this.village});
  @override
  State<GuardiansScreen> createState() => _GuardiansScreenState();
}

class _GuardiansScreenState extends State<GuardiansScreen> {
  String q = '';

  static String local(String p) => p.startsWith('+20') ? '0${p.substring(3)}' : p;

  Future<void> open(BuildContext context, String url) async {
    final ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تعذّر الفتح على هذا الجهاز')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('أولياء الأمور')),
      body: Loader<List<Rec>>(
        load: () async => List<Rec>.from(await db.rpc('village_guardians', params: {'p_village': widget.village})),
        builder: (context, all, reload) {
          final list = all
              .where((g) => q.isEmpty || '${g['full_name']} ${g['children']} ${local(asStr(g['phone']))}'.contains(q))
              .toList();
          return Body([
            Text('العدد: ${all.length}'),
            const SizedBox(height: 8),
            TextField(
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'ابحث بالاسم أو اسم الطالب أو الرقم'),
              inputFormatters: [LatinDigits()],
              onChanged: (t) => setState(() => q = t.trim()),
            ),
            const SizedBox(height: 8),
            if (all.isEmpty) const Text('لا يوجد أولياء أمور مسجّلون في القرية بعد.'),
            for (final g in list)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(asStr(g['full_name']), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                    const SizedBox(height: 4),
                    SelectableText(local(asStr(g['phone'])), textDirection: TextDirection.ltr),
                    Text('الأبناء: ${asStr(g['children'])}'),
                    if (asStr(g['halaqas']).isNotEmpty) Text('الحلقة: ${asStr(g['halaqas'])}'),
                    const SizedBox(height: 8),
                    Row(children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.call),
                          label: const Text('اتصال'),
                          onPressed: () => open(context, 'tel:${asStr(g['phone'])}'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.icon(
                          icon: const Icon(Icons.chat),
                          label: const Text('واتساب'),
                          onPressed: () => open(context, 'https://wa.me/${asStr(g['phone']).replaceAll('+', '')}'),
                        ),
                      ),
                    ]),
                  ]),
                ),
              ),
          ]);
        },
      ),
    );
  }
}
