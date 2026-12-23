import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'quran.dart';

SupabaseClient get db => Supabase.instance.client;

typedef Rec = Map<String, dynamic>;

int asInt(dynamic v, [int fallback = 0]) =>
    v is int ? v : v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? fallback;
double asDouble(dynamic v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;
String asStr(dynamic v) => v == null ? '' : '$v';

/// Turn any error into a short Arabic sentence for the user.
/// The database already raises its rule violations in Arabic.
String errorText(Object e) {
  if (e is PostgrestException) return e.message;
  if (e is AuthException) {
    final m = e.message.toLowerCase();
    if (m.contains('expired') || m.contains('invalid')) return 'الكود غير صحيح أو انتهت صلاحيته';
    if (m.contains('rate')) return 'محاولات كثيرة، انتظر دقيقة وحاول مرة أخرى';
    return e.message;
  }
  final s = e.toString();
  if (s.contains('SocketException') || s.contains('Failed host lookup')) return 'لا يوجد اتصال بالإنترنت';
  return s;
}

const roleLabels = {
  'guardian': 'ولي أمر',
  'teacher': 'محفّظ',
  'admin': 'المدير العام',
  'main': 'مشرف رئيسي',
  'assistant': 'مشرف مساعد',
};

/// What an assistant supervisor may be allowed to do in his village.
const permissionLabels = {
  'decide_requests': 'الموافقة على طلبات الانضمام',
  'assess_teachers': 'اختبار المحفّظين واعتمادهم',
  'manage_halaqas': 'إنشاء الحلقات',
  'transfer_students': 'نقل الطلاب',
  'register_on_behalf': 'التسجيل بالنيابة',
};

const groupLabels = {'kids': 'أطفال (بنين وبنات)', 'boys': 'بنين', 'girls': 'بنات', 'men': 'رجال', 'women': 'سيدات'};

const statusLabels = {
  'awaiting_assessment': 'انتظار تقييم',
  'assessed': 'انتظار حلقة',
  'requested': 'طلب حلقة قيد المراجعة',
  'active': 'نشط',
  'stopped': 'متوقف',
};

const dayNames = ['السبت', 'الأحد', 'الإثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة'];

/// Saturday of the week that contains [d] (weeks start on Saturday).
DateTime weekStart([DateTime? d]) {
  final x = d ?? DateTime.now();
  final day = DateTime(x.year, x.month, x.day);
  return day.subtract(Duration(days: (day.weekday + 1) % 7));
}

String ymd(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

const _months = ['يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو', 'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'];
String dayMonth(DateTime d) => '${d.day} ${_months[d.month - 1]}';
String weekLabel(DateTime start) => '${dayMonth(start)} – ${dayMonth(start.add(const Duration(days: 6)))}';

/// Signed-in user's state: profile, roles, villages he supervises, the role being used, and lookup lists.
class AppSession extends ChangeNotifier {
  AppSession._();
  static final instance = AppSession._();

  Rec? profile;
  Rec? place; // village_directory row of the user's own village
  List<String> roles = [];
  List<Rec> myVillages = []; // my_villages(): villages he supervises (all of them for the admin)
  int? currentVillage; // village shown in the supervisor screens
  String? activeRole; // guardian / teacher / supervisor / admin
  List<Rec> ageBands = [], levels = [], mastery = [];
  Rec settings = {};

  String get profileId => asStr(profile?['id']);
  int? get villageId => profile?['village_id'] == null ? null : asInt(profile!['village_id']);
  bool get isAdmin => roles.contains('admin');
  bool get isSupervisor => myVillages.isNotEmpty;
  bool get isTeacher => roles.contains('teacher');

  Rec? get village => myVillages.where((v) => asInt(v['village_id']) == currentVillage).firstOrNull;
  String get villageName => asStr(village?['village']);
  bool get isMainHere => isAdmin || asStr(village?['role']) == 'main';

  String get placeText =>
      place == null ? 'لم تُحدد بعد' : '${place!['name']} • ${place!['markaz_name']} • ${place!['governorate_name']}';

  List<String> get usableRoles => [
        if (isAdmin) 'admin',
        if (isSupervisor) 'supervisor',
        if (isTeacher) 'teacher',
        'guardian',
      ];

  Future<void> load() async {
    final linked = await db.rpc('link_my_profile');
    if (linked == null) {
      profile = null;
      roles = [];
      notifyListeners();
      return;
    }
    profile = await db.from('profiles').select().eq('id', linked).single();
    final r = await db.from('user_roles').select('role').eq('profile_id', linked);
    roles = [for (final x in r) asStr(x['role'])];
    final res = await Future.wait<List<Map<String, dynamic>>>([
      db.from('age_bands').select().order('min_age'),
      db.from('levels').select().order('min_juz'),
      db.from('mastery_levels').select().order('rank'),
      db.from('settings').select().limit(1),
      villageId == null
          ? Future.value(<Map<String, dynamic>>[])
          : db.from('village_directory').select().eq('id', villageId!),
    ]);
    ageBands = res[0];
    levels = res[1];
    mastery = res[2];
    settings = res[3].isNotEmpty ? res[3].first : {};
    place = res[4].isNotEmpty ? res[4].first : null;
    myVillages = [for (final v in (await db.rpc('my_villages') as List? ?? [])) Map<String, dynamic>.from(v as Map)];
    final ids = myVillages.map((v) => asInt(v['village_id'])).toList();
    if (!ids.contains(currentVillage)) {
      currentVillage = ids.contains(villageId) ? villageId : ids.firstOrNull;
    }
    activeRole = usableRoles.contains(activeRole) ? activeRole : usableRoles.first;
    notifyListeners();
  }

  void useRole(String role) {
    activeRole = role;
    notifyListeners();
  }

  void useVillage(int id) {
    currentVillage = id;
    notifyListeners();
  }

  void clear() {
    profile = null;
    place = null;
    roles = [];
    myVillages = [];
    currentVillage = null;
    activeRole = null;
    notifyListeners();
  }
}

Future<List<Rec>> villageAreas(int village) => db.from('areas').select().eq('village_id', village).order('sort_order');

/// Current (non-superseded) ranges of a student, of the given kind.
Future<List<AyahRange>> studentRanges(String studentId, String kind) async {
  final rows = await db
      .from('memorization_ranges')
      .select('from_index, to_index')
      .eq('student_id', studentId)
      .eq('kind', kind)
      .isFilter('superseded_at', null)
      .order('from_index');
  return mergeRanges(rows.map(AyahRange.fromJson));
}

Future<List<AyahRange>> teacherScope(String teacherId) async {
  final rows = await db
      .from('memorization_ranges')
      .select('from_index, to_index')
      .eq('teacher_id', teacherId)
      .eq('kind', 'approved')
      .isFilter('superseded_at', null);
  return mergeRanges(rows.map(AyahRange.fromJson));
}

List<Map<String, int>> rangesJson(List<AyahRange> rs) => [for (final r in mergeRanges(rs)) r.toJson()];
