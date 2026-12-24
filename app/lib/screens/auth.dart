import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config.dart';
import '../data/api.dart';
import '../ui/widgets.dart';
import 'place.dart';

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
                  onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const LoginScreen())),
                  child: const Text('تسجيل الدخول أو حساب جديد'),
                ),
                const SizedBox(height: 8),
                const Text('الدخول بالإيميل وكود، بدون كلمة سر',
                    textAlign: TextAlign.center, style: TextStyle(color: Colors.black54)),
              ]),
            ),
          ),
        ),
      );
}

/// E-mail → 6-digit code by e-mail → signed in. No password.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final email = TextEditingController(), code = TextEditingController();
  bool sent = false, busy = false;
  String? err;
  String address = '';

  Future<void> send() async {
    final e = email.text.trim().toLowerCase();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(e)) {
      setState(() => err = 'اكتب إيميل صحيح، مثال: name@gmail.com');
      return;
    }
    setState(() {
      busy = true;
      err = null;
    });
    try {
      await db.auth.signInWithOtp(email: e, shouldCreateUser: true);
      setState(() {
        address = e;
        sent = true;
      });
    } catch (x) {
      setState(() => err = errorText(x));
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> verify() async {
    setState(() {
      busy = true;
      err = null;
    });
    try {
      await db.auth
          .verifyOTP(email: address, token: code.text.trim(), type: OtpType.email)
          .timeout(const Duration(seconds: 25));
      if (mounted) Navigator.popUntil(context, (r) => r.isFirst);
    } on TimeoutException {
      if (db.auth.currentUser != null) {
        if (mounted) Navigator.popUntil(context, (r) => r.isFirst);
      } else if (mounted) {
        setState(() => err = 'النت بطيء أو الصفحة مفتوحة جوه واتساب/فيسبوك. افتح الرابط في Chrome أو Safari وجرّب تاني.');
      }
    } catch (x) {
      if (mounted) setState(() => err = errorText(x));
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(sent ? 'كود التحقق' : 'تسجيل الدخول')),
        body: Body([
          const SizedBox(height: 16),
          if (!sent) ...[
            const Text('الإيميل', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            TextField(
              controller: email,
              autofocus: true,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              textDirection: TextDirection.ltr,
              decoration: const InputDecoration(hintText: 'name@gmail.com'),
              onSubmitted: (_) => send(),
            ),
            const SizedBox(height: 8),
            const Text('هيوصلك كود من 6 أرقام على الإيميل ده. لو موبايلك أندرويد، إيميلك غالباً هو حساب Gmail اللي على الموبايل.',
                style: TextStyle(color: Colors.black54)),
          ] else ...[
            Text('أرسلنا الكود إلى $address', textDirection: TextDirection.rtl),
            const SizedBox(height: 4),
            const Text('افتح تطبيق Gmail. لو مش لاقيه، دوّر في Spam أو الرسائل غير المرغوب فيها.',
                style: TextStyle(color: Colors.black54)),
            const SizedBox(height: 10),
            TextField(
              controller: code,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: const [LatinDigits()],
              textAlign: TextAlign.center,
              maxLength: 8,
              style: const TextStyle(fontSize: 24, letterSpacing: 8),
              decoration: const InputDecoration(hintText: '••••••', counterText: ''),
              onSubmitted: (_) => verify(),
            ),
            TextButton(onPressed: busy ? null : send, child: const Text('لم يصل؟ أعد الإرسال')),
            TextButton(onPressed: () => setState(() => sent = false), child: const Text('تغيير الإيميل')),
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

class CreateProfileScreen extends StatefulWidget {
  final VoidCallback onDone;
  const CreateProfileScreen({super.key, required this.onDone});
  @override
  State<CreateProfileScreen> createState() => _CreateProfileScreenState();
}

class _CreateProfileScreenState extends State<CreateProfileScreen> {
  final name = TextEditingController(), year = TextEditingController(), phone = TextEditingController();
  final place = PlaceChoice();
  String gender = 'm';
  bool busy = false;

  Future<void> save() async {
    final missing = [
      if (name.text.trim().length < 2) 'الاسم',
      if (phone.text.replaceAll(RegExp(r'\D'), '').length < 10) 'رقم الموبايل',
      if (place.governorate == null) 'المحافظة',
      if (place.missing && place.markazText.text.trim().length < 2) 'المركز أو المدينة',
      if (place.missing && place.villageText.text.trim().length < 2) 'اسم القرية',
      if (!place.missing && place.governorate != null && place.village == null) 'القرية',
    ];
    if (missing.isNotEmpty) {
      showMsg(context, 'ناقص: ${missing.join('، ')}', error: true);
      return;
    }
    setState(() => busy = true);
    final ok = await attempt(context, () async {
      await db.rpc('create_my_profile', params: {
        'p_full_name': name.text.trim(),
        'p_phone': phone.text.trim(),
        'p_gender': gender,
        'p_village': place.missing ? null : place.village,
        'p_area': place.missing ? null : place.area,
        'p_birth_year': int.tryParse(RegExp(r'(19|20)\d\d').firstMatch(year.text)?.group(0) ?? ''),
      });
      if (place.missing) await place.sendRequest();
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
          TextField(
            controller: phone,
            keyboardType: TextInputType.phone,
            inputFormatters: const [LatinDigits()],
            textDirection: TextDirection.ltr,
            decoration: const InputDecoration(labelText: 'رقم الموبايل (واتساب)', hintText: '01012345678'),
          ),
          const SizedBox(height: 4),
          const Text('يظهر للمحفّظ والمشرف فقط للتواصل معك.', style: TextStyle(color: Colors.black54, fontSize: 13)),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: const [ButtonSegment(value: 'm', label: Text('ذكر')), ButtonSegment(value: 'f', label: Text('أنثى'))],
            selected: {gender},
            onSelectionChanged: (s) => setState(() => gender = s.first),
          ),
          const Section('مكانك'),
          const SizedBox(height: 8),
          PlacePicker(choice: place),
          TextField(
              controller: year,
              keyboardType: TextInputType.number,
              inputFormatters: const [LatinDigits()],
              decoration: const InputDecoration(labelText: 'سنة الميلاد (اختياري، مطلوبة لو هتدرس بنفسك)')),
          const SizedBox(height: 20),
          FilledButton(onPressed: busy ? null : save, child: const Text('إنشاء الحساب')),
        ]),
      );
}
