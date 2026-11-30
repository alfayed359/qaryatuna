import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config.dart';
import '../data/api.dart';
import '../ui/widgets.dart';

class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
                begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFFF6EFDC), Color(0xFFEFE3C4)]),
          ),
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Spacer(),
                const Icon(Icons.menu_book_rounded, size: 96, color: green),
                const SizedBox(height: 16),
                const Text(AppConfig.appName,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 36, fontWeight: FontWeight.w800, color: green, height: 1.15)),
                const SizedBox(height: 8),
                const Text('حفظ • متابعة • تقارير • ارتقاء',
                    textAlign: TextAlign.center, style: TextStyle(fontSize: 16, color: Color(0xFF3D5A45))),
                const Spacer(flex: 2),
                FilledButton(
                  onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PhoneScreen())),
                  child: const Text('تسجيل الدخول أو حساب جديد'),
                ),
                const SizedBox(height: 8),
                const Text('الدخول برقم الموبايل فقط، بدون كلمة سر',
                    textAlign: TextAlign.center, style: TextStyle(color: Colors.black54)),
              ]),
            ),
          ),
        ),
      );
}

/// Phone number → OTP (WhatsApp first, SMS as fallback) → signed in.
class PhoneScreen extends StatefulWidget {
  const PhoneScreen({super.key});
  @override
  State<PhoneScreen> createState() => _PhoneScreenState();
}

class _PhoneScreenState extends State<PhoneScreen> {
  final phone = TextEditingController(), code = TextEditingController();
  bool sent = false, busy = false;
  String? err;
  String e164 = '';

  String? normalise(String input) {
    var d = input.replaceAll(RegExp(r'\D'), '');
    if (d.startsWith('0020')) d = d.substring(4);
    if (d.startsWith('20') && d.length == 12) d = d.substring(2);
    if (d.startsWith('1') && d.length == 10) d = '0$d';
    if (!RegExp(r'^01[0125]\d{8}$').hasMatch(d)) return null;
    return '+2$d';
  }

  Future<void> send({bool sms = false}) async {
    final n = normalise(phone.text);
    if (n == null) {
      setState(() => err = 'اكتب رقم موبايل مصري صحيح من 11 رقم يبدأ بـ 010 أو 011 أو 012 أو 015');
      return;
    }
    setState(() {
      busy = true;
      err = null;
    });
    try {
      await db.auth.signInWithOtp(phone: n, channel: sms ? OtpChannel.sms : OtpChannel.whatsapp);
      setState(() {
        e164 = n;
        sent = true;
      });
    } catch (e) {
      if (!sms) {
        // WhatsApp not available for this number/provider: fall back to SMS once.
        try {
          await db.auth.signInWithOtp(phone: n, channel: OtpChannel.sms);
          setState(() {
            e164 = n;
            sent = true;
          });
        } catch (e2) {
          setState(() => err = errorText(e2));
        }
      } else {
        setState(() => err = errorText(e));
      }
    }
    setState(() => busy = false);
  }

  Future<void> verify() async {
    setState(() {
      busy = true;
      err = null;
    });
    try {
      await db.auth.verifyOTP(phone: e164, token: code.text.trim(), type: OtpType.sms);
      if (mounted) Navigator.popUntil(context, (r) => r.isFirst);
    } catch (e) {
      setState(() => err = errorText(e));
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(sent ? 'كود التحقق' : 'تسجيل الدخول')),
        body: Body([
          const SizedBox(height: 16),
          if (!sent) ...[
            const Text('رقم الموبايل', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            TextField(
              controller: phone,
              autofocus: true,
              keyboardType: TextInputType.phone,
              textDirection: TextDirection.ltr,
              decoration: const InputDecoration(hintText: '01012345678', prefixText: '+20  '),
              onSubmitted: (_) => send(),
            ),
            const SizedBox(height: 8),
            const Text('سيصلك كود على واتساب، وإن لم يصل يُرسل برسالة SMS.', style: TextStyle(color: Colors.black54)),
          ] else ...[
            Text('أرسلنا الكود إلى $e164', textDirection: TextDirection.rtl),
            const SizedBox(height: 10),
            TextField(
              controller: code,
              autofocus: true,
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 24, letterSpacing: 8),
              decoration: const InputDecoration(hintText: '••••••'),
              onSubmitted: (_) => verify(),
            ),
            TextButton(onPressed: busy ? null : () => send(sms: true), child: const Text('لم يصل؟ أرسل برسالة SMS')),
            TextButton(onPressed: () => setState(() => sent = false), child: const Text('تغيير الرقم')),
          ],
          if (err != null) Note(err!, error: true),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: busy ? null : (sent ? verify : send),
            child: busy
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                : Text(sent ? 'تحقق' : 'إرسال الكود'),
          ),
        ]),
      );
}

/// First sign-in of a new phone number: create the guardian profile.
class CreateProfileScreen extends StatefulWidget {
  final VoidCallback onDone;
  const CreateProfileScreen({super.key, required this.onDone});
  @override
  State<CreateProfileScreen> createState() => _CreateProfileScreenState();
}

class _CreateProfileScreenState extends State<CreateProfileScreen> {
  final name = TextEditingController(), year = TextEditingController();
  String gender = 'm';
  int? area;
  List<Rec> areas = [];
  bool busy = false;

  @override
  void initState() {
    super.initState();
    db.from('areas').select().order('sort_order').then((r) => setState(() => areas = r));
  }

  Future<void> save() async {
    if (name.text.trim().length < 2 || area == null) {
      showMsg(context, 'اكتب الاسم واختر المنطقة', error: true);
      return;
    }
    setState(() => busy = true);
    final ok = await attempt(context, () async {
      await db.rpc('create_my_profile', params: {
        'p_full_name': name.text.trim(),
        'p_gender': gender,
        'p_area_id': area,
        'p_birth_year': int.tryParse(year.text),
      });
    });
    if (mounted) setState(() => busy = false);
    if (ok) widget.onDone();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('إنشاء حسابك'),
          actions: [TextButton(onPressed: () => db.auth.signOut(), child: const Text('خروج', style: TextStyle(color: Colors.white)))],
        ),
        body: Body([
          const SizedBox(height: 8),
          TextField(controller: name, decoration: const InputDecoration(labelText: 'الاسم الكامل')),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: const [ButtonSegment(value: 'm', label: Text('ذكر')), ButtonSegment(value: 'f', label: Text('أنثى'))],
            selected: {gender},
            onSelectionChanged: (s) => setState(() => gender = s.first),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            initialValue: area,
            decoration: const InputDecoration(labelText: 'المنطقة في القرية'),
            items: [for (final a in areas) DropdownMenuItem(value: asInt(a['id']), child: Text(asStr(a['name'])))],
            onChanged: (v) => setState(() => area = v),
          ),
          const SizedBox(height: 12),
          TextField(
              controller: year,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'سنة الميلاد (اختياري، مطلوبة لو هتدرس بنفسك)')),
          const SizedBox(height: 20),
          FilledButton(onPressed: busy ? null : save, child: const Text('إنشاء الحساب')),
        ]),
      );
}
