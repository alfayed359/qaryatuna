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
  'supervisor_main': 'مشرف رئيسي',
  'supervisor_assistant': 'مشرف مساعد',
};

const groupLabels = {'boys': 'بنين', 'girls': 'بنات', 'men': 'رجال', 'women': 'سيدات'};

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

/// Signed-in user's state: profile, roles, the role being used, and lookup lists.
class AppSession extends ChangeNotifier {
  AppSession._();
  static final instance = AppSession._();

  Rec? profile;
  List<String> roles = [];
  String? activeRole; // guardian / teacher / supervisor
  List<Rec> areas = [], ageBands = [], levels = [], mastery = [];
  Rec settings = {};

  String get profileId => asStr(profile?['id']);
  bool get isMainSupervisor => roles.contains('supervisor_main');
  bool get isSupervisor => isMainSupervisor || roles.contains('supervisor_assistant');
  bool get isTeacher => roles.contains('teacher');

  List<String> get usableRoles => [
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
    activeRole = usableRoles.contains(activeRole) ? activeRole : usableRoles.first;
    final res = await Future.wait<List<Map<String, dynamic>>>([
      db.from('areas').select().order('sort_order'),
      db.from('age_bands').select().order('min_age'),
      db.from('levels').select().order('min_juz'),
      db.from('mastery_levels').select().order('rank'),
      db.from('settings').select().limit(1),
    ]);
    areas = res[0];
    ageBands = res[1];
    levels = res[2];
    mastery = res[3];
    settings = res[4].isNotEmpty ? res[4].first : {};
    notifyListeners();
  }

  void useRole(String role) {
    activeRole = role;
    notifyListeners();
  }

  void clear() {
    profile = null;
    roles = [];
    activeRole = null;
    notifyListeners();
  }

  String areaName(dynamic id) =>
      asStr(areas.firstWhere((a) => a['id'] == id, orElse: () => {'name': ''})['name']);
}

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
