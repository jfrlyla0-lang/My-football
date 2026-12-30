import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show ImageFilter;
import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart' as intl;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'market_calibration.dart';

const String apiBase = 'https://' 'football.shamsy1.workers.dev';
const String geminiBase = 'https://' 'football.shamsy1.workers.dev/ai';

DateTime toSyriaTime(String dateStr) {
  return DateTime.parse(dateStr).toUtc().add(const Duration(hours: 3));
}

DateTime nowSyria() {
  return DateTime.now().toUtc().add(const Duration(hours: 3));
}

// تحليل وقت المباراة بأمان: وقت تالف يُرجع null بدل رمي استثناء.
DateTime? tryParseSyria(dynamic raw) {
  if (raw is! String || raw.trim().isEmpty) return null;
  try {
    return toSyriaTime(raw.trim());
  } catch (_) {
    return null;
  }
}

// اسم فريق آمن للعرض (يمنع ظهور null أو نص فارغ).
String safeTeamName(dynamic v) =>
    v is String && v.trim().isNotEmpty ? v.trim() : '—';

// ===== عرض الأسماء والتواريخ بالعربية (للعرض فقط) =====
// الأسماء الأصلية تبقى كما هي داخلياً (المعرّفات والتخزين والتعلم).
// إن لم تتوفر ترجمة يُعرض الاسم الأصلي بدل اسم خاطئ أو فارغ.

const String kAppVersion = '1.0.0';
const String kDeveloperName = 'jaafar.l';
const String kCopyrightLine = '© 2026 jaafar.l — جميع الحقوق محفوظة.';

const Map<String, String> kTeamNamesAr = {
  'manchester city': 'مانشستر سيتي',
  'manchester united': 'مانشستر يونايتد',
  'liverpool': 'ليفربول',
  'chelsea': 'تشيلسي',
  'arsenal': 'آرسنال',
  'tottenham hotspur': 'توتنهام هوتسبير',
  'newcastle united': 'نيوكاسل يونايتد',
  'aston villa': 'أستون فيلا',
  'west ham united': 'وست هام يونايتد',
  'brighton & hove albion': 'برايتون',
  'everton': 'إيفرتون',
  'real madrid': 'ريال مدريد',
  'barcelona': 'برشلونة',
  'fc barcelona': 'برشلونة',
  'atletico madrid': 'أتلتيكو مدريد',
  'atlético madrid': 'أتلتيكو مدريد',
  'sevilla': 'إشبيلية',
  'real sociedad': 'ريال سوسيداد',
  'villarreal': 'فياريال',
  'real betis': 'ريال بيتيس',
  'athletic club': 'أتلتيك بلباو',
  'juventus': 'يوفنتوس',
  'inter': 'إنتر ميلان',
  'inter milan': 'إنتر ميلان',
  'internazionale': 'إنتر ميلان',
  'ac milan': 'ميلان',
  'milan': 'ميلان',
  'napoli': 'نابولي',
  'as roma': 'روما',
  'roma': 'روما',
  'lazio': 'لاتسيو',
  'atalanta': 'أتالانتا',
  'bayern munich': 'بايرن ميونخ',
  'bayern münchen': 'بايرن ميونخ',
  'borussia dortmund': 'بوروسيا دورتموند',
  'rb leipzig': 'لايبزيغ',
  'bayer leverkusen': 'باير ليفركوزن',
  'paris saint-germain': 'باريس سان جيرمان',
  'paris saint germain': 'باريس سان جيرمان',
  'marseille': 'مارسيليا',
  'olympique de marseille': 'مارسيليا',
  'lyon': 'ليون',
  'olympique lyonnais': 'ليون',
  'monaco': 'موناكو',
  'as monaco': 'موناكو',
  'benfica': 'بنفيكا',
  'porto': 'بورتو',
  'fc porto': 'بورتو',
  'sporting cp': 'سبورتينغ لشبونة',
  'sporting lisbon': 'سبورتينغ لشبونة',
  'ajax': 'أياكس',
  'psv': 'آيندهوفن',
  'psv eindhoven': 'آيندهوفن',
  'galatasaray': 'غلطة سراي',
  'fenerbahce': 'فنربخشة',
  'fenerbahçe': 'فنربخشة',
  'besiktas': 'بشكتاش',
  'beşiktaş': 'بشكتاش',
  'al hilal': 'الهلال',
  'al-hilal': 'الهلال',
  'al nassr': 'النصر',
  'al-nassr': 'النصر',
  'al ittihad': 'الاتحاد',
  'al-ittihad': 'الاتحاد',
  'al ahli': 'الأهلي',
  'al-ahli': 'الأهلي',
  'celtic': 'سلتيك',
  'rangers': 'رينجرز',
};

const Map<String, String> kLeagueNamesAr = {
  'uefa champions league': 'دوري أبطال أوروبا',
  'uefa europa league': 'الدوري الأوروبي',
  'afc champions league': 'دوري أبطال آسيا',
  'afc champions league elite': 'دوري أبطال آسيا',
  'english premier league': 'الدوري الإنجليزي الممتاز',
  'premier league': 'الدوري الإنجليزي الممتاز',
  'english championship': 'الدرجة الأولى الإنجليزي',
  'spanish laliga': 'الدوري الإسباني',
  'laliga': 'الدوري الإسباني',
  'italian serie a': 'الدوري الإيطالي',
  'german bundesliga': 'الدوري الألماني',
  'bundesliga': 'الدوري الألماني',
  'french ligue 1': 'الدوري الفرنسي',
  'portuguese liga': 'الدوري البرتغالي',
  'portuguese primeira liga': 'الدوري البرتغالي',
  'dutch eredivisie': 'الدوري الهولندي',
  'eredivisie': 'الدوري الهولندي',
  'turkish super lig': 'الدوري التركي',
  'turkish süper lig': 'الدوري التركي',
  'saudi pro league': 'الدوري السعودي للمحترفين',
  'saudi arabian pro league': 'الدوري السعودي للمحترفين',
  'scottish premiership': 'الدوري الاسكتلندي الممتاز',
  'belgian pro league': 'الدوري البلجيكي',
  'africa cup of nations': 'كأس الأمم الأفريقية',
};

String _translatedOr(Map<String, String> table, dynamic raw) {
  if (raw is! String) return '';
  return table[raw.trim().toLowerCase()] ?? '';
}

String displayTeamName(dynamic raw) {
  if (raw is! String || raw.trim().isEmpty) return '—';
  final ar = _translatedOr(kTeamNamesAr, raw);
  return ar.isNotEmpty ? ar : raw.trim();
}

String displayLeagueName(dynamic raw) {
  if (raw is! String || raw.trim().isEmpty) return 'أخرى';
  final ar = _translatedOr(kLeagueNamesAr, raw);
  return ar.isNotEmpty ? ar : raw.trim();
}

// "Home vs Away" المحفوظ في السجل يُعرض بالعربية لكل طرف.
String displayMatchString(String value) {
  final parts = value.split(' vs ');
  if (parts.length != 2) return value;
  return '${displayTeamName(parts[0])} ضد ${displayTeamName(parts[1])}';
}

// وقت 12 ساعة بالعربية: ص للصباح و م للمساء (بدون الحاجة لبيانات locale).
String formatTimeAr(DateTime t) {
  final h12 = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final hh = h12.toString().padLeft(2, '0');
  final mm = t.minute.toString().padLeft(2, '0');
  return '$hh:$mm ${t.hour < 12 ? 'ص' : 'م'}';
}

// قراءة صارمة قبل الكتابة: فارغ => القيمة الافتراضية، صالح => البيانات،
// تالف أو بشكل غير متوقع => null (يعني: لا نكتب فوق التخزين).
Object? readStoredStrict(
  String? raw,
  Object emptyValue,
  bool Function(Object?) isOk,
) {
  if (raw == null || raw.isEmpty) return emptyValue;
  try {
    final v = json.decode(raw);
    return isOk(v) ? v : null;
  } catch (_) {
    return null;
  }
}

// طابور كتابة واحد للتخزين: يمنع تداخل عمليتين تكتبان saved_history أو team_weights_v4.
Future<void> _storeChain = Future<void>.value();

Future<T> withStoreLock<T>(Future<T> Function() action) {
  final run = _storeChain.then((_) => action());
  _storeChain = run.then<void>((_) {}, onError: (_) {});
  return run;
}

// نجاح Gemini الحقيقي: قائمة candidates غير فارغة تحتوي مرشحاً صالحاً،
// أي عنصر Map فيه content.parts قائمة غير فارغة. القائمة الفارغة أو بدونها = فشل.
bool geminiHasCandidates(String body) {
  final d = safeDecode(body, null);
  if (d is! Map) return false;

  final candidates = d['candidates'];
  if (candidates is! List || candidates.isEmpty) return false;

  return candidates.any((c) {
    if (c is! Map) return false;
    final content = c['content'];
    if (content is! Map) return false;
    final parts = content['parts'];
    return parts is List && parts.isNotEmpty;
  });
}

// توزيع بواسون (pmf) من 0 إلى maxK بالتكرار: p(k) = p(k-1) * λ / k.
List<double> poissonPmf(double lambda, int maxK) {
  final out = List<double>.filled(maxK + 1, 0.0);
  if (!lambda.isFinite || lambda < 0) return out;
  double p = exp(-lambda);
  out[0] = p;
  for (int k = 1; k <= maxK; k++) {
    p = p * lambda / k;
    out[k] = p;
  }
  return out;
}

class GridProbs {
  const GridProbs({
    required this.home,
    required this.draw,
    required this.away,
    required this.under15,
    required this.over15,
    required this.under25,
    required this.over25,
    required this.under35,
    required this.over35,
    required this.under45,
    required this.over45,
    required this.doubleChance1X,
    required this.doubleChanceX2,
    required this.doubleChance12,
    required this.btts,
    required this.bestScore,
  });

  // كل النسب المئوية مشتقة من شبكة النتائج نفسها بعد التطبيع.
  final double home;
  final double draw;
  final double away;
  final double under15;
  final double over15;
  final double under25;
  final double over25;
  final double under35;
  final double over35;
  final double under45;
  final double over45;
  final double doubleChance1X;
  final double doubleChanceX2;
  final double doubleChance12;
  final double btts;
  final String bestScore;
}

// الشبكة الموحّدة: كل الاحتمالات (1X2 وOver/Under وBTTS والنتيجة الأكثر احتمالاً)
// تُحسب من الجدول نفسه، وتُطبَّع على مجموع كتلة الشبكة. يُرجع null إن كانت البيانات غير صالحة.
GridProbs? computeGridProbs(
  double lambdaH,
  double lambdaA, {
  int curH = 0,
  int curA = 0,
  int maxK = 12,
}) {
  final pH = poissonPmf(lambdaH, maxK);
  final pA = poissonPmf(lambdaA, maxK);

  double hWin = 0;
  double drw = 0;
  double aWin = 0;
  double under15 = 0;
  double under25 = 0;
  double under35 = 0;
  double under45 = 0;
  double btts = 0;
  double total = 0;
  double maxP = -1;
  int bestH = curH;
  int bestA = curA;

  for (int h = 0; h <= maxK; h++) {
    for (int a = 0; a <= maxK; a++) {
      final p = pH[h] * pA[a];
      total += p;

      final fh = curH + h;
      final fa = curA + a;

      if (fh > fa) {
        hWin += p;
      } else if (fh == fa) {
        drw += p;
      } else {
        aWin += p;
      }

      final totalGoals = fh + fa;
      if (totalGoals <= 1) under15 += p;
      if (totalGoals <= 2) under25 += p;
      if (totalGoals <= 3) under35 += p;
      if (totalGoals <= 4) under45 += p;
      if (fh > 0 && fa > 0) btts += p;

      if (p > maxP) {
        maxP = p;
        bestH = fh;
        bestA = fa;
      }
    }
  }

  if (!total.isFinite || total <= 0) return null;

  return GridProbs(
    home: hWin / total * 100,
    draw: drw / total * 100,
    away: aWin / total * 100,
    under15: under15 / total * 100,
    over15: 100 - (under15 / total * 100),
    under25: under25 / total * 100,
    over25: 100 - (under25 / total * 100),
    under35: under35 / total * 100,
    over35: 100 - (under35 / total * 100),
    under45: under45 / total * 100,
    over45: 100 - (under45 / total * 100),
    doubleChance1X: (hWin + drw) / total * 100,
    doubleChanceX2: (drw + aWin) / total * 100,
    doubleChance12: (hWin + aWin) / total * 100,
    btts: btts / total * 100,
    bestScore: '$bestH - $bestA',
  );
}

// Worker يعتمد على ESPN ولا يحتاج مفتاح API-Football.
const Duration kNetTimeout = Duration(seconds: 25);
const Duration kAiTimeout = Duration(seconds: 60);

// حالات المباراة: منتهية ومباشرة (تشمل الوقت الإضافي وركلات الترجيح).
const Set<String> kFinishedStatuses = {'FT', 'AET', 'PEN'};

// التسوية بالنتيجة الكاملة لا تصلح لمباريات الوقت الإضافي أو الركلات: تُسوَّى FT فقط.
const Set<String> kSettleableStatuses = {'FT'};

// إيقاف مؤقت لكل التسوية (المسار عبر /result والمسار عبر الجلب).
// يبقى false حتى يُنشر تعديل Worker الذي يميّز FT عن AET وPEN ويعتمد نتيجة 90 دقيقة فقط.
const bool kSettlementEnabled = true;

// إصدار المحرك المستخدم في التوقعات الجديدة. التوقعات القديمة تبقى بدون هذا الحقل.
const String kEngineVersion = 'poisson-v2+elo';

// الحد الأدنى الموحّد: 10 مباريات مكتملة على الأقل لكل فريق (قرار المنتج).
// يُستخدم في مسار التحليل العادي وفي الورقة الذهبية معاً.
const int kMinGoalSample = 10;

// التعلم الذاتي للأوزان مغلق: تُسوَّى النتائج وتُحفظ، دون تغيير أي وزن.
final bool kSelfLearningEnabled = false;

// أقصى عدد مباريات محفوظة تُسوَّى في كل فتح للتطبيق.
const int kSettleBatch = 8;
// مؤجلة أو ملغاة أو معلّقة: ليست NS ولا توقع لها.
const Set<String> kPostponedStatuses = {'PST', 'CANC', 'ABD', 'SUSP'};
const Set<String> kLiveStatuses = {
  '1H', '2H', 'HT', 'ET', 'BT', 'P', 'LIVE', 'INT',
};

Future<http.Response> cfGet(String path, String apiKey) async {
  return await http
      .get(Uri.parse('$apiBase$path'))
      .timeout(kNetTimeout);
}

// طلب موحّد لـ Gemini عبر الـ Worker (بدل تكراره في شاشتين).
Future<http.Response> geminiPost(String key, String text) {
  return http
      .post(
        Uri.parse(geminiBase),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({
          'apiKey': key,
          'request': {
            'contents': [
              {
                'role': 'user',
                'parts': [
                  {'text': text}
                ]
              }
            ]
          }
        }),
      )
      .timeout(kAiTimeout);
}

dynamic safeDecode(String? value, dynamic fallback) {
  if (value == null || value.isEmpty) return fallback;
  try {
    return json.decode(value);
  } catch (_) {
    return fallback;
  }
}

// ثوابت التعلم الذاتي.
const double kLearnRate = 0.05;
const double kWeightMin = 0.65;
const double kWeightMax = 1.50;

// يعيد الهدف كعدد صحيح غير سالب، أو null إذا كان مفقوداً أو غير صالح.
int? readGoal(dynamic goals, String side) {
  if (goals is! Map) return null;
  final v = goals[side];
  if (v is! num) return null;
  final d = v.toDouble();
  if (!d.isFinite || d < 0 || d != d.truncateToDouble()) return null;
  return d.toInt();
}

// يعيد قيمة توقع صالحة (رقم حقيقي غير سالب)، أو null.
double? validNonNegative(dynamic v) {
  if (v is! num) return null;
  final d = v.toDouble();
  return d.isFinite && d >= 0 ? d : null;
}

// إدخال الوزن صالح فقط إذا كان فيه att و def رقمين منتهيين.
bool isValidWeightEntry(dynamic e) {
  if (e is! Map) return false;
  final att = e['att'];
  final def = e['def'];
  return att is num && att.isFinite && def is num && def.isFinite;
}

// وزن للعرض والتوقع: الإدخال الغائب أو التالف يعطي 1.0 (محايد) دون تعديل التخزين.
double weightOf(dynamic entry, String key) {
  if (entry is! Map) return 1.0;
  final v = entry[key];
  if (v is! num) return 1.0;
  final d = v.toDouble();
  return d.isFinite ? d : 1.0;
}

// وضع الأوزان: false يعني أن التوقعات الجديدة تستخدم 1.0 (محايد)، والأوزان المخزّنة تبقى كما هي دون حذف أو تصفير.
const bool kUseLearnedWeights = false;

// وزن للتوقعات الجديدة: محايد إن كان وضع الأوزان المخزّنة معطّلاً، وإلا القيمة المخزّنة كما هي.
double effectiveWeight(dynamic entry, String key) =>
    kUseLearnedWeights ? weightOf(entry, key) : 1.0;

class PreMatchLambda {
  const PreMatchLambda(this.home, this.away);
  final double home;
  final double away;
}

// قراءة متوسط من الاستجابة، كما في readAverage الأصلية حرفياً.
double? readAverageFrom(dynamic item, List<String> path) {
  dynamic value = item;
  for (final key in path) {
    if (value is! Map) return null;
    value = value[key];
  }
  final parsed = double.tryParse(value?.toString() ?? '');
  return parsed != null && parsed.isFinite && parsed >= 0 ? parsed : null;
}


class EloAdjustment {
  static const double coefficient = 0.44;
  static const double homeAdvantage = 100.0;

  static List<double>? apply({
    required double homeLambda,
    required double awayLambda,
    required double homeRating,
    required double awayRating,
  }) {
    if (!homeLambda.isFinite ||
        !awayLambda.isFinite ||
        !homeRating.isFinite ||
        !awayRating.isFinite ||
        homeLambda < 0 ||
        awayLambda < 0) {
      return null;
    }

    final difference =
        homeRating + homeAdvantage - awayRating;

    final factor = exp(coefficient * difference / 400.0);

    if (!factor.isFinite || factor <= 0) return null;

    return [
      (homeLambda * factor).clamp(0.0, 6.0).toDouble(),
      (awayLambda / factor).clamp(0.0, 6.0).toDouble(),
    ];
  }
}

// λ قبل المباراة بلا سقف: السطران نفسهما بالترتيب نفسه. السقف (إن وُجد) يُطبَّق عند موقع الاستدعاء.
PreMatchLambda? preMatchLambda({
  required double? hGf,
  required double? hGa,
  required double? aGf,
  required double? aGa,
  required double hAtt,
  required double hDef,
  required double aAtt,
  required double aDef,
}) {
  if (hGf == null || hGa == null || aGf == null || aGa == null) return null;
  final expH = (hGf * hAtt + aGa * aDef) / 2.0;
  final expA = (aGf * aAtt + hGa * hDef) / 2.0;
  return PreMatchLambda(expH, expA);
}

double nudgeWeight(double current, double delta) {
  final next = current + delta * kLearnRate;
  if (!next.isFinite) return current;
  return next.clamp(kWeightMin, kWeightMax).toDouble();
}

int actualOutcome(int h, int a) => h > a ? 1 : (h < a ? -1 : 0);

final RegExp _scoreRe = RegExp(r'^\s*(\d+)\s*-\s*(\d+)\s*$');

// يقرأ "2 - 1" إلى [2, 1]، ويعيد null لأي صيغة أخرى.
List<int>? parseActualScore(dynamic v) {
  if (v is! String) return null;
  final m = _scoreRe.firstMatch(v);
  if (m == null) return null;
  return [int.parse(m.group(1)!), int.parse(m.group(2)!)];
}

// يستخرج رسالة مفهومة من أي شكل خطأ: نص، أو كائن فيه message، أو {error: ...}.
String errorMessageFrom(dynamic body, {required String fallback}) {
  dynamic e = body;
  if (e is Map) e = e['error'] ?? e;
  if (e is String && e.trim().isNotEmpty) return e.trim();
  if (e is Map) {
    final msg = e['message'];
    if (msg is String && msg.trim().isNotEmpty) return msg.trim();
  }
  return fallback;
}

// يحوّل نص النتيجة المحفوظ "2 - 1" إلى الصيغة نفسها، أو null إن كان غائباً أو تالفاً.
String? storedExactScoreText(dynamic v) {
  final s = parseActualScore(v);
  return s == null ? null : '${s[0]} - ${s[1]}';
}

void main() => runApp(const ProFootballApp());

class ProFootballApp extends StatelessWidget {
  const ProFootballApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'jaafar.H.L\$',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF070D19),
        primaryColor: kUiPurple,
        colorScheme: ThemeData.dark().colorScheme.copyWith(
          primary: kUiPurple,
          secondary: kUiPurple,
        ),
        cardColor: const Color(0xFF111A2E),
      ),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child ?? const SizedBox.shrink(),
      ),
      home: const HomeScreen(),
    );
  }
}

// ===== ألوان وعناصر واجهة مشتركة (للعرض فقط، لا علاقة لها بالحساب) =====

const Color kUiBg = Color(0xFF070D19);
const Color kUiCard = Color(0xFF111A2E);
// أخضر = نجاح فقط (صح، تأكيد الحفظ، حالة الاتصال السليمة، الفوز في آخر المباريات).
const Color kUiSuccess = Color(0xFF10B981);
const Color kUiPurpleMid = Color(0xFF7C3AED);
const Color kUiSky = Color(0xFF38BDF8);
const Color kUiRed = Color(0xFFF87171);
const Color kUiMuted = Color(0xFF94A3B8);
const Color kUiPurple = Color(0xFF8B5CF6);
const Color kUiPurpleSoft = Color(0xFFC4B5FD);
const Color kUiPurpleDeep = Color(0xFF2E1065);

// بطاقة زجاجية: خلفية شفافة متدرجة وحدّ خفيف، مع تمويه اختياري للخلفية.
class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.margin = const EdgeInsets.only(bottom: 10),
    this.tint,
    this.borderColor,
    this.blur = true,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final Color? tint;
  final Color? borderColor;
  final bool blur;

  @override
  Widget build(BuildContext context) {
    final Color base = tint ?? Colors.white;
    final Widget box = Container(
      padding: padding,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            base.withOpacity(blur ? 0.16 : 0.12),
            base.withOpacity(0.04),
          ],
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: borderColor ?? Colors.white.withOpacity(0.12),
        ),
      ),
      child: child,
    );

    return Container(
      margin: margin,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: blur
            ? BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                child: box,
              )
            : box,
      ),
    );
  }
}

// شارة صغيرة بلون واحد.
Widget uiPill(String text, Color color) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: color.withOpacity(0.15),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: color.withOpacity(0.6)),
    ),
    child: Text(
      text,
      style: TextStyle(
        color: color,
        fontSize: 10,
        fontWeight: FontWeight.bold,
      ),
    ),
  );
}

// حالة المباراة بلون وكلمة واضحة. الحالات غير المعروفة تظهر كما هي.
Widget uiStatusPill(String status) {
  if (kLiveStatuses.contains(status)) return uiPill('مباشر 🔴', kUiRed);
  if (kFinishedStatuses.contains(status)) return uiPill('منتهية', kUiMuted);
  if (kPostponedStatuses.contains(status)) {
    return uiPill('مؤجلة', Colors.amber);
  }
  if (status == 'NS') return uiPill('قادمة', kUiSky);
  return uiPill(status.isEmpty ? 'غير معروفة' : status, kUiMuted);
}

// شعار الفريق. بدون رابط أو عند فشل التحميل تظهر أيقونة بديلة.
Widget uiCrest(dynamic url, double size) {
  final String u = url is String ? url.trim() : '';
  final Widget fallback = Container(
    width: size,
    height: size,
    decoration: const BoxDecoration(
      shape: BoxShape.circle,
      color: Color(0xFF1E293B),
    ),
    child: Icon(Icons.shield, size: size * 0.5, color: kUiSky),
  );
  if (u.isEmpty) return fallback;
  return Image.network(
    u,
    width: size,
    height: size,
    errorBuilder: (_, __, ___) => fallback,
  );
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String footballApiKey = '', geminiApiKey = '', errorMessage = '';
  String warningMessage = '';
  String selectedLeague = 'الكل';
  String clubSearchQuery = '';

  final TextEditingController _searchCtrl = TextEditingController();
  final ValueNotifier<int> _historyRevision = ValueNotifier<int>(0);

  List<dynamic> allMatches = [], savedHistory = [];

  bool isLoading = false;
  int selectedTab = 0;

  Map<String, dynamic> teamWeights = {};

  @override
  void initState() {
    super.initState();
    _loadLocalData();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _historyRevision.dispose();
    super.dispose();
  }

  Future<void> _loadLocalData() async {
    final prefs = await SharedPreferences.getInstance();

    final cachedMatches = prefs.getString('offline_matches_cache');

    final loadedWeights = safeDecode(
      prefs.getString('team_weights_v4'),
      <String, dynamic>{},
    );

    final loadedHistory = safeDecode(
      prefs.getString('saved_history'),
      <dynamic>[],
    );

    if (!mounted) return;

    setState(() {
      footballApiKey = prefs.getString('football_api_key') ?? '';
      geminiApiKey = prefs.getString('gemini_api_key') ?? '';

      // القيم تُحمّل كما هي (حتى التالف منها) ولا تُعدَّل أو تُحذف من التخزين.
      teamWeights = loadedWeights is Map
          ? Map<String, dynamic>.fromEntries(
              loadedWeights.entries.map(
                (e) => MapEntry(e.key.toString(), e.value),
              ),
            )
          : <String, dynamic>{};

      savedHistory = loadedHistory is List
          ? loadedHistory
          : <dynamic>[];

      if (cachedMatches != null && allMatches.isEmpty) {
        final decoded = safeDecode(cachedMatches, <dynamic>[]);

        if (decoded is List) {
          allMatches = decoded;
        }
      }
    });

    // جلب المباريات لا يعتمد على وجود مفتاح API-Football.
    await fetchTodayMatches();
  }

  Future<void> fetchTodayMatches() async {
    if (!mounted) return;

    setState(() {
      isLoading = true;
      errorMessage = '';
    });

    try {
      final today = intl.DateFormat('yyyy-MM-dd').format(nowSyria());

      // Worker يعيد مباريات ثلاثة أيام بتوقيت دمشق، ويعيد النجاحات حتى لو فشل بعض الدوريات.
      final response = await cfGet(
        '/fixtures?date=$today',
        footballApiKey,
      );

      if (response.statusCode == 200) {
        final decoded = safeDecode(response.body, null);

        if (decoded is! Map || decoded['response'] is! List) {
          throw Exception('صيغة بيانات المباريات غير صحيحة');
        }

        final fetched = List<dynamic>.from(decoded['response'])
            .where((m) => m is Map && m['fixture'] is Map)
            .toList();

        final meta = decoded['meta'];
        final bool complete = meta is Map && meta['complete'] == true;
        final int failedTasks = meta is Map
            ? ((meta['failedTasks'] as num?) ?? 0).toInt()
            : 0;
        final int totalTasks = meta is Map
            ? ((meta['tasks'] as num?) ?? 0).toInt()
            : 0;

        fetched.sort((a, b) => _dateKey(a).compareTo(_dateKey(b)));

        // عند الاكتمال تُستبدل المباريات كما كان. عند النقص نحتفظ بالمحفوظ
        // للدوريات التي فشلت، والمجلوب الناجح يحلّ محل القديم بنفس المعرّف.
        final List<dynamic> merged =
            complete ? fetched : _mergeMatches(allMatches, fetched);

        final prefs = await SharedPreferences.getInstance();

        await prefs.setString(
          'offline_matches_cache',
          json.encode(merged),
        );

        // التعلم من النتائج الصالحة المجلوبة فقط (النتائج غير الصالحة تُتجاهل داخلياً).
        try {
          await _selfLearnDual(fetched);
        } catch (_) {}
        await _reloadHistoryFromStorage();

        // تسوية النتائج لا تُنتظر، فلا تؤخر عرض المباريات ولا تؤثر على الجلب.
        _settlePendingResults().catchError((_) {});

        if (!mounted) return;

        setState(() {
          allMatches = merged;
          isLoading = false;
          errorMessage = '';
          warningMessage = complete
              ? ''
              : 'التحديث جزئي: فشل جلب $failedTasks من $totalTasks طلباً. '
                  'قد تكون بعض المباريات قديمة.';
        });
      } else {
        if (!mounted) return;

        final detail = errorMessageFrom(
          safeDecode(response.body, null),
          fallback: 'خطأ من الخادم',
        );

        setState(() {
          isLoading = false;
          errorMessage = allMatches.isEmpty
              ? 'فشل الاتصال (${response.statusCode}): $detail'
              : '';
          warningMessage = allMatches.isEmpty
              ? ''
              : 'تعذر تحديث المباريات (${response.statusCode}): $detail. '
                  'نعرض البيانات المحفوظة وقد تكون قديمة.';
        });
      }
    } catch (_) {
      if (!mounted) return;

      setState(() {
        isLoading = false;
        errorMessage = allMatches.isEmpty
            ? 'تعذر الاتصال بالخادم. تحقق من الإنترنت ثم حدّث.'
            : '';
        warningMessage = allMatches.isEmpty
            ? ''
            : 'تعذر تحديث المباريات. نعرض البيانات المحفوظة وقد تكون قديمة.';
      });
    }
  }

  String _dateKey(dynamic m) {
    if (m is! Map || m['fixture'] is! Map) return '';
    return m['fixture']['date']?.toString() ?? '';
  }

  String? _fixtureKey(dynamic m) {
    if (m is! Map || m['fixture'] is! Map) return null;
    return m['fixture']['id']?.toString();
  }

  // مباراة محفوظة تُبقى فقط إذا كانت ضمن نافذة الأيام الحالية.
  bool _isRecentMatch(dynamic m) {
    try {
      final start = nowSyria().subtract(const Duration(days: 1));
      return toSyriaTime(_dateKey(m)).isAfter(start);
    } catch (_) {
      return false;
    }
  }

  List<dynamic> _mergeMatches(List<dynamic> cached, List<dynamic> fresh) {
    final byId = <String, dynamic>{};

    for (final m in cached) {
      final key = _fixtureKey(m);
      if (key != null && _isRecentMatch(m)) byId[key] = m;
    }

    for (final m in fresh) {
      final key = _fixtureKey(m);
      if (key != null) byId[key] = m;
    }

    final list = byId.values.toList();
    list.sort((a, b) => _dateKey(a).compareTo(_dateKey(b)));
    return list;
  }

  bool _settling = false;

  // يسوّي المباريات المحفوظة التي لم تُسوَّ بعد عبر /result، حتى لو خرجت من نافذة الجلب.
  // لا يعدّل توقعاً محفوظاً، ولا يعيد تسوية مباراة سوّيت من قبل، وأي فشل يُتجاهل.
  Future<void> _settlePendingResults() async {
    // التسوية متوقفة مؤقتاً: لا طلبات /result ولا كتابة.
    if (!kSettlementEnabled) return;
    if (_settling) return;
    _settling = true;

    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = readStoredStrict(
        prefs.getString('saved_history'),
        <dynamic>[],
        (v) => v is List,
      );
      if (stored is! List) return;

      final candidates = <Map>[];
      for (final h in stored) {
        if (h is! Map || h['learned'] == true || h['id'] == null) continue;
        if (validNonNegative(h['predHome']) == null ||
            validNonNegative(h['predAway']) == null) {
          continue;
        }
        candidates.add(h);
      }

      // الأقدم محاولةً أولاً، فلا تحجب المباريات المعلّقة بقية السجل.
      candidates.sort((a, b) =>
          (a['settleLastTry']?.toString() ?? '')
              .compareTo(b['settleLastTry']?.toString() ?? ''));

      final ids = candidates
          .take(kSettleBatch)
          .map((h) => h['id'].toString())
          .toList();

      for (final id in ids) {
        try {
          final res = await cfGet('/result?fixture=$id', footballApiKey);

          // لا تُسوّى المباراة إلا إذا أكد الـ Worker أنها منتهية ونتيجتها متاحة وصالحة.
          final body = res.statusCode == 200 ? safeDecode(res.body, {}) : null;
          final meta = body is Map ? body['meta'] : null;
          final resp = body is Map ? body['response'] : null;
          final settleable = meta is Map &&
              meta['available'] == true &&
              resp is Map &&
              resp['fixtureId']?.toString() == id &&
              resp['status'] == 'FT';

          final gh = settleable ? readGoal(resp['goals'], 'home') : null;
          final ga = settleable ? readGoal(resp['goals'], 'away') : null;

          if (gh == null || ga == null) {
            // المباراة لم تنتهِ أو النتيجة غير متاحة: تبقى بانتظار التسوية.
            await _markSettleAttempt(id);
            continue;
          }

          await withStoreLock(() async {
            final p = await SharedPreferences.getInstance();
            final hist = readStoredStrict(
              p.getString('saved_history'),
              <dynamic>[],
              (v) => v is List,
            );
            if (hist is! List) return;

            // لا نسوّي إلا السجل الذي ما زال غير مسوّى، فلا تُعاد التسوية ولا تُعدَّل النتيجة.
            final idx = hist.indexWhere(
              (h) => h is Map && h['id']?.toString() == id && h['learned'] != true,
            );
            if (idx == -1) return;

            final rec = Map<String, dynamic>.from(hist[idx] as Map);
            rec['actual'] = '$gh - $ga';
            rec['learned'] = true;
            rec['settledAt'] = DateTime.now().toUtc().toIso8601String();
            hist[idx] = rec;

            await p.setString('saved_history', json.encode(hist));
          });
        } catch (_) {
          // فشل نتيجة مباراة واحدة لا يوقف بقية التسوية ولا بقية التطبيق.
        }
      }
    } catch (_) {
      // فشل التسوية لا يؤثر على عرض التطبيق.
    } finally {
      _settling = false;
      await _reloadHistoryFromStorage();
    }
  }

  // يسجّل وقت آخر محاولة فاشلة فقط، دون أن يمس النتيجة أو حالة التسوية.
  Future<void> _markSettleAttempt(String id) async {
    await withStoreLock(() async {
      final p = await SharedPreferences.getInstance();
      final hist = readStoredStrict(
        p.getString('saved_history'),
        <dynamic>[],
        (v) => v is List,
      );
      if (hist is! List) return;

      final idx = hist.indexWhere(
        (h) => h is Map && h['id']?.toString() == id && h['learned'] != true,
      );
      if (idx == -1) return;

      final rec = Map<String, dynamic>.from(hist[idx] as Map);
      rec['settleLastTry'] = DateTime.now().toUtc().toIso8601String();
      hist[idx] = rec;

      await p.setString('saved_history', json.encode(hist));
    });
  }

  // يتعلم فقط من مباراة منتهية لها توقع محفوظ ونتيجة صالحة.
  // أي بيانات ناقصة أو غير صالحة تُتجاهل ولا تُكتب مكان القيمة المفقودة.
  Future<void> _selfLearnDual(List<dynamic> fetchedMatches) async {
    // التسوية متوقفة مؤقتاً: لا تُقرأ ولا تُكتب أي نتيجة.
    if (!kSettlementEnabled) return;

    bool updated = false;
    final touchedTeams = <String>{};

    for (final m in fetchedMatches) {
      if (m is! Map) continue;

      final fixture = m['fixture'];
      final teams = m['teams'];
      if (fixture is! Map || teams is! Map) continue;

      final status = fixture['status'];
      if (status is! Map || !kSettleableStatuses.contains(status['short'])) {
        continue;
      }

      final id = fixture['id']?.toString();
      final homeRaw = teams['home'];
      final awayRaw = teams['away'];
      if (id == null || homeRaw is! Map || awayRaw is! Map) continue;

      final homeId = homeRaw['id']?.toString();
      final awayId = awayRaw['id']?.toString();
      if (homeId == null || awayId == null || homeId == awayId) continue;

      // نتيجة ناقصة أو غير صالحة: لا نتعلم منها.
      final actualH = readGoal(m['goals'], 'home');
      final actualA = readGoal(m['goals'], 'away');
      if (actualH == null || actualA == null) continue;

      // المباراة تُتعلَّم مرة واحدة فقط، حتى لو وُجد لها سجل مكرر.
      final alreadyLearned = savedHistory.any(
        (h) => h is Map && h['id']?.toString() == id && h['learned'] == true,
      );
      if (alreadyLearned) continue;

      final idx = savedHistory.indexWhere(
        (h) => h is Map && h['id']?.toString() == id && h['learned'] == false,
      );
      if (idx == -1) continue;

      final record = savedHistory[idx] as Map;

      // توقع ناقص أو غير صالح: نتجاهل السجل بدل تصفيره.
      final predH = validNonNegative(record['predHome']);
      final predA = validNonNegative(record['predAway']);
      if (predH == null || predA == null) continue;

      // التعلم مغلق: نسوّي النتيجة ونحفظها فقط، ولا نغيّر أي وزن.
      if (!kSelfLearningEnabled) {
        record['learned'] = true;
        record['actual'] = '$actualH - $actualA';
        record['settledAt'] = DateTime.now().toUtc().toIso8601String();
        updated = true;
        continue;
      }

      // إدخال أوزان تالف: نتجاهل المباراة ولا نكتب فوقه.
      final hRaw = teamWeights[homeId];
      final aRaw = teamWeights[awayId];
      if ((hRaw != null && !isValidWeightEntry(hRaw)) ||
          (aRaw != null && !isValidWeightEntry(aRaw))) {
        continue;
      }

      final hData = Map<String, dynamic>.from(
        hRaw ??
            {
              'name': homeRaw['name']?.toString() ?? homeId,
              'att': 1.0,
              'def': 1.0,
            },
      );

      final aData = Map<String, dynamic>.from(
        aRaw ??
            {
              'name': awayRaw['name']?.toString() ?? awayId,
              'att': 1.0,
              'def': 1.0,
            },
      );

      final hAtt = (hData['att'] as num).toDouble();
      final hDef = (hData['def'] as num).toDouble();
      final aAtt = (aData['att'] as num).toDouble();
      final aDef = (aData['def'] as num).toDouble();

      hData['att'] = nudgeWeight(hAtt, actualH - predH);
      hData['def'] = nudgeWeight(hDef, actualA - predA);
      aData['att'] = nudgeWeight(aAtt, actualA - predA);
      aData['def'] = nudgeWeight(aDef, actualH - predH);

      teamWeights[homeId] = hData;
      teamWeights[awayId] = aData;
      touchedTeams.add(homeId);
      touchedTeams.add(awayId);

      record['learned'] = true;
      record['actual'] = '$actualH - $actualA';

      updated = true;
    }

    if (updated) {
      await withStoreLock(() async {
        final p = await SharedPreferences.getInstance();

        // قراءة صارمة قبل الكتابة: التخزين التالف يبقى كما هو ولا يُستبدل.
        final storedWeights = readStoredStrict(
          p.getString('team_weights_v4'),
          <String, dynamic>{},
          (v) => v is Map,
        );
        final storedHistory = readStoredStrict(
          p.getString('saved_history'),
          <dynamic>[],
          (v) => v is List,
        );
        if (storedWeights == null || storedHistory == null) return;

        // ندمج فقط الفرق التي تغيّرت، ونبقي باقي الأوزان المخزّنة كما هي.
        final mergedWeights = Map<String, dynamic>.from(storedWeights as Map);
        for (final id in touchedTeams) {
          final w = teamWeights[id];
          if (w != null) mergedWeights[id] = w;
        }

        // ندمج فقط السجلات التي تعلّمت الآن (من learned=false إلى true).
        final mergedHistory = List<dynamic>.from(storedHistory as List);
        for (final h in savedHistory) {
          if (h is! Map || h['learned'] != true) continue;
          final idx = mergedHistory.indexWhere(
            (x) =>
                x is Map &&
                x['id']?.toString() == h['id']?.toString() &&
                x['learned'] == false,
          );
          if (idx != -1) mergedHistory[idx] = h;
        }

        await p.setString('team_weights_v4', json.encode(mergedWeights));
        await p.setString('saved_history', json.encode(mergedHistory));
      });
    }
  }

  // يعيد قراءة السجل والأوزان من التخزين، ثم يُعلِم شاشة السجل فوراً بالتغيير.
  // القراءة صارمة: التخزين التالف يبقى كما هو ولا يُستبدل بشيء.
  Future<void> _reloadHistoryFromStorage() async {
    try {
      final p = await SharedPreferences.getInstance();
      final hist = readStoredStrict(
        p.getString('saved_history'),
        <dynamic>[],
        (v) => v is List,
      );
      final weights = readStoredStrict(
        p.getString('team_weights_v4'),
        <String, dynamic>{},
        (v) => v is Map,
      );
      if (!mounted) return;

      setState(() {
        if (hist is List) savedHistory = hist;
        if (weights is Map) {
          teamWeights = Map<String, dynamic>.fromEntries(
            weights.entries.map(
              (e) => MapEntry(e.key.toString(), e.value),
            ),
          );
        }
      });

      _historyRevision.value = _historyRevision.value + 1;
    } catch (_) {
      // تعذر القراءة: تبقى البيانات المعروضة كما هي.
    }
  }

  List<dynamic> get _tabMatchesOnly {
    final now = nowSyria();
    final todayDate = DateTime(now.year, now.month, now.day);
    final tomorrowDate = todayDate.add(const Duration(days: 1));
    final afterTomorrowDate = todayDate.add(const Duration(days: 2));

    return allMatches.where((m) {
      final status = m['fixture']['status']['short'];

      if (selectedTab == 3) return kFinishedStatuses.contains(status);
      if (kFinishedStatuses.contains(status)) return false;

      final mTime = tryParseSyria(m['fixture']?['date']);
      if (mTime == null) return false;
      final mDate = DateTime(mTime.year, mTime.month, mTime.day);

      if (selectedTab == 0) return mDate == todayDate;
      if (selectedTab == 1) return mDate == tomorrowDate;
      if (selectedTab == 2) return mDate == afterTomorrowDate;

      return false;
    }).toList();
  }

  List<Map<String, dynamic>> get _leagueBubbles {
    final counts = <String, int>{};

    for (var m in _tabMatchesOnly) {
      final lg = (m['league']['name'] ?? 'أخرى').toString();
      counts[lg] = (counts[lg] ?? 0) + 1;
    }

    final list = <Map<String, dynamic>>[
      {'name': 'الكل', 'count': _tabMatchesOnly.length}
    ];

    counts.forEach((k, v) {
      list.add({'name': k, 'count': v});
    });

    return list;
  }

  List<dynamic> get _filteredMatches {
    return _tabMatchesOnly.where((m) {
      if (selectedLeague != 'الكل' &&
          m['league']['name'] != selectedLeague) {
        return false;
      }

      if (clubSearchQuery.isNotEmpty) {
        final q = clubSearchQuery.toLowerCase();
        final h = m['teams']['home']['name'].toString().toLowerCase();
        final a = m['teams']['away']['name'].toString().toLowerCase();
        final ha = displayTeamName(m['teams']['home']['name']).toLowerCase();
        final aa = displayTeamName(m['teams']['away']['name']).toLowerCase();

        if (!h.contains(q) && !a.contains(q) &&
            !ha.contains(q) && !aa.contains(q)) {
          return false;
        }
      }

      return true;
    }).toList();
  }

  String _countdown(
    String dateStr,
    String status,
    dynamic goals,
    num? elapsed,
  ) {
    final gh = goals?['home'] ?? '-';
    final ga = goals?['away'] ?? '-';

    if (kFinishedStatuses.contains(status)) {
      return 'انتهت: $gh - $ga';
    }

    if (kPostponedStatuses.contains(status)) {
      return 'مؤجلة أو ملغاة';
    }

    if (kLiveStatuses.contains(status)) {
      // لا نختلق دقيقة: إذا لم تتوفر تُعرض LIVE فقط.
      if (elapsed == null) return 'مباشر: $gh - $ga 🔴';
      return 'مباشر (${elapsed}د): $gh - $ga 🔴';
    }

    final parsedStart = tryParseSyria(dateStr);
    if (parsedStart == null) return 'موعد غير معروف';

    final diff = parsedStart.difference(nowSyria());

    if (diff.isNegative) return 'جارية أو بدأت للتو';

    return 'متبقي: ${diff.inHours} س و ${diff.inMinutes % 60} د';
  }

  Future<void> _showSmartGoldenSheet() async {
    final candidates = _tabMatchesOnly
        .where((m) => m['fixture']['status']['short'] == 'NS')
        .take(8)
        .toList();

    if (candidates.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('لا توجد مباريات قادمة لاستخراج الورقة الذهبية.'),
        ),
      );
      return;
    }

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(
        child: CircularProgressIndicator(color: Colors.amber),
      ),
    );

    final List<Map<String, dynamic>> evaluated = [];

    Future<Map<String, dynamic>?> evaluateOne(dynamic m) async {
      try {
        final fId = m['fixture']['id'];
        final homeName = displayTeamName(m['teams']['home']['name']);
        final awayName = displayTeamName(m['teams']['away']['name']);
        final hId = m['teams']['home']['id'].toString();
        final aId = m['teams']['away']['id'].toString();

        final res = await cfGet('/predictions?fixture=$fId', footballApiKey);
        if (res.statusCode != 200) return null;

        final decoded = safeDecode(res.body, {});
        final pList = decoded is Map ? decoded['response'] as List? : null;
        if (pList == null || pList.isEmpty || pList.first is! Map) return null;
        final item = pList.first;

        double? readAverage(List<String> path) => readAverageFrom(item, path);

        final hGf = readAverage(['teams','home','last_10','goals','for','average']);
        final hGa = readAverage(['teams','home','last_10','goals','against','average']);
        final aGf = readAverage(['teams','away','last_10','goals','for','average']);
        final aGa = readAverage(['teams','away','last_10','goals','against','average']);
        if ([hGf, hGa, aGf, aGa].any((v) => v == null)) return null;

        final lam = preMatchLambda(
          hGf: hGf,
          hGa: hGa,
          aGf: aGf,
          aGa: aGa,
          hAtt: effectiveWeight(teamWeights[hId], 'att'),
          hDef: effectiveWeight(teamWeights[hId], 'def'),
          aAtt: effectiveWeight(teamWeights[aId], 'att'),
          aDef: effectiveWeight(teamWeights[aId], 'def'),
        );
        if (lam == null) return null;
        // السقف 6 كما في مسار التحليل العادي (_analyzeMatch).
        double finalHome = lam.home;
        double finalAway = lam.away;

        // تطبيق Elo عند توفر تقييم الفريقين.
        try {
          final eloRes = await cfGet(
            '/elo?home=$hId&away=$aId',
            footballApiKey,
          );

          if (eloRes.statusCode == 200) {
            final eloData = safeDecode(eloRes.body, {});
            final response =
                eloData is Map ? eloData['response'] : null;
            final meta = eloData is Map ? eloData['meta'] : null;

            if (response is Map &&
                meta is Map &&
                meta['available'] == true &&
                response['homeRating'] is num &&
                response['awayRating'] is num) {
              final adjusted = EloAdjustment.apply(
                homeLambda: finalHome,
                awayLambda: finalAway,
                homeRating:
                    (response['homeRating'] as num).toDouble(),
                awayRating:
                    (response['awayRating'] as num).toDouble(),
              );

              if (adjusted != null) {
                finalHome = adjusted[0];
                finalAway = adjusted[1];
              }
            }
          }
        } catch (_) {
          // نحتفظ بتوقع Poisson عند تعذر Elo.
        }

        final expH = finalHome.clamp(0.0, 6.0).toDouble();
        final expA = finalAway.clamp(0.0, 6.0).toDouble();
        final grid = computeGridProbs(expH, expA);
        if (grid == null) return null;

        final calibrated = calibrateGoalMarkets(
          over15: grid.over15,
          over25: grid.over25,
          over35: grid.over35,
          over45: grid.over45,
          btts: grid.btts,
        );

        final calibrated1X2 = calibrate1X2(
          home: grid.home,
          draw: grid.draw,
          away: grid.away,
        );       
        final quality = item['dataQuality'] is Map ? item['dataQuality'] : {};
        final hSample = (quality['homeSampleSize'] as num?)?.toDouble() ?? 0;
        final aSample = (quality['awaySampleSize'] as num?)?.toDouble() ?? 0;
        final sampleQuality = (min(hSample, aSample) / 10).clamp(0.0, 1.0).toDouble();

        final markets = <Map<String, dynamic>>[
          {'type':'الفوز 1X2','pick':'فوز $homeName','p':calibrated1X2.home,'penalty':4.0},
          {'type':'الفوز 1X2','pick':'التعادل','p':calibrated1X2.draw,'penalty':4.0},
          {'type':'الفوز 1X2','pick':'فوز $awayName','p':calibrated1X2.away,'penalty':4.0},
          {'type':'الفرصة المزدوجة','pick':'1X — $homeName أو التعادل','p':calibrated1X2.home + calibrated1X2.draw,'penalty':1.5},
          {'type':'الفرصة المزدوجة','pick':'X2 — التعادل أو $awayName','p':calibrated1X2.draw + calibrated1X2.away,'penalty':1.5},
          {'type':'الفرصة المزدوجة','pick':'12 — فوز أحد الفريقين','p':calibrated1X2.home + calibrated1X2.away,'penalty':1.5},
          {'type':'الأهداف 1.5','pick':'أكثر من 1.5 هدف','p':calibrated.over15,'penalty':2.5},
          {'type':'الأهداف 1.5','pick':'أقل من 1.5 هدف','p':calibrated.under15,'penalty':2.5},
          {'type':'الأهداف 2.5','pick':'أكثر من 2.5 هدف','p':calibrated.over25,'penalty':2.5},
          {'type':'الأهداف 2.5','pick':'أقل من 2.5 هدف','p':calibrated.under25,'penalty':2.5},
          {'type':'الأهداف 3.5','pick':'أكثر من 3.5 هدف','p':calibrated.over35,'penalty':2.5},
          {'type':'الأهداف 3.5','pick':'أقل من 3.5 هدف','p':calibrated.under35,'penalty':2.5},
          {'type':'الأهداف 4.5','pick':'أكثر من 4.5 هدف','p':calibrated.over45,'penalty':2.5},
          {'type':'الأهداف 4.5','pick':'أقل من 4.5 هدف','p':calibrated.under45,'penalty':2.5},
        ];

        // لا نختار سوقاً ضعيفاً. التقييم يوازن الاحتمال ومخاطر السوق وجودة العينة.
        final eligible = markets.where((market) => (market['p'] as double) >= 55).toList();
        // شرط العينة الموحّد: 10 مباريات مكتملة على الأقل لكل فريق.
        if (eligible.isEmpty || min(hSample, aSample) < kMinGoalSample) return null;
        for (final market in eligible) {
          final probability = market['p'] as double;
          final riskPenalty = (100 - probability) * 0.12;
          market['score'] = (probability - riskPenalty - (market['penalty'] as double) +
              (sampleQuality * 2.0)).toDouble();
        }
        eligible.sort((a, b) => (b['score'] as double).compareTo(a['score'] as double));
        final selected = eligible.first;
        final confidence = selected['p'] as double;
        final reason = 'احتمال ${confidence.toStringAsFixed(1)}%، مع مراعاة مخاطر السوق واكتمال عينة آخر 10 مباريات.';

        return {
          'match': '$homeName 🆚 $awayName',
          'market': selected['type'],
          'pick': selected['pick'],
          'confidence': confidence,
          'score': selected['score'] as double,
          'reason': reason,
          'homeExpected': expH,
          'awayExpected': expA,
          'sampleQuality': sampleQuality,
        };
      } catch (_) {
        return null;
      }
    }

    const int kGoldenConcurrency = 3;
    for (var i = 0; i < candidates.length; i += kGoldenConcurrency) {
      final end = min(i + kGoldenConcurrency, candidates.length);
      final results = await Future.wait(candidates.sublist(i, end).map(evaluateOne));
      for (final result in results) {
        if (result != null) evaluated.add(result);
      }
    }

    if (mounted) Navigator.pop(context);
    if (evaluated.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('لا توجد مباريات بعينة مكتملة واختيار يتجاوز حد الأمان لاستخراج البطاقة الذهبية.')),
      );
      return;
    }

    evaluated.sort((a, b) => (b['score'] as double).compareTo(a['score'] as double));
    final averageConfidence = evaluated
            .map((e) => e['confidence'] as double)
            .reduce((a, b) => a + b) / evaluated.length;
    final weakest = evaluated.map((e) => e['confidence'] as double).reduce((a, b) => a < b ? a : b);
    final riskLabel = weakest >= 70 && averageConfidence >= 75
        ? 'متوسطة إلى منخفضة'
        : (weakest >= 60 ? 'متوسطة' : 'مرتفعة');

    final shareText = '🏆 البطاقة الذهبية — jaafar.H.L\$\n\n' +
        evaluated.map((e) => '⚽ ${e['match']}\n'
            'نوع السوق: ${e['market']}\n'
            'الاختيار: ${e['pick']}\n'
            'الاحتمال: ${(e['confidence'] as double).toStringAsFixed(1)}%\n'
            'السبب: ${e['reason']}').join('\n\n') +
        '\n\nعدد المباريات: ${evaluated.length}\nمخاطرة المجموعة: $riskLabel\n'
        'النسبة الإجمالية غير محسوبة: ترابط المباريات غير متوفر في البيانات.';

    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: const Color(0xFF111A2E),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: const BorderSide(color: Colors.amber, width: 1)),
          title: const Row(children: [
            Icon(Icons.workspace_premium, color: Colors.amber),
            SizedBox(width: 8),
            Text('البطاقة الذهبية — تحليل الأسواق', style: TextStyle(color: Colors.amber, fontWeight: FontWeight.bold, fontSize: 15)),
          ]),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                ...evaluated.map((item) => Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(color: const Color(0xFF070D19), borderRadius: BorderRadius.circular(10)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(displayMatchString(item['match'].toString()), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(height: 6),
                    Text('السوق: ${item['market']}', style: const TextStyle(color: Colors.amber, fontSize: 12)),
                    Text('الاختيار: ${item['pick']}', style: const TextStyle(color: kUiPurple, fontSize: 13, fontWeight: FontWeight.bold)),
                    Text('احتمال النموذج: ${(item['confidence'] as double).toStringAsFixed(1)}%', style: const TextStyle(color: Colors.white, fontSize: 12)),
                    Text('السبب: ${item['reason']}', style: const TextStyle(color: Colors.white70, fontSize: 11)),
                    Text('الأهداف المتوقعة: ${(item['homeExpected'] as double).toStringAsFixed(2)} - ${(item['awayExpected'] as double).toStringAsFixed(2)}', style: const TextStyle(color: Colors.white54, fontSize: 10)),
                  ]),
                )),
                const Divider(color: Colors.white24),
                Text('عدد المباريات: ${evaluated.length}', style: const TextStyle(fontWeight: FontWeight.bold)),
                Text('تقييم مخاطرة المجموعة: $riskLabel', style: const TextStyle(color: Colors.amber, fontWeight: FontWeight.bold)),
                Text('متوسط احتمالات الاختيارات: ${averageConfidence.toStringAsFixed(1)}% (ليس احتمال نجاح المجموعة)', style: const TextStyle(color: Colors.white70, fontSize: 11)),
                const Text('لا تُعرض نسبة نجاح إجمالية؛ لأن ترابط نتائج المباريات غير متوفر.', style: TextStyle(color: Colors.white54, fontSize: 11)),
              ]),
            ),
          ),
          actions: [
            TextButton.icon(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: shareText));
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم نسخ البطاقة الذهبية ✅'), backgroundColor: kUiSuccess));
              },
              icon: const Icon(Icons.copy, color: Colors.amber),
              label: const Text('نسخ للمشاركة', style: TextStyle(color: Colors.amber)),
            ),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق')),
          ],
        ),
      ),
    );
  }

  Widget _tabButton(String label, int index) {
    final isSelected = selectedTab == index;

    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() {
          selectedTab = index;
          selectedLeague = 'الكل';
        }),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 9),
          margin: const EdgeInsets.symmetric(horizontal: 3),
          decoration: BoxDecoration(
            gradient: isSelected
                ? const LinearGradient(
                    colors: [
                      kUiPurple,
                      kUiPurpleMid,
                    ],
                  )
                : null,
            color: isSelected ? null : const Color(0xFF111A2E),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 13,
              color: Colors.white,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final displayed = _filteredMatches;
    final bubbles = _leagueBubbles;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'jaafar.H.L\$ ⚽',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 16,
          ),
        ),
        backgroundColor: const Color(0xFF0B1222),
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(
              Icons.workspace_premium,
              color: Colors.amber,
            ),
            tooltip: 'ورقة اليوم الذهبية',
            onPressed: _showSmartGoldenSheet,
          ),
          IconButton(
            icon: const Icon(
              Icons.bar_chart,
              color: kUiPurpleSoft,
            ),
            tooltip: 'سجل الدقة والتعلم',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => Directionality(
                  textDirection: TextDirection.rtl,
                  child: HistoryScreen(
                    revision: _historyRevision,
                    initialHistory: savedHistory,
                    initialWeights: teamWeights,
                    onRefresh: _settlePendingResults,
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'تحديث المباريات',
            onPressed: fetchTodayMatches,
          ),
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: 'الإعدادات',
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const Directionality(
                    textDirection: TextDirection.rtl,
                    child: SettingsScreen(),
                  ),
                ),
              );
              _loadLocalData();
            },
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
            child: TextField(
              controller: _searchCtrl,
              onChanged: (v) {
                setState(() => clubSearchQuery = v.trim());
              },
              decoration: InputDecoration(
                hintText: 'ابحث باسم النادي (مثال: ليفربول، آرسنال)...',
                hintStyle: const TextStyle(
                  fontSize: 13,
                  color: Colors.grey,
                ),
                prefixIcon: const Icon(
                  Icons.search,
                  color: kUiPurple,
                ),
                suffixIcon: clubSearchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() => clubSearchQuery = '');
                        },
                      )
                    : null,
                filled: true,
                fillColor: kUiCard,
                contentPadding: const EdgeInsets.symmetric(vertical: 0),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
            child: Row(
              children: [
                _tabButton('اليوم', 0),
                _tabButton('غداً', 1),
                _tabButton('بعد غد', 2),
                _tabButton('المنتهية', 3),
              ],
            ),
          ),
          if (bubbles.length > 1) _leagueStrip(bubbles),
          if (warningMessage.isNotEmpty) _warningBanner(warningMessage),
          Expanded(child: _matchesBody(displayed)),
        ],
      ),
    );
  }

  // شريط الدوريات الأفقي مع عدد المباريات في كل دوري.
  Widget _leagueStrip(List<Map<String, dynamic>> bubbles) {
    return SizedBox(
      height: 50,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        itemCount: bubbles.length,
        itemBuilder: (ctx, i) {
          final b = bubbles[i];
          final name = b['name'].toString();
          final count = b['count'];
          final isSel = selectedLeague == name;

          return GestureDetector(
            onTap: () => setState(() {
              selectedLeague = name;
            }),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              margin: const EdgeInsets.symmetric(horizontal: 4),
              padding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 6,
              ),
              decoration: BoxDecoration(
                gradient: isSel
                    ? const LinearGradient(
                        colors: [
                          kUiPurple,
                          kUiPurpleMid,
                        ],
                      )
                    : null,
                color: isSel ? null : kUiCard,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: isSel ? Colors.transparent : Colors.white12,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    displayLeagueName(name),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: isSel
                          ? Colors.black26
                          : const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '$count',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: isSel ? Colors.white : kUiPurple,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  // رسالة التحديث الجزئي أو تعذّر التحديث مع بقاء البيانات المحفوظة معروضة.
  Widget _warningBanner(String text) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(10, 0, 10, 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.amber.withOpacity(0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.amber),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: Colors.amber,
          fontSize: 12,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  // قائمة المباريات مع حالات التحميل والخطأ والفراغ.
  Widget _matchesBody(List<dynamic> displayed) {
    if (isLoading && allMatches.isEmpty) {
      return const Center(
        child: CircularProgressIndicator(color: kUiPurple),
      );
    }

    if (errorMessage.isNotEmpty && allMatches.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(
            errorMessage,
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    if (displayed.isEmpty) {
      return const Center(
        child: Text(
          'لا توجد مباريات مطابقة حالياً.',
          style: TextStyle(color: Colors.grey),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 16),
      itemCount: displayed.length,
      itemBuilder: (context, index) => _matchCard(displayed[index]),
    );
  }

  // بطاقة مباراة: الدوري وحالتها، الفريقان مع الشعارات، الوقت أو النتيجة، والعد التنازلي.
  Widget _matchCard(dynamic m) {
    final dateStr = m['fixture']['date'];
    final status = m['fixture']['status']['short']?.toString() ?? '';
    final rawElapsed = m['fixture']['status']['elapsed'];
    final num? elapsed = rawElapsed is num ? rawElapsed : null;
    final kick = tryParseSyria(dateStr);
    final timeText = kick == null ? '--:--' : formatTimeAr(kick);
    final goals = m['goals'];
    final showScore = kFinishedStatuses.contains(status) ||
        kLiveStatuses.contains(status);
    final centerText = showScore && goals is Map
        ? '${goals['home'] ?? '-'} - ${goals['away'] ?? '-'}'
        : '🕒 $timeText';

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => Directionality(
                textDirection: TextDirection.rtl,
                child: MatchAnalysisScreen(
                  match: m,
                  footballApiKey: footballApiKey,
                  geminiApiKey: geminiApiKey,
                  teamWeights: teamWeights,
                ),
              ),
            ),
          ).then((_) => _loadLocalData());
        },
        child: GlassCard(
          margin: EdgeInsets.zero,
          blur: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '🏆 ${displayLeagueName(m['league']['name'])}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: kUiSky,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  uiStatusPill(status),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _teamColumn(
                      m['teams']['home']['name'],
                      m['teams']['home']['logo'],
                    ),
                  ),
                  Container(
                    constraints: const BoxConstraints(minWidth: 84),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: kUiBg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.white10),
                    ),
                    child: Text(
                      centerText,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  Expanded(
                    child: _teamColumn(
                      m['teams']['away']['name'],
                      m['teams']['away']['logo'],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                _countdown(dateStr, status, goals, elapsed),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: kUiPurple,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // عمود الفريق: الشعار فوق الاسم، بنفس المحاذاة في الجهتين.
  Widget _teamColumn(dynamic rawName, dynamic logo) {
    return Column(
      children: [
        uiCrest(logo, 38),
        const SizedBox(height: 6),
        Text(
          displayTeamName(rawName),
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 13,
            height: 1.2,
          ),
        ),
      ],
    );
  }
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _footballCtrl = TextEditingController();
  final _geminiCtrl = TextEditingController();

  String footballStatus = '', geminiStatus = '';
  Color footballColor = Colors.grey, geminiColor = Colors.grey;
  bool testingFootball = false, testingGemini = false;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      if (!mounted) return;
      setState(() {
        _footballCtrl.text = p.getString('football_api_key') ?? '';
        _geminiCtrl.text = p.getString('gemini_api_key') ?? '';
      });
    });
  }

  @override
  void dispose() {
    _footballCtrl.dispose();
    _geminiCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveKeys() async {
    final p = await SharedPreferences.getInstance();

    await p.setString(
      'football_api_key',
      _footballCtrl.text.trim(),
    );

    await p.setString(
      'gemini_api_key',
      _geminiCtrl.text.trim(),
    );

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تم حفظ المفاتيح بنجاح ✅'),
          backgroundColor: kUiSuccess,
        ),
      );
    }
  }

  // نسخة احتياطية: ملف JSON داخل مجلد التطبيق الخاص، فيه المفاتيح الثلاثة فقط بقيمها الخام.
  // لا تُصدَّر مفاتيح API أبداً، ولا تُقرأ أي مفاتيح أخرى.
  Future<void> _exportBackup() async {
    final keys = await withStoreLock(() async {
      final p = await SharedPreferences.getInstance();
      return <String, String?>{
        'saved_history': p.getString('saved_history'),
        'team_weights_v4': p.getString('team_weights_v4'),
        'offline_matches_cache': p.getString('offline_matches_cache'),
      };
    });

    final exportedAt = DateTime.now().toUtc().toIso8601String();
    final payload = json.encode({
      'app': 'jaafar.H.L',
      'exportedAt': exportedAt,
      'keys': keys,
    });

    final dir = await getApplicationDocumentsDirectory();
    final stamp = exportedAt.replaceAll(':', '-').replaceAll('.', '-');
    final file = File('${dir.path}/jaafar_backup_$stamp.json');
    await file.writeAsString(payload, flush: true);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('تم حفظ النسخة الاحتياطية: ${file.path}'),
          backgroundColor: kUiSuccess,
        ),
      );
    }
  }

  Future<void> _testFootball() async {
    if (!mounted) return;

    setState(() {
      testingFootball = true;
      footballStatus = 'جاري فحص اتصال ESPN...';
      footballColor = Colors.amber;
    });

    try {
      final res = await cfGet('/status', '');

      final body = json.decode(
        utf8.decode(res.bodyBytes),
      );

      final providers = body is Map ? body['providers'] : null;
      final espn = providers is Map ? providers['espn'] : null;

      if (res.statusCode == 200 &&
          espn is Map &&
          espn['ok'] == true) {
        if (!mounted) return;

        setState(() {
          footballStatus = 'اتصال ESPN يعمل بنجاح ✅';
          footballColor = kUiSuccess;
        });
      } else {
        if (!mounted) return;

        setState(() {
          footballStatus = 'خدمة ESPN لم تستجب بالشكل المتوقع ❌';
          footballColor = Colors.redAccent;
        });
      }
    } catch (e) {
      if (!mounted) return;

      setState(() {
        footballStatus = 'تعذر الاتصال بالخادم: $e';
        footballColor = Colors.redAccent;
      });
    }

    if (mounted) {
      setState(() => testingFootball = false);
    }
  }

  Future<void> _testGemini() async {
    final key = _geminiCtrl.text.trim();

    if (key.isEmpty) {
      setState(() {
        geminiStatus = 'أدخل مفتاح Gemini أولاً';
        geminiColor = Colors.amber;
      });
      return;
    }

    if (!mounted) return;

    setState(() {
      testingGemini = true;
      geminiStatus = 'جاري فحص Gemini...';
      geminiColor = Colors.amber;
    });

    try {
      final res = await geminiPost(key, 'رد بكلمة OK فقط');

      if (res.statusCode == 200 && geminiHasCandidates(res.body)) {
        if (!mounted) return;

        setState(() {
          geminiStatus = 'مفتاح Gemini يعمل بنجاح ✅';
          geminiColor = kUiSuccess;
        });
      } else {
        final err = safeDecode(res.body, {});

        if (!mounted) return;

        setState(() {
          geminiStatus =
              'خطأ (${res.statusCode}): '
              '${errorMessageFrom(err, fallback: 'تعذر فحص المفتاح')}';
          geminiColor = Colors.redAccent;
        });
      }
    } catch (e) {
      if (!mounted) return;

      setState(() {
        geminiStatus = 'فشل الاتصال: $e';
        geminiColor = Colors.redAccent;
      });
    }

    if (mounted) {
      setState(() => testingGemini = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('الإعدادات وفحص المفاتيح'),
        backgroundColor: const Color(0xFF0B1222),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '1. خدمة المباريات (ESPN)',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            const Text(
              'جلب المباريات يتم من خلال Worker ولا يحتاج مفتاح API-Football.',
              style: TextStyle(color: Colors.white70, fontSize: 12),
            ),
            const SizedBox(height: 8),
            ElevatedButton.icon(
              onPressed: testingFootball ? null : _testFootball,
              icon: const Icon(Icons.check_circle),
              label: const Text('فحص اتصال المباريات'),
            ),
            if (footballStatus.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  footballStatus,
                  style: TextStyle(
                    color: footballColor,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            const Divider(height: 30),
            const Text(
              '2. مفتاح المحلل الذكي (Gemini AI)',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _geminiCtrl,
              obscureText: true,
              decoration: const InputDecoration(
                hintText: 'الصق مفتاح Gemini هنا',
                filled: true,
                fillColor: Color(0xFF111A2E),
              ),
            ),
            const SizedBox(height: 8),
            ElevatedButton.icon(
              onPressed: testingGemini ? null : _testGemini,
              icon: const Icon(Icons.psychology),
              label: const Text('فحص مفتاح المحلل'),
            ),
            if (geminiStatus.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  geminiStatus,
                  style: TextStyle(
                    color: geminiColor,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            const SizedBox(height: 30),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton.icon(
                onPressed: _saveKeys,
                icon: const Icon(Icons.save),
                label: const Text(
                  'حفظ في الهاتف',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: kUiPurple,
                ),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 44,
              child: OutlinedButton.icon(
                onPressed: _exportBackup,
                icon: const Icon(Icons.copy),
                label: const Text('حفظ نسخة احتياطية (JSON)'),
              ),
            ),
            const Divider(height: 30),
            const Text(
              '3. حول التطبيق',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              'الإصدار $kAppVersion',
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'المطوّر: $kDeveloperName',
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
            const SizedBox(height: 4),
            Text(
              kCopyrightLine,
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

class MatchAnalysisScreen extends StatefulWidget {
  final dynamic match;
  final String footballApiKey, geminiApiKey;
  final Map<String, dynamic> teamWeights;

  const MatchAnalysisScreen({
    super.key,
    required this.match,
    required this.footballApiKey,
    required this.geminiApiKey,
    required this.teamWeights,
  });

  @override
  State<MatchAnalysisScreen> createState() =>
      _MatchAnalysisScreenState();
}

class _MatchAnalysisScreenState extends State<MatchAnalysisScreen> {
  bool loadingDetails = true;
  bool loadingAi = false;
  bool analysisDataAvailable = false;

  List<dynamic> injuries = [];

  double homeWinProb = 0;
  double drawProb = 0;
  double awayWinProb = 0;
  double over25Prob = 0;
  double under15Prob = 0;
  double over15Prob = 0;
  double under25Prob = 0;
  double under35Prob = 0;
  double over35Prob = 0;
  double under45Prob = 0;
  double over45Prob = 0;
  double doubleChance1XProb = 0;
  double doubleChanceX2Prob = 0;
  double doubleChance12Prob = 0;
  double bttsProb = 0;

  Map<String, dynamic> matchStats = {};
  bool matchStatsAvailable = false;
  bool injuriesDataAvailable = false;

  // أقل عدد مباريات مكتملة صالحة لكل فريق لحساب معدلات الأهداف.
  static const int _minGoalSample = kMinGoalSample;

  // عدد المباريات الفعلية التي حُسبت منها معدلات كل فريق (من المصدر).
  int homeGoalSample = 0;
  int awayGoalSample = 0;

  bool eloAvailable = false;
  String eloStatus = 'لم يتم الفحص';
  double? eloHomeRating;
  double? eloAwayRating;
  double? eloBeforeHome;
  double? eloBeforeAway;
  
  double expHomeGoals = 0;
  double expAwayGoals = 0;

  double confidenceScore = 0;

  String aiPunditAnalysis = '';
  String bestExactScore = 'غير متاح';
  String h2hInfo = '';
  String recordsInfo = '';

  String homeForm = '';
  String awayForm = '';
  String safePick = '';
  String pickSide = '';
  String valuePick = '';
  String trapAlert = '';
  String liveInsight = '';

  @override
  void initState() {
    super.initState();
    _analyzeMatch();
  }


  // يقرأ التوقع الأصلي المحفوظ قبل بداية المباراة (λ المضيف والضيف)، أو null إن لم يوجد.
  Future<List<double>?> _savedPredictionLambdas(String fixtureId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final hist = readStoredStrict(
        prefs.getString('saved_history'),
        <dynamic>[],
        (v) => v is List,
      );
      if (hist is! List) return null;

      for (final h in hist) {
        if (h is! Map || h['id']?.toString() != fixtureId) continue;

        final ph = validNonNegative(h['predHome']);
        final pa = validNonNegative(h['predAway']);
        if (ph == null || pa == null) return null;

        return [ph, pa];
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  // يقرأ النتيجة الدقيقة المحفوظة قبل بداية المباراة، أو null إن لم تُحفظ (سجل قديم).
  Future<String?> _savedPredictionExactScore(String fixtureId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final hist = readStoredStrict(
        prefs.getString('saved_history'),
        <dynamic>[],
        (v) => v is List,
      );
      if (hist is! List) return null;

      for (final h in hist) {
        if (h is! Map || h['id']?.toString() != fixtureId) continue;
        return storedExactScoreText(h['predictedExactScore']);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _analyzeMatch() async {
    final fixtureId = widget.match['fixture']['id'];

    final homeId =
        widget.match['teams']['home']['id'].toString();

    final awayId =
        widget.match['teams']['away']['id'].toString();

    final homeName = widget.match['teams']['home']['name'];
    final awayName = widget.match['teams']['away']['name'];

    final status = widget.match['fixture']['status']['short'];

    final elapsed =
        ((widget.match['fixture']['status']['elapsed'] as num?) ?? 45)
            .toInt();

    double? hGf;
    double? hGa;
    double? aGf;
    double? aGa;

    double marketH = 0;
    double marketD = 0;
    double marketA = 0;

    // كل مصدر يُجلب بمعزل عن الآخر: فشل الإصابات أو الإحصائيات
    // لا يمنع قراءة توقعات الأهداف، والعكس صحيح.
    try {
      final injRes = await cfGet(
        '/injuries?fixture=$fixtureId',
        widget.footballApiKey,
      );

      if (injRes.statusCode == 200) {
        final injuryData = safeDecode(injRes.body, {});
        if (injuryData is Map && injuryData['response'] is List) {
          injuries = injuryData['response'];
          injuriesDataAvailable = injuryData['meta']?['available'] == true;
        }
      }
    } catch (_) {
      // تبقى الإصابات غير متاحة من المصدر.
    }

    try {
      final statsRes = await cfGet(
        '/match-stats?fixture=$fixtureId',
        widget.footballApiKey,
      );
      if (statsRes.statusCode == 200) {
        final statsData = safeDecode(statsRes.body, {});
        if (statsData is Map && statsData['response'] is Map) {
          matchStats = Map<String, dynamic>.from(statsData['response']);
          matchStatsAvailable = statsData['meta']?['available'] == true;
        }
      }
    } catch (_) {
      // تبقى الإحصائيات غير متاحة من المصدر.
    }

    try {
      final predRes = await cfGet(
        '/predictions?fixture=$fixtureId',
        widget.footballApiKey,
      );

      if (predRes.statusCode == 200) {
        final predData = safeDecode(predRes.body, {});
        final pList =
            predData is Map ? predData['response'] as List? : null;

        if (pList != null && pList.isNotEmpty) {
          final item = pList[0];

          hGf = double.tryParse(
            item['teams']?['home']?['last_10']?['goals']?['for']
                        ?['average']
                    ?.toString() ??
                '',
          );

          hGa = double.tryParse(
            item['teams']?['home']?['last_10']?['goals']?['against']
                        ?['average']
                    ?.toString() ??
                '',
          );

          aGf = double.tryParse(
            item['teams']?['away']?['last_10']?['goals']?['for']
                        ?['average']
                    ?.toString() ??
                '',
          );

          aGa = double.tryParse(
            item['teams']?['away']?['last_10']?['goals']?['against']
                        ?['average']
                    ?.toString() ??
                '',
          );

          h2hInfo = item['h2h']?.toString() ?? '';
          homeForm = item['homeForm']?.toString() ?? '';
          awayForm = item['awayForm']?.toString() ?? '';

          final dq = item['dataQuality'];
          homeGoalSample =
              (dq?['homeSampleSize'] as num?)?.toInt() ?? 0;
          awayGoalSample =
              (dq?['awaySampleSize'] as num?)?.toInt() ?? 0;

          marketH =
              (item['marketHomeProb'] as num?)?.toDouble() ?? 0;

          marketD =
              (item['marketDrawProb'] as num?)?.toDouble() ?? 0;

          marketA =
              (item['marketAwayProb'] as num?)?.toDouble() ?? 0;

          final hRec = item['homeRecord']?.toString() ?? '';
          final aRec = item['awayRecord']?.toString() ?? '';

          if (hRec.isNotEmpty || aRec.isNotEmpty) {
            recordsInfo =
                'سجل الموسم للمضيف: $hRec | سجل الموسم للضيف: $aRec';
          }
        }
      }
    } catch (_) {
      // تبقى البيانات غير متاحة بدلاً من اختلاق معدلات أهداف.
    }

    if (kPostponedStatuses.contains(status)) {
      if (!mounted) return;

      setState(() {
        analysisDataAvailable = false;
        loadingDetails = false;
        trapAlert = 'المباراة مؤجلة أو ملغاة، لذلك لا تُحسب لها توقعات.';
      });

      return;
    }

    // في المباراة الجارية لا نستبدل الدقيقة أو الأهداف المفقودة بقيم افتراضية.
    final rawGoals = widget.match['goals'];
    final liveWithoutData = kLiveStatuses.contains(status) &&
        !(rawGoals is Map &&
            rawGoals['home'] is num &&
            rawGoals['away'] is num &&
            widget.match['fixture']['status']['elapsed'] is num);

    if (liveWithoutData) {
      if (!mounted) return;

      setState(() {
        analysisDataAvailable = false;
        loadingDetails = false;
        trapAlert =
            'بيانات النتيجة أو دقيقة المباراة غير مكتملة حالياً. لن نعرض توقعات.';
      });

      return;
    }

    // المباراة المنتهية تعرض توقعها الأصلي المحفوظ فقط، ولا يُعاد حسابه بالأوزان الحالية.
    List<double>? savedLambdas;
    String? savedExact;
    if (kFinishedStatuses.contains(status)) {
      savedLambdas = await _savedPredictionLambdas(fixtureId.toString());
      savedExact = await _savedPredictionExactScore(fixtureId.toString());

      if (savedLambdas == null) {
        if (!mounted) return;

        setState(() {
          analysisDataAvailable = false;
          loadingDetails = false;
          trapAlert =
              'لم يُحفظ توقع لهذه المباراة قبل بدايتها، لذلك لا يُعرض لها توقع.';
        });

        return;
      }
    }

    final validStats = [
      hGf,
      hGa,
      aGf,
      aGa,
    ].every(
      (v) => v != null && v.isFinite && v >= 0,
    ) &&
        homeGoalSample >= _minGoalSample &&
        awayGoalSample >= _minGoalSample;

    if (savedLambdas == null && !validStats) {
      if (!mounted) return;

      setState(() {
        analysisDataAvailable = false;
        loadingDetails = false;
        trapAlert =
            'لا تتوفر بيانات أهداف كافية من آخر 10 مباريات لكل فريق. '
            'لن نعرض توقعات رقمية غير موثوقة.';
      });

      return;
    }

    analysisDataAvailable = true;

    final homeAttack =
        effectiveWeight(widget.teamWeights[homeId], 'att');

    final homeDefense =
        effectiveWeight(widget.teamWeights[homeId], 'def');

    final awayAttack =
        effectiveWeight(widget.teamWeights[awayId], 'att');

    final awayDefense =
        effectiveWeight(widget.teamWeights[awayId], 'def');

    if (savedLambdas != null) {
      // توقع منتهٍ: نستخدم λ المحفوظة كما هي، فتطابق الشبكة التوقع الأصلي.
      expHomeGoals = savedLambdas[0];
      expAwayGoals = savedLambdas[1];
    
    } else {
      final lamAnalysis = preMatchLambda(
        hGf: hGf,
        hGa: hGa,
        aGf: aGf,
        aGa: aGa,
        hAtt: homeAttack,
        hDef: homeDefense,
        aAtt: awayAttack,
        aDef: awayDefense,
      )!;

      double finalHome = lamAnalysis.home;
      double finalAway = lamAnalysis.away;

eloAvailable = false;
eloStatus = 'غير متاح';
eloHomeRating = null;
eloAwayRating = null;
eloBeforeHome = finalHome;
eloBeforeAway = finalAway;

try {
  final eloRes = await cfGet(
    '/elo?home=$homeId&away=$awayId',
    widget.footballApiKey,
  );

  if (eloRes.statusCode != 200) {
    eloStatus = 'خطأ HTTP ${eloRes.statusCode}';
  } else {
    final eloData = safeDecode(eloRes.body, {});
    final response =
        eloData is Map ? eloData['response'] : null;
    final meta = eloData is Map ? eloData['meta'] : null;

    if (response is Map &&
        meta is Map &&
        meta['available'] == true &&
        response['homeRating'] is num &&
        response['awayRating'] is num) {
      eloHomeRating =
          (response['homeRating'] as num).toDouble();
      eloAwayRating =
          (response['awayRating'] as num).toDouble();

      final adjusted = EloAdjustment.apply(
        homeLambda: finalHome,
        awayLambda: finalAway,
        homeRating: eloHomeRating!,
        awayRating: eloAwayRating!,
      );

      if (adjusted != null) {
        finalHome = adjusted[0];
        finalAway = adjusted[1];
        eloAvailable = true;
        eloStatus = 'تم تطبيق Elo';
      } else {
        eloStatus = 'تعذر حساب التعديل';
      }
    } else {
      eloStatus = 'التقييم غير متاح للفريقين';
    }
  }
} catch (e) {
  eloStatus = 'فشل الاتصال: $e';
}

      expHomeGoals =
          finalHome.clamp(0.0, 6.0).toDouble();
      expAwayGoals =
          finalAway.clamp(0.0, 6.0).toDouble();
    }

    double calcHomeLambda = expHomeGoals;
    double calcAwayLambda = expAwayGoals;

    int curH = ((widget.match['goals']?['home'] as num?) ?? 0).toInt();
    int curA = ((widget.match['goals']?['away'] as num?) ?? 0).toInt();

    if (kLiveStatuses.contains(status)) {
      final remRatio =
          ((90 - elapsed).clamp(5, 90)) / 90.0;

      calcHomeLambda =
          (expHomeGoals * remRatio).clamp(0.0, 6.0).toDouble();

      calcAwayLambda =
          (expAwayGoals * remRatio).clamp(0.0, 6.0).toDouble();

      final probMoreGoal =
          (1 - exp(-(calcHomeLambda + calcAwayLambda))) * 100;

      liveInsight =
          '🔴 مباشر (دقيقة $elapsed): احتمال تسجيل هدف إضافي '
          '${probMoreGoal.toStringAsFixed(0)}%';
    } else {
      curH = 0;
      curA = 0;

      liveInsight =
          'التوقع مبني على معدلات الأهداف المتاحة من آخر 10 مباريات.';
    }

    final grid = computeGridProbs(
      calcHomeLambda.toDouble(),
      calcAwayLambda.toDouble(),
      curH: curH.round(),
      curA: curA.round(),
    );

    if (grid == null) {
      if (mounted) {
        setState(() {
          loadingDetails = false;
          analysisDataAvailable = false;
          trapAlert = 'تعذرت محاكاة المباراة.';
        });
      }
      return;
    }
    final calibrated = calibrateGoalMarkets(
      over15: grid.over15,
      over25: grid.over25,
      over35: grid.over35,
      over45: grid.over45,
      btts: grid.btts,
    );
    final calibrated1X2 = calibrate1X2(
  home: grid.home,
  draw: grid.draw,
  away: grid.away,
);
    // شبكة واحدة موحّدة: كل الاحتمالات من نفس التوزيع المُطبَّع.
    homeWinProb = calibrated1X2.home;
    drawProb = calibrated1X2.draw;
    awayWinProb = calibrated1X2.away;
    over15Prob = calibrated.over15;
    under15Prob = calibrated.under15;
    over25Prob = calibrated.over25;
    under25Prob = calibrated.under25;
    over35Prob = calibrated.over35;
    under35Prob = calibrated.under35;
    over45Prob = calibrated.over45;
    under45Prob = calibrated.under45;
    doubleChance1XProb = calibrated1X2.home + calibrated1X2.draw;
    doubleChanceX2Prob = calibrated1X2.draw + calibrated1X2.away;
    doubleChance12Prob = calibrated1X2.home + calibrated1X2.away;
    bttsProb = calibrated.btts;
    bestExactScore = grid.bestScore;
    if (savedLambdas != null) {
      // مباراة منتهية: النتيجة الدقيقة من التوقع المحفوظ وقت حفظه فقط، دون إعادة حسابها.
      bestExactScore = savedExact ?? 'غير متوفر';
    }

    final maxProb = max(
      homeWinProb,
      max(drawProb, awayWinProb),
    );

    confidenceScore = maxProb;

    final homeDisp = displayTeamName(homeName);
    final awayDisp = displayTeamName(awayName);

    safePick = homeWinProb >= drawProb &&
            homeWinProb >= awayWinProb
        ? 'أعلى احتمال: فوز $homeDisp'
        : drawProb >= homeWinProb &&
                drawProb >= awayWinProb
            ? 'أعلى احتمال: التعادل'
            : 'أعلى احتمال: فوز $awayDisp';

    // نفس منطق safePick تماماً، ويُحفظ مع السجل لقياس دقة الاختيار المعروض.
    pickSide = homeWinProb >= drawProb && homeWinProb >= awayWinProb
        ? 'home'
        : (drawProb >= homeWinProb && drawProb >= awayWinProb
            ? 'draw'
            : 'away');

    valuePick = 'غير متاح: لا تتوفر احتمالات السوق';

    // لا نخلط احتمالات السوق مع احتمالات النموذج.
    // المقارنة متاحة فقط عند توفر الاحتمالات الثلاثة.
    if (marketH > 0 && marketD > 0 && marketA > 0) {
      final marketTotal = marketH + marketD + marketA;

      if (marketTotal > 0) {
        final normalizedH = marketH / marketTotal * 100;
        final normalizedD = marketD / marketTotal * 100;
        final normalizedA = marketA / marketTotal * 100;

        final edges = <String, double>{
          'فوز $homeDisp': homeWinProb - normalizedH,
          'التعادل': drawProb - normalizedD,
          'فوز $awayDisp': awayWinProb - normalizedA,
        };

        final bestEdge = edges.entries.reduce(
          (a, b) => a.value >= b.value ? a : b,
        );

        valuePick = bestEdge.value >= 5
            ? 'قيمة: ${bestEdge.key} '
                '(+${bestEdge.value.toStringAsFixed(1)}% عن السوق)'
            : 'لا توجد قيمة واضحة مقارنة بالسوق';

        if ((normalizedH - homeWinProb).abs() > 18 ||
            (normalizedD - drawProb).abs() > 18 ||
            (normalizedA - awayWinProb).abs() > 18) {
          trapAlert =
              '⚠️ يوجد اختلاف بين احتمالات النموذج واحتمالات السوق.';
        }
      }
    }

    // نحفظ التوقع قبل بداية المباراة فقط (NS)، بقراءة صارمة تحت القفل.
    // إذا كان السجل تالفاً لا نكتب فوقه.
    await withStoreLock(() async {
      final prefs = await SharedPreferences.getInstance();

      final hist = readStoredStrict(
        prefs.getString('saved_history'),
        <dynamic>[],
        (v) => v is List,
      );

      if (status == 'NS' &&
          hist is List &&
          !hist.any(
            (item) => item is Map && item['id']?.toString() == fixtureId.toString(),
          )) {
        hist.add({
          'id': fixtureId.toString(),
          'match': '$homeName vs $awayName',
          'predHome': expHomeGoals,
          'predAway': expAwayGoals,
          'pickSide': pickSide,
          'predictedExactScore': bestExactScore,
          'predictedOver25Prob': calibrated.over25,
          'predictedAt': DateTime.now().toUtc().toIso8601String(),
          'kickoff': widget.match['fixture']?['date']?.toString() ?? '',
          'learned': false,
          'actual': 'قيد الانتظار',
          'engineVersion': kEngineVersion,
          'weightsSnapshot': {
            'homeAtt': homeAttack,
            'homeDef': homeDefense,
            'awayAtt': awayAttack,
            'awayDef': awayDefense,
          },
          'weightsApplied': kUseLearnedWeights,
        });

        await prefs.setString(
          'saved_history',
          json.encode(hist),
        );
      }
    });

    if (!mounted) return;

    setState(() {
      loadingDetails = false;
    });

    if (widget.geminiApiKey.trim().isNotEmpty) {
      _generateAiAnalysis();
    }
  }

  Future<void> _generateAiAnalysis() async {
    if (!analysisDataAvailable || !mounted) return;

    setState(() => loadingAi = true);

    final home = widget.match['teams']['home']['name'];
    final away = widget.match['teams']['away']['name'];

    final injText = injuries.isEmpty
        ? 'لا توجد بيانات إصابات متاحة.'
        : injuries.map((i) {
            return '${i['player']?['name']} '
                '(${i['team']?['name']})';
          }).join('، ');

    final prompt =
        'أنت محلل رياضي. حلل مباراة $home ضد $away بالعربية. '
        'الأهداف المتوقعة $home '
        '(${expHomeGoals.toStringAsFixed(2)}) - $away '
        '(${expAwayGoals.toStringAsFixed(2)}). '
        'النتيجة الأقرب $bestExactScore. '
        'احتمالات النموذج: '
        '${homeWinProb.toStringAsFixed(1)}% / '
        '${drawProb.toStringAsFixed(1)}% / '
        '${awayWinProb.toStringAsFixed(1)}%. '
        'الخيار الأعلى احتمالاً: $safePick. '
        'سلسلة النتائج: $homeForm / $awayForm. '
        'سجل الموسم: $recordsInfo. '
        'المواجهات المباشرة: $h2hInfo. '
        'الغيابات: $injText. '
        'لا تخترع معلومات غير متوفرة.';

    try {
      final key = widget.geminiApiKey.trim();

      final res = await geminiPost(key, prompt);

      final data = safeDecode(res.body, {});
      final Map<String, dynamic> dataMap =
          data is Map<String, dynamic> ? data : {};

      if (res.statusCode == 200) {
        final rawText =
            dataMap['candidates']?[0]?['content']?['parts']?[0]?['text']
                    ?.toString() ??
                'لم يصل رد من المحلل.';

        if (!mounted) return;

        setState(() {
          aiPunditAnalysis = rawText.replaceAll('**', '');
          loadingAi = false;
        });
      } else {
        if (!mounted) return;

        setState(() {
          aiPunditAnalysis =
              'خطأ (${res.statusCode}): '
              '${errorMessageFrom(dataMap, fallback: 'تعذر الحصول على رد من المحلل')}';
          loadingAi  =  false;
        });
      }
    } catch (e) {
      if (!mounted) return;

      setState(() {
        aiPunditAnalysis = 'فشل الاتصال: $e';
        loadingAi = false;
      });
    }
  }

  // ===== عناصر العرض =====

  // شريط احتمال أفقي مع النسبة المئوية. القيمة تُقيَّد بين 0 و100.
  Widget _probBar(String title, double val, Color color) {
    final double pct = val.isFinite ? val.clamp(0.0, 100.0).toDouble() : 0.0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              Text(
                '${pct.toStringAsFixed(1)}%',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: color,
                  fontSize: 13,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: pct / 100,
              minHeight: 8,
              backgroundColor: Colors.white10,
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ),
        ],
      ),
    );
  }

  // صف خط أهداف واحد: أكثر من الخط وأقل منه.
  Widget _lineRow(String line, double over, double under) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'خط $line هدف',
            style: const TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 12,
              color: Colors.white70,
            ),
          ),
          _probBar('أكثر من $line', over, kUiPurple),
          _probBar('أقل من $line', under, kUiSky),
        ],
      ),
    );
  }

  // بطاقة اختيار (الآمن أو القيمة) بلون مميز.
  Widget _pickTile({
    required String title,
    required String body,
    required Color color,
    required String footnote,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withOpacity(0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.bold,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            body,
            style: const TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 13,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            footnote,
            style: const TextStyle(color: Colors.white60, fontSize: 10),
          ),
        ],
      ),
    );
  }

  // سطر معلومة: عنوان على اليمين وقيمة على اليسار. القيمة غير المتوفرة تظهر باهتة.
  Widget _infoRow(String label, String value) {
    final bool missing = value.contains('غير متاح');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(fontSize: 12, color: Colors.white70),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: missing ? Colors.white38 : Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _bullet(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text(
        '• $text',
        style: const TextStyle(
          fontSize: 12,
          color: Colors.white70,
          height: 1.4,
        ),
      ),
    );
  }

  Widget _sectionTitle(String text) {
    return Text(
      text,
      style: const TextStyle(
        fontWeight: FontWeight.bold,
        fontSize: 14,
        color: kUiPurple,
      ),
    );
  }

  Widget _alertBanner(String text) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: kUiRed.withOpacity(0.15),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: kUiRed),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: kUiRed,
          fontWeight: FontWeight.bold,
          fontSize: 12,
        ),
      ),
    );
  }

  // رأس المباراة: الدوري والحالة، والفريقان مع الشعارات، وموعد المباراة.
  Widget _heroCard({
    required String home,
    required String away,
    required dynamic homeLogo,
    required dynamic awayLogo,
    required String league,
    required String time,
    required String statusShort,
  }) {
    return GlassCard(
      tint: kUiPurple,
      borderColor: kUiPurple.withOpacity(0.45),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '🏆 $league',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: kUiSky,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              uiStatusPill(statusShort),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(child: _heroTeam(home, homeLogo)),
              Column(
                children: [
                  Text(
                    '🕒 $time',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'موعد المباراة',
                    style: TextStyle(fontSize: 10, color: Colors.white54),
                  ),
                ],
              ),
              Expanded(child: _heroTeam(away, awayLogo)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _heroTeam(String name, dynamic logo) {
    return Column(
      children: [
        uiCrest(logo, 52),
        const SizedBox(height: 8),
        Text(
          name,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 14,
          ),
        ),
      ],
    );
  }

  // يظهر عند غياب بيانات كافية: لا توقعات رقمية، مع سبب واضح.
  Widget _unavailableCard() {
    return GlassCard(
      borderColor: Colors.amber.withOpacity(0.5),
      child: Column(
        children: [
          const Icon(Icons.info_outline, color: Colors.amber, size: 36),
          const SizedBox(height: 8),
          const Text(
            'التوقعات الرقمية غير متاحة لهذه المباراة',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Text(
            trapAlert.isNotEmpty
                ? trapAlert
                : 'لن يتم عرض توقعات رقمية دون بيانات حقيقية كافية.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70, fontSize: 13),
          ),
        ],
      ),
    );
  }

  // أقسام التوقعات الرقمية: الاختيار الآمن والقيمة، ثم الأسواق بأشرطة أفقية.
  List<Widget> _predictionSections(String home, String away) {
    return [
      if (trapAlert.isNotEmpty) _alertBanner(trapAlert),
      IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _pickTile(
                title: '✅ الخيار الآمن',
                body: safePick,
                color: kUiPurple,
                footnote:
                    'احتمال النموذج ${confidenceScore.toStringAsFixed(1)}%',
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _pickTile(
                title: '💎 خيار القيمة',
                body: valuePick,
                color: Colors.amber,
                footnote: 'مقارنة باحتمالات السوق عند توفرها',
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 10),
      GlassCard(
        tint: kUiPurple,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: _sectionTitle('📊 الاحتمالات (توزيع بواسون)'),
                ),
                uiPill(
                  'أعلى احتمال ${confidenceScore.toStringAsFixed(0)}%',
                  kUiPurple,
                ),
              ],
            ),
            const SizedBox(height: 10),
            _probBar('فوز $home', homeWinProb, kUiPurple),
            _probBar('التعادل', drawProb, Colors.amber),
            _probBar('فوز $away', awayWinProb, kUiSky),
            const Divider(height: 22),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'النتيجة الأقرب',
                  style: TextStyle(fontSize: 12, color: Colors.white70),
                ),
                Text(
                  bestExactScore,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'الأهداف المتوقعة',
                  style: TextStyle(fontSize: 12, color: Colors.white70),
                ),
                Text(
                  '${expHomeGoals.toStringAsFixed(2)} - '
                  '${expAwayGoals.toStringAsFixed(2)}',
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      GlassCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _sectionTitle('⚽ خطوط الأهداف'),
            const SizedBox(height: 6),
            _lineRow('1.5', over15Prob, under15Prob),
            _lineRow('2.5', over25Prob, under25Prob),
            _lineRow('3.5', over35Prob, under35Prob),
            _lineRow('4.5', over45Prob, under45Prob),
          ],
        ),
      ),
      GlassCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _sectionTitle('🔀 الفرصة المزدوجة و BTTS'),
            const SizedBox(height: 6),
            _probBar(
              '1X — فوز المضيف أو التعادل',
              doubleChance1XProb,
              kUiPurple,
            ),
            _probBar(
              'X2 — التعادل أو فوز الضيف',
              doubleChanceX2Prob,
              kUiSky,
            ),
            _probBar(
              '12 — فوز أحد الفريقين',
              doubleChance12Prob,
              Colors.amber,
            ),
            const Divider(height: 22),
            _probBar('كلا الفريقين يسجّل', bttsProb, kUiSky),
            const SizedBox(height: 6),
            Text(
              liveInsight,
              style: const TextStyle(fontSize: 12, color: Colors.white70),
            ),
          ],
        ),
      ),
    ];
  }

  // العينات ومصادر البيانات: أرقام واضحة، والمفقود يُعلَن صراحة.
  Widget _dataCard() {
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle('🧪 العينات ومصادر البيانات'),
          const SizedBox(height: 8),
          _infoRow(
            'مباريات المضيف المستخدمة',
            homeGoalSample > 0 ? '$homeGoalSample' : 'غير متاح من المصدر',
          ),
          _infoRow(
            'مباريات الضيف المستخدمة',
            awayGoalSample > 0 ? '$awayGoalSample' : 'غير متاح من المصدر',
          ),
          _infoRow('الحد الأدنى للعينة', '$_minGoalSample مباريات لكل فريق'),
          _infoRow(
            'المواجهات المباشرة',
            h2hInfo.isNotEmpty ? h2hInfo : 'غير متاح من المصدر',
          ),
          const Divider(height: 20),
          const Text(
            'مصادر البيانات',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 12,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 6),
          _bullet('المباريات والإحصائيات: ESPN عبر الخادم الوسيط'),
          _bullet('معدلات الأهداف: آخر 10 مباريات لكل فريق'),
          const Divider(height: 16),
_infoRow('حالة ESPN Elo', eloStatus),
_infoRow(
  'تقييم الفريقين',
  eloHomeRating != null && eloAwayRating != null
      ? '${eloHomeRating!.toStringAsFixed(2)} / ${eloAwayRating!.toStringAsFixed(2)}'
      : 'غير متاح',
),
_infoRow(
  'الأهداف قبل Elo',
  eloBeforeHome != null && eloBeforeAway != null
      ? '${eloBeforeHome!.toStringAsFixed(2)} / ${eloBeforeAway!.toStringAsFixed(2)}'
      : 'غير متاح',
),
_infoRow(
  'الأهداف بعد Elo',
  eloAvailable
      ? '${expHomeGoals.toStringAsFixed(2)} / ${expAwayGoals.toStringAsFixed(2)}'
      : 'لم يُطبّق',
),
          _bullet('احتمالات السوق: تُعرض فقط عند توفرها في بيانات الخادم'),
        ],
      ),
    );
  }

  Widget _espnCard() {
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle('📈 إحصائيات المباراة من ESPN'),
          const SizedBox(height: 8),
          _statLine('الركنيات', _espnStatPair('corners')),
          _statLine('البطاقات الصفراء', _espnStatPair('yellowCards')),
          _statLine('البطاقات الحمراء', _espnStatPair('redCards')),
        ],
      ),
    );
  }

  Widget _injuriesCard() {
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle('🏥 الإصابات والغيابات (${injuries.length})'),
          const SizedBox(height: 8),
          if (injuries.isEmpty)
            Text(
              injuriesDataAvailable
                  ? 'لا توجد إصابات مسجلة في المصدر.'
                  : 'بيانات الإصابات غير متاحة من المصدر.',
              style: const TextStyle(color: Colors.white54, fontSize: 12),
            ),
          ...injuries.map((i) => _injuryLine(i)),
        ],
      ),
    );
  }

  Widget _injuryLine(dynamic i) {
    final player = i['player']?['name'] ?? 'لاعب غير محدد';
    final team = i['team']?['name'] == null
        ? 'فريق غير محدد'
        : displayTeamName(i['team']['name']);
    final status = i['status'] == null ? '' : ' — ${i['status']}';
    final details = i['details'] == null ? '' : ' — ${i['details']}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Text(
        '• $player ($team)$status$details',
        style: const TextStyle(fontSize: 13),
      ),
    );
  }

  Widget _aiCard() {
    return GlassCard(
      borderColor: kUiPurple.withOpacity(0.4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle('🎙️ تقرير المحلل الرياضي (Gemini AI)'),
          const SizedBox(height: 10),
          if (widget.geminiApiKey.isEmpty)
            const Text(
              'أضف مفتاح Gemini AI من الإعدادات لتفعيل التحليل الذكي.',
              style: TextStyle(color: Colors.grey),
            )
          else if (loadingAi)
            const Center(
              child: CircularProgressIndicator(color: kUiPurple),
            )
          else
            Text(
              aiPunditAnalysis.isEmpty
                  ? 'لم يبدأ التحليل بعد.'
                  : aiPunditAnalysis,
              style: const TextStyle(height: 1.6),
            ),
        ],
      ),
    );
  }

  // الأداء الأخير وسجل الموسم، إن توفرت البيانات من المصدر.
  Widget _formCard() {
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle('📋 الأداء الأخير'),
          const SizedBox(height: 10),
          Wrap(
            spacing: 12,
            runSpacing: 6,
            children: [
              _formBadges('المضيف', homeForm),
              _formBadges('الضيف', awayForm),
            ],
          ),
          if (recordsInfo.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              recordsInfo,
              style: const TextStyle(
                color: kUiSky,
                fontSize: 11,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ],
      ),
    );
  }

  // شارات الأداء الأخير: ف = فوز، خ = خسارة، ت = تعادل.
  Widget _formBadges(String label, String formStr) {
    if (formStr.isEmpty) {
      return const SizedBox.shrink();
    }

    final parts = (formStr.contains('-')
            ? formStr.split('-')
            : formStr.split(''))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '$label: ',
          style: const TextStyle(
            fontSize: 11,
            color: Colors.grey,
          ),
        ),
        ...parts.map((r) {
          final c = r == 'W'
              ? kUiSuccess
              : (r == 'L' ? kUiRed : Colors.amber);

          return Container(
            margin: const EdgeInsets.symmetric(horizontal: 2),
            width: 18,
            height: 18,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: c.withOpacity(0.2),
              shape: BoxShape.circle,
              border: Border.all(color: c, width: 1),
            ),
            child: Text(
              r == 'W' ? 'ف' : (r == 'L' ? 'خ' : 'ت'),
              style: TextStyle(
                fontSize: 9,
                fontWeight: FontWeight.bold,
                color: c,
              ),
            ),
          );
        }),
      ],
    );
  }

  // يعرض قيمة الإحصائية كما وردت من ESPN فقط.
  // إذا كانت أي قيمة ناقصة (null) نعرض "غير متاح من المصدر" ولا نحوّلها إلى صفر.
  String _espnStatPair(String key) {
    const unavailable = 'غير متاح من المصدر';

    if (!matchStatsAvailable) return unavailable;

    final home = matchStats['home'];
    final away = matchStats['away'];

    if (home is! Map || away is! Map) return unavailable;

    final homeValue = home[key];
    final awayValue = away[key];

    if (homeValue == null || awayValue == null) return unavailable;

    return '$homeValue - $awayValue';
  }

  Widget _statLine(String label, String value) {
    return _infoRow(label, value);
  }

  @override
  Widget build(BuildContext context) {
    final homeRaw = widget.match['teams']?['home']?['name'];
    final awayRaw = widget.match['teams']?['away']?['name'];
    final home = displayTeamName(homeRaw);
    final away = displayTeamName(awayRaw);
    final parsedKick = tryParseSyria(widget.match['fixture']?['date']);
    final syTime = parsedKick == null ? '--:--' : formatTimeAr(parsedKick);
    final league = displayLeagueName(widget.match['league']?['name']);
    final statusShort =
        widget.match['fixture']?['status']?['short']?.toString() ?? '';
    final homeLogo = widget.match['teams']?['home']?['logo'];
    final awayLogo = widget.match['teams']?['away']?['logo'];

    return Scaffold(
      appBar: AppBar(
        title: Text(
          '$home 🆚 $away',
          style: const TextStyle(fontSize: 15),
        ),
        backgroundColor: const Color(0xFF0B1222),
        actions: [
          IconButton(
            icon: const Icon(Icons.copy, color: kUiPurple),
            tooltip: 'نسخ ملخص التحليل',
            onPressed: analysisDataAvailable
                ? () {
                    final summary = '⚽ $home 🆚 $away ($syTime)\n'
                        '✅ الخيار الآمن: $safePick\n'
                        '💎 خيار القيمة: $valuePick\n'
                        '🎯 النتيجة الأقرب: $bestExactScore\n'
                        '📊 أعلى احتمال: '
                        '${confidenceScore.toStringAsFixed(0)}%';

                    Clipboard.setData(ClipboardData(text: summary));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('تم نسخ ملخص التحليل ✅'),
                        backgroundColor: kUiSuccess,
                      ),
                    );
                  }
                : null,
          ),
        ],
      ),
      body: loadingDetails
          ? const Center(
              child: CircularProgressIndicator(color: kUiPurple),
            )
          : SingleChildScrollView(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _heroCard(
                    home: home,
                    away: away,
                    homeLogo: homeLogo,
                    awayLogo: awayLogo,
                    league: league,
                    time: syTime,
                    statusShort: statusShort,
                  ),
                  if (homeForm.isNotEmpty ||
                      awayForm.isNotEmpty ||
                      recordsInfo.isNotEmpty)
                    _formCard(),
                  if (!analysisDataAvailable) _unavailableCard(),
                  if (analysisDataAvailable)
                    ..._predictionSections(home, away),
                  _dataCard(),
                  _espnCard(),
                  _injuriesCard(),
                  if (analysisDataAvailable) _aiCard(),
                  const SizedBox(height: 8),
                ],
              ),
            ),
    );
  }
}

// ===== شاشة سجل الدقة والتعلم =====

// صف واحد في السجل بعد التحويل للعرض. كل القيم مشتقة من السجل المحفوظ نفسه.
class _PredRow {
  const _PredRow({
    required this.id,
    required this.homeName,
    required this.awayName,
    required this.pickSide,
    required this.actualSide,
    required this.actualText,
    required this.actualTotal,
    required this.exactPredicted,
    required this.overPredicted,
    required this.directionHit,
    required this.exactHit,
    required this.goalLineHit,
    required this.learned,
    required this.predictedAt,
    required this.settledAt,
    required this.kickoff,
  });

  final String id;
  final String homeName;
  final String awayName;
  final String? pickSide;
  final String? actualSide;
  final String? actualText;
  final int? actualTotal;
  final String? exactPredicted;
  final bool? overPredicted;
  final bool? directionHit;
  final bool? exactHit;
  final bool? goalLineHit;
  final bool learned;
  final DateTime? predictedAt;
  final DateTime? settledAt;
  final DateTime? kickoff;
}

// أرقام الإحصاء. دقة الاتجاه ودقة النتيجة الدقيقة ودقة الخط تُحسب كل واحدة منفصلة.
class _HistoryStats {
  const _HistoryStats({
    required this.total,
    required this.pending,
    required this.correct,
    required this.wrong,
    required this.notComparable,
    required this.exactEvaluated,
    required this.exactHits,
    required this.goalEvaluated,
    required this.goalHits,
  });

  final int total;
  final int pending;
  final int correct;
  final int wrong;
  final int notComparable;
  final int exactEvaluated;
  final int exactHits;
  final int goalEvaluated;
  final int goalHits;

  int get evaluated => correct + wrong;

  double get directionAccuracy =>
      evaluated == 0 ? 0.0 : correct / evaluated * 100;

  double get exactAccuracy =>
      exactEvaluated == 0 ? 0.0 : exactHits / exactEvaluated * 100;

  double get goalAccuracy =>
      goalEvaluated == 0 ? 0.0 : goalHits / goalEvaluated * 100;
}

DateTime? _parseIsoUtc(dynamic v) {
  if (v is! String || v.trim().isEmpty) return null;
  try {
    return DateTime.parse(v.trim()).toUtc();
  } catch (_) {
    return null;
  }
}

// تاريخ ووقت بتوقيت دمشق للعرض، أو نص فارغ إن لم تتوفر البيانات.
String _fmtSyria(DateTime? utc) {
  if (utc == null) return '';
  final t = utc.add(const Duration(hours: 3));
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.year}/${two(t.month)}/${two(t.day)} · ${formatTimeAr(t)}';
}

String? _actualSideOf(int? h, int? a) {
  if (h == null || a == null) return null;
  if (h > a) return 'home';
  if (h < a) return 'away';
  return 'draw';
}

String _sideLabel(String? side, String home, String away) {
  if (side == 'home') return 'فوز $home';
  if (side == 'away') return 'فوز $away';
  if (side == 'draw') return 'التعادل';
  return '—';
}

String _fraction(int hits, int total) {
  return total == 0 ? 'لا بيانات' : '$hits/$total';
}

// يحوّل سجلاً محفوظاً إلى صف عرض. السجل القديم بلا حقول جديدة يبقى صالحاً للعرض.
_PredRow _rowFrom(Map item) {
  final matchRaw = item['match']?.toString() ?? '';
  final parts = matchRaw.split(' vs ');
  final homeRaw = parts.length == 2 ? parts[0] : matchRaw;
  final awayRaw = parts.length == 2 ? parts[1] : '';

  final pickRaw = item['pickSide'];
  final String? pick = (pickRaw == 'home' ||
          pickRaw == 'draw' ||
          pickRaw == 'away')
      ? pickRaw as String
      : null;

  final learned = item['learned'] == true;
  final actual = parseActualScore(item['actual']);
  final int? actualH = actual == null ? null : actual[0];
  final int? actualA = actual == null ? null : actual[1];

  // التوقع المحفوظ وقت الحفظ فقط، ولا يُعاد حسابه من المحرك الحالي.
  // السجل القديم بلا هذه الحقول يحصل على null فيُعرض "غير متوفر".
  final String? exact = storedExactScoreText(item['predictedExactScore']);
  final double? overProb = validNonNegative(item['predictedOver25Prob']);
  final bool? over = overProb == null ? null : overProb >= 50;

  final actualSide = _actualSideOf(actualH, actualA);
  final String? actualText =
      (actualH != null && actualA != null) ? '$actualH - $actualA' : null;
  final int? actualTotal =
      (actualH != null && actualA != null) ? actualH + actualA : null;

  final bool? directionHit = (learned && pick != null && actualSide != null)
      ? pick == actualSide
      : null;
  final bool? exactHit = (learned && exact != null && actualText != null)
      ? exact == actualText
      : null;
  final bool? goalLineHit = (learned && over != null && actualTotal != null)
      ? over == (actualTotal > 2)
      : null;

  return _PredRow(
    id: item['id']?.toString() ?? '',
    homeName: displayTeamName(homeRaw),
    awayName: displayTeamName(awayRaw),
    pickSide: pick,
    actualSide: actualSide,
    actualText: actualText,
    actualTotal: actualTotal,
    exactPredicted: exact,
    overPredicted: over,
    directionHit: directionHit,
    exactHit: exactHit,
    goalLineHit: goalLineHit,
    learned: learned,
    predictedAt: _parseIsoUtc(item['predictedAt']),
    settledAt: _parseIsoUtc(item['settledAt']),
    kickoff: _parseIsoUtc(item['kickoff']),
  );
}

// يحسب الإحصاءات. المعرّف المكرر يُحسب مرة واحدة فقط.
_HistoryStats _statsOf(List<_PredRow> rows) {
  final seen = <String>{};
  var total = 0;
  var pending = 0;
  var correct = 0;
  var wrong = 0;
  var notComparable = 0;
  var exactEval = 0;
  var exactHits = 0;
  var goalEval = 0;
  var goalHits = 0;

  for (final r in rows) {
    if (r.id.isNotEmpty && !seen.add(r.id)) continue;
    total++;

    if (!r.learned) {
      pending++;
      continue;
    }

    if (r.directionHit == true) {
      correct++;
    } else if (r.directionHit == false) {
      wrong++;
    } else {
      notComparable++;
    }

    if (r.exactHit != null) {
      exactEval++;
      if (r.exactHit == true) exactHits++;
    }

    if (r.goalLineHit != null) {
      goalEval++;
      if (r.goalLineHit == true) goalHits++;
    }
  }

  return _HistoryStats(
    total: total,
    pending: pending,
    correct: correct,
    wrong: wrong,
    notComparable: notComparable,
    exactEvaluated: exactEval,
    exactHits: exactHits,
    goalEvaluated: goalEval,
    goalHits: goalHits,
  );
}

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({
    super.key,
    required this.revision,
    required this.initialHistory,
    required this.initialWeights,
    this.onRefresh,
  });

  // يتغيّر عند كل تحديث للتخزين، فتُعاد قراءة السجل فوراً دون إغلاق الشاشة.
  final ValueListenable<int> revision;
  final List<dynamic> initialHistory;
  final Map<String, dynamic> initialWeights;

  // تحديث يدوي: يسوّي النتائج المعلّقة ثم يعيد القراءة.
  final Future<void> Function()? onRefresh;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  late List<dynamic> _history;
  late Map<String, dynamic> _weights;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    _history = List<dynamic>.from(widget.initialHistory);
    _weights = Map<String, dynamic>.from(widget.initialWeights);
    widget.revision.addListener(_onRevisionChanged);
    _loadFromStorage();
  }

  @override
  void didUpdateWidget(covariant HistoryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision) {
      oldWidget.revision.removeListener(_onRevisionChanged);
      widget.revision.addListener(_onRevisionChanged);
    }
  }

  @override
  void dispose() {
    widget.revision.removeListener(_onRevisionChanged);
    super.dispose();
  }

  void _onRevisionChanged() {
    _loadFromStorage();
  }

  // يقرأ السجل والأوزان من التخزين. القراءة التالفة لا تستبدل ما هو معروض.
  Future<void> _loadFromStorage() async {
    try {
      final p = await SharedPreferences.getInstance();
      final hist = readStoredStrict(
        p.getString('saved_history'),
        <dynamic>[],
        (v) => v is List,
      );
      final weights = readStoredStrict(
        p.getString('team_weights_v4'),
        <String, dynamic>{},
        (v) => v is Map,
      );
      if (!mounted) return;

      setState(() {
        if (hist is List) _history = List<dynamic>.from(hist);
        if (weights is Map) {
          _weights = Map<String, dynamic>.from(weights);
        }
      });
    } catch (_) {
      // تعذر القراءة: نبقي آخر بيانات معروضة.
    }
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);

    try {
      final cb = widget.onRefresh;
      if (cb != null) await cb();
    } catch (_) {
      // فشل التسوية لا يمنع عرض السجل المحفوظ.
    }

    await _loadFromStorage();
    if (mounted) setState(() => _refreshing = false);
  }

  @override
  Widget build(BuildContext context) {
    final rows = _history
        .whereType<Map>()
        .map(_rowFrom)
        .toList()
        .reversed
        .toList();
    final stats = _statsOf(rows);

    return Scaffold(
      backgroundColor: kUiBg,
      appBar: AppBar(
        title: const Text(
          'سجل الدقة والتعلم 📊',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
        ),
        backgroundColor: const Color(0xFF1B1038),
        actions: [
          IconButton(
            tooltip: 'تحديث النتائج',
            onPressed: _refreshing ? null : _refresh,
            icon: _refreshing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: kUiPurpleSoft,
                    ),
                  )
                : const Icon(Icons.sync, color: kUiPurpleSoft),
          ),
        ],
      ),
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [kUiPurpleDeep, kUiBg],
          ),
        ),
        child: RefreshIndicator(
          color: kUiPurple,
          onRefresh: _refresh,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
            children: [
              _statsHeader(stats),
              _accuracyBars(stats),
              _weightsStrip(),
              if (rows.isEmpty)
                GlassCard(
                  child: const Center(
                    child: Padding(
                      padding: EdgeInsets.all(12),
                      child: Text(
                        'لا توجد توقعات محفوظة بعد.',
                        style: TextStyle(color: Colors.white60),
                      ),
                    ),
                  ),
                ),
              ...rows.map(_predCard),
            ],
          ),
        ),
      ),
    );
  }

  // الرأس: دقة الاتجاه الكبيرة، والصحيحة والخاطئة والمعلّقة.
  Widget _statsHeader(_HistoryStats s) {
    return GlassCard(
      tint: kUiPurple,
      borderColor: kUiPurple.withOpacity(0.5),
      child: Column(
        children: [
          const Text(
            'دقة اتجاه النتيجة',
            style: TextStyle(
              fontSize: 12,
              color: kUiPurpleSoft,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '${s.directionAccuracy.toStringAsFixed(1)}%',
            style: const TextStyle(
              fontSize: 34,
              fontWeight: FontWeight.w900,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'من ${s.evaluated} مباراة مُقيّمة (فوز / تعادل / خسارة)',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 11, color: Colors.white60),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(child: _statTile('صحيحة', '${s.correct}', kUiSuccess)),
              const SizedBox(width: 8),
              Expanded(child: _statTile('خاطئة', '${s.wrong}', kUiRed)),
              const SizedBox(width: 8),
              Expanded(child: _statTile('معلّقة', '${s.pending}', Colors.amber)),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'غير قابلة للمقارنة: ${s.notComparable} · '
            'إجمالي السجلات: ${s.total}',
            style: const TextStyle(fontSize: 11, color: Colors.white54),
          ),
        ],
      ),
    );
  }

  Widget _statTile(String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withOpacity(0.45)),
      ),
      child: Column(
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: const TextStyle(fontSize: 11, color: Colors.white70),
          ),
        ],
      ),
    );
  }

  // الدقة بشكل منفصل: الاتجاه، ثم النتيجة الدقيقة، ثم عدد الأهداف.
  Widget _accuracyBars(_HistoryStats s) {
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'الدقة بشكل منفصل',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.bold,
              color: kUiPurpleSoft,
            ),
          ),
          const SizedBox(height: 12),
          _accuracyLine(
            'اتجاه النتيجة (فوز / تعادل / خسارة)',
            s.directionAccuracy,
            _fraction(s.correct, s.evaluated),
          ),
          _accuracyLine(
            'النتيجة الدقيقة',
            s.exactAccuracy,
            _fraction(s.exactHits, s.exactEvaluated),
          ),
          _accuracyLine(
            'عدد الأهداف (خط 2.5)',
            s.goalAccuracy,
            _fraction(s.goalHits, s.goalEvaluated),
          ),
          const Text(
            'النتيجة الدقيقة وعدد الأهداف تُقرآن من التوقع المحفوظ وقت حفظه. '
            'التوقعات القديمة بلا هذه الحقول لا تدخل في هذين المقياسين.',
            style: TextStyle(fontSize: 10, color: Colors.white38, height: 1.4),
          ),
        ],
      ),
    );
  }

  Widget _accuracyLine(String label, double pct, String fraction) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(fontSize: 12, color: Colors.white70),
                ),
              ),
              Text(
                '${pct.toStringAsFixed(1)}%  ($fraction)',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: (pct / 100).clamp(0.0, 1.0).toDouble(),
              minHeight: 8,
              backgroundColor: Colors.white10,
              valueColor: const AlwaysStoppedAnimation<Color>(kUiPurple),
            ),
          ),
        ],
      ),
    );
  }

  // أوزان الفرق المخزّنة. التوقعات الجديدة لا تستخدمها حالياً.
  Widget _weightsStrip() {
    final learned = _weights.values.where((t) => t is Map).toList();

    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'أوزان الفرق المخزّنة',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.bold,
              color: kUiPurpleSoft,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            kUseLearnedWeights
                ? 'الأوزان المخزّنة مفعّلة في التوقعات الجديدة.'
                : 'الوضع الحالي محايد: التوقعات الجديدة تستخدم القيمة 1.0 لكل فريق.',
            style: const TextStyle(
              fontSize: 10,
              color: Colors.white38,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 8),
          if (learned.isEmpty)
            const Text(
              'لا توجد أوزان مخزّنة بعد.',
              style: TextStyle(fontSize: 12, color: Colors.white54),
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: learned.map((t) => _weightChip(t as Map)).toList(),
            ),
        ],
      ),
    );
  }

  Widget _weightChip(Map team) {
    final att = ((weightOf(team, 'att') - 1.0) * 100).toStringAsFixed(0);
    final def = ((weightOf(team, 'def') - 1.0) * 100).toStringAsFixed(0);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: kUiPurple.withOpacity(0.4)),
      ),
      child: Text(
        '${displayTeamName(team['name'])}: هجوم $att% | دفاع $def%',
        style: const TextStyle(fontSize: 11, color: Colors.white),
      ),
    );
  }

  // بطاقة توقع: الفريقان، وحالة الاتجاه، ومقارنة التوقع بالفعلي، والتواريخ.
  Widget _predCard(_PredRow r) {
    final Color accent;
    final String badge;
    if (!r.learned) {
      accent = Colors.amber;
      badge = 'معلّقة';
    } else if (r.directionHit == null) {
      accent = Colors.white38;
      badge = 'غير مقيّمة';
    } else if (r.directionHit == true) {
      accent = kUiSuccess;
      badge = 'اتجاه صحيح';
    } else {
      accent = kUiRed;
      badge = 'اتجاه خاطئ';
    }

    final predictedWinner = r.pickSide == null
        ? 'غير متوفر'
        : _sideLabel(r.pickSide, r.homeName, r.awayName);
    final actualWinner = r.actualSide == null
        ? 'بانتظار النتيجة'
        : _sideLabel(r.actualSide, r.homeName, r.awayName);
    final predictedExact = r.exactPredicted ?? 'غير متوفر';
    final actualExact = r.actualText ?? 'بانتظار النتيجة';
    final predictedGoals = r.overPredicted == null
        ? 'غير متوفر'
        : (r.overPredicted! ? 'أكثر من 2.5' : 'أقل من 2.5');
    final actualGoals = r.actualTotal == null
        ? 'بانتظار النتيجة'
        : (r.actualTotal! > 2 ? 'أكثر من 2.5' : 'أقل من 2.5');

    final kick = _fmtSyria(r.kickoff);
    final predicted = _fmtSyria(r.predictedAt);
    final settled = _fmtSyria(r.settledAt);
    final dateLines = <String>[
      if (kick.isNotEmpty) 'موعد المباراة: $kick',
      if (predicted.isNotEmpty) 'تاريخ التوقع: $predicted',
      if (settled.isNotEmpty) 'تاريخ التسوية: $settled',
    ];

    return GlassCard(
      borderColor: accent.withOpacity(0.55),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${r.homeName}  ضد  ${r.awayName}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              uiPill(badge, accent),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: const [
              Expanded(flex: 3, child: SizedBox.shrink()),
              Expanded(
                flex: 3,
                child: Text(
                  'توقعك / النموذج',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 10, color: Colors.white54),
                ),
              ),
              Expanded(
                flex: 3,
                child: Text(
                  'الفعلي',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 10, color: Colors.white54),
                ),
              ),
              SizedBox(width: 24),
            ],
          ),
          const Divider(height: 12),
          _compareLine(
            'الفائز / التعادل',
            predictedWinner,
            actualWinner,
            r.directionHit,
          ),
          _compareLine(
            'النتيجة الدقيقة',
            predictedExact,
            actualExact,
            r.exactHit,
          ),
          _compareLine(
            'الأهداف (خط 2.5)',
            predictedGoals,
            actualGoals,
            r.goalLineHit,
          ),
          const SizedBox(height: 6),
          Text(
            dateLines.isEmpty
                ? 'التاريخ غير محفوظ في هذا السجل القديم'
                : dateLines.join('\n'),
            style: const TextStyle(
              fontSize: 10,
              color: Colors.white54,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  // سطر مقارنة: التوقع في عمود والفعلي في عمود، وأيقونة تبيّن الإصابة أو الخطأ.
  Widget _compareLine(String label, String predicted, String actual, bool? hit) {
    final IconData icon;
    final Color color;
    if (hit == null) {
      icon = Icons.remove_circle_outline;
      color = Colors.white38;
    } else if (hit) {
      icon = Icons.check_circle;
      color = kUiSuccess;
    } else {
      icon = Icons.cancel;
      color = kUiRed;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: Text(
              label,
              style: const TextStyle(fontSize: 11, color: Colors.white60),
            ),
          ),
          Expanded(
            flex: 3,
            child: Text(
              predicted,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          Expanded(
            flex: 3,
            child: Text(
              actual,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: kUiPurpleSoft,
              ),
            ),
          ),
          SizedBox(
            width: 24,
            child: Icon(icon, size: 18, color: color),
          ),
        ],
      ),
    );
  }
}
