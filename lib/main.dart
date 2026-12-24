import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart' as intl;
import 'package:shared_preferences/shared_preferences.dart';

const String apiBase = 'https://' 'football.shamsy1.workers.dev';
const String geminiBase = 'https://' 'football.shamsy1.workers.dev/ai';

Future<http.Response> cfGet(String path, String apiKey) async {
  return await http.get(
    Uri.parse('$apiBase$path'),
    headers: {'x-apisports-key': apiKey},
  );
}

void main() => runApp(const ProFootballApp());

class ProFootballApp extends StatelessWidget {
  const ProFootballApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'محلل المباريات الذكي',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0F172A),
        primaryColor: const Color(0xFF10B981),
        cardColor: const Color(0xFF1E293B),
      ),
      home: const Directionality(textDirection: TextDirection.rtl, child: HomeScreen()),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String footballApiKey = '', geminiApiKey = '', errorMessage = '';
  List<dynamic> allMatches = [], savedHistory = [];
  bool isLoading = false;
  int selectedTab = 0; // 0: اليوم, 1: غداً, 2: بعد غد, 3: المنتهية
  Map<String, double> teamAdjustments = {};

  @override
  void initState() {
    super.initState();
    _loadLocalData();
  }

  Future<void> _loadLocalData() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      footballApiKey = prefs.getString('football_api_key') ?? '';
      geminiApiKey = prefs.getString('gemini_api_key') ?? '';
      teamAdjustments = Map<String, double>.from(json.decode(prefs.getString('team_adjustments') ?? '{}'));
      savedHistory = json.decode(prefs.getString('saved_history') ?? '[]');
    });
    if (footballApiKey.isNotEmpty) fetchTodayMatches();
  }

  Future<void> fetchTodayMatches() async {
    if (footballApiKey.isEmpty) {
      setState(() => errorMessage = 'يرجى إدخال مفتاح المباريات من الإعدادات أولاً.');
      return;
    }
    setState(() { isLoading = true; errorMessage = ''; });

    try {
      final today = intl.DateFormat('yyyy-MM-dd').format(DateTime.now());
      final response = await cfGet('/fixtures?date=$today', footballApiKey);

      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        final fetched = (data['response'] ?? []) as List<dynamic>;
        await _selfLearn(fetched);
        setState(() { allMatches = fetched; isLoading = false; });
      } else {
        setState(() { errorMessage = 'فشل الاتصال (${response.statusCode})'; isLoading = false; });
      }
    } catch (e) {
      setState(() { errorMessage = 'خطأ في الاتصال: $e'; isLoading = false; });
    }
  }

  Future<void> _selfLearn(List<dynamic> fetchedMatches) async {
    final prefs = await SharedPreferences.getInstance();
    bool updated = false;
    for (var m in fetchedMatches) {
      if (m['fixture']['status']['short'] == 'FT') {
        final actualH = (m['goals']['home'] ?? 0).toDouble();
        final actualA = (m['goals']['away'] ?? 0).toDouble();
        final homeId = m['teams']['home']['id'].toString();
        final awayId = m['teams']['away']['id'].toString();
        final id = m['fixture']['id'].toString();

        final idx = savedHistory.indexWhere((h) => h['id'] == id && h['learned'] == false);
        if (idx != -1) {
          teamAdjustments[homeId] = ((teamAdjustments[homeId] ?? 1.0) + ((actualH - savedHistory[idx]['predHome']) * 0.05)).clamp(0.6, 1.5);
          teamAdjustments[awayId] = ((teamAdjustments[awayId] ?? 1.0) + ((actualA - savedHistory[idx]['predAway']) * 0.05)).clamp(0.6, 1.5);
          savedHistory[idx]['learned'] = true;
          savedHistory[idx]['actual'] = '${actualH.toInt()} - ${actualA.toInt()}';
          updated = true;
        }
      }
    }
    if (updated) {
      await prefs.setString('team_adjustments', json.encode(teamAdjustments));
      await prefs.setString('saved_history', json.encode(savedHistory));
    }
  }
  List<dynamic> get _filteredMatches {
    final now = DateTime.now();
    final todayDate = DateTime(now.year, now.month, now.day);
    final tomorrowDate = todayDate.add(const Duration(days: 1));
    final afterTomorrowDate = todayDate.add(const Duration(days: 2));

    return allMatches.where((m) {
      final status = m['fixture']['status']['short'];
      if (selectedTab == 3) return status == 'FT';

      if (status == 'FT') return false;
      final mTime = DateTime.parse(m['fixture']['date']).toLocal();
      final mDate = DateTime(mTime.year, mTime.month, mTime.day);

      if (selectedTab == 0) return mDate == todayDate;
      if (selectedTab == 1) return mDate == tomorrowDate;
      if (selectedTab == 2) return mDate == afterTomorrowDate;
      return false;
    }).toList();
  }

  String _countdown(String dateStr, String status, dynamic goals) {
    if (status == 'FT') return 'انتهت: ${goals['home']} - ${goals['away']}';
    if (['1H', '2H', 'HT', 'ET', 'P'].contains(status)) return 'مباشر: ${goals['home']} - ${goals['away']} 🔴';
    final diff = DateTime.parse(dateStr).toLocal().difference(DateTime.now());
    if (diff.isNegative) return 'جارية أو بدأت للتو';
    return 'متبقي: ${diff.inHours} س و ${diff.inMinutes % 60} د';
  }

  Widget _tabButton(String label, int index) {
    final isSelected = selectedTab == index;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => selectedTab = index),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          margin: const EdgeInsets.symmetric(horizontal: 3),
          decoration: BoxDecoration(
            color: isSelected ? const Color(0xFF10B981) : const Color(0xFF1E293B),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 13,
              color: isSelected ? Colors.black : Colors.white,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final displayed = _filteredMatches;
    return Scaffold(
      appBar: AppBar(
        title: const Text('محلل المباريات الذكي ⚽'),
        backgroundColor: const Color(0xFF1E293B),
        actions: [
          IconButton(icon: const Icon(Icons.bar_chart), tooltip: 'جدول التقييم', onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => Directionality(textDirection: TextDirection.rtl, child: HistoryScreen(history: savedHistory, adjustmentsCount: teamAdjustments.length))))),
          IconButton(icon: const Icon(Icons.refresh), onPressed: fetchTodayMatches),
          IconButton(icon: const Icon(Icons.settings), onPressed: () async {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => const Directionality(textDirection: TextDirection.rtl, child: SettingsScreen())));
            _loadLocalData();
          }),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 10, 8, 6),
            child: Row(
              children: [
                _tabButton('اليوم', 0),
                _tabButton('غداً', 1),
                _tabButton('بعد غد', 2),
                _tabButton('المنتهية', 3),
              ],
            ),
          ),
          Expanded(
            child: isLoading
                ? const Center(child: CircularProgressIndicator(color: Color(0xFF10B981)))
                : errorMessage.isNotEmpty
                    ? Center(child: Padding(padding: const EdgeInsets.all(20), child: Text(errorMessage, textAlign: TextAlign.center)))
                    : displayed.isEmpty
                        ? const Center(child: Text('لا توجد مباريات في هذا القسم حالياً.'))
                        : ListView.builder(
                            padding: const EdgeInsets.all(10),
                            itemCount: displayed.length,
                            itemBuilder: (context, index) {
                              final m = displayed[index];
                              final dateStr = m['fixture']['date'];
                              final localTime = intl.DateFormat('hh:mm a').format(DateTime.parse(dateStr).toLocal());
                              return Card(
                                margin: const EdgeInsets.symmetric(vertical: 6),
                                child: ListTile(
                                  title: Text('${m['teams']['home']['name']} 🆚 ${m['teams']['away']['name']}', style: const TextStyle(fontWeight: FontWeight.bold)),
                                  subtitle: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text('🏆 ${m['league']['name']}', style: const TextStyle(color: Colors.grey, fontSize: 12)),
                                      Row(
                                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                        children: [
                                          Text('🕒 $localTime', style: const TextStyle(color: Color(0xFF3B82F6))),
                                          Text(_countdown(dateStr, m['fixture']['status']['short'], m['goals']), style: const TextStyle(color: Color(0xFF10B981), fontWeight: FontWeight.bold)),
                                        ],
                                      ),
                                    ],
                                  ),
                                  trailing: const Icon(Icons.analytics_outlined, color: Color(0xFF10B981)),
                                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => Directionality(textDirection: TextDirection.rtl, child: MatchAnalysisScreen(match: m, footballApiKey: footballApiKey, geminiApiKey: geminiApiKey, teamAdjustments: teamAdjustments)))).then((_) => _loadLocalData()),
                                ),
                              );
                            },
                          ),
          ),
        ],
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
  final _footballCtrl = TextEditingController(), _geminiCtrl = TextEditingController();
  String footballStatus = '', geminiStatus = '';
  Color footballColor = Colors.grey, geminiColor = Colors.grey;
  bool testingFootball = false, testingGemini = false;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      setState(() {
        _footballCtrl.text = p.getString('football_api_key') ?? '';
        _geminiCtrl.text = p.getString('gemini_api_key') ?? '';
      });
    });
  }

  Future<void> _saveKeys() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('football_api_key', _footballCtrl.text.trim());
    await p.setString('gemini_api_key', _geminiCtrl.text.trim());
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم حفظ المفاتيح بنجاح ✅'), backgroundColor: Color(0xFF10B981)));
  }

  Future<void> _testFootball() async {
    final key = _footballCtrl.text.trim();
    if (key.isEmpty) return;
    setState(() { testingFootball = true; footballStatus = 'جاري الفحص...'; footballColor = Colors.amber; });
    try {
      final res = await cfGet('/status', key);
      final body = json.decode(res.body);
      if (res.statusCode == 200 && body['response']?['requests'] != null) {
        final req = body['response']['requests'];
        setState(() { footballStatus = 'شغال بنجاح ✅ (استهلكت ${req['current']} من ${req['limit_day']} طلب)'; footballColor = const Color(0xFF10B981); });
      } else {
        setState(() { footballStatus = 'المفتاح غير صحيح ❌'; footballColor = Colors.redAccent; });
      }
    } catch (_) {
      setState(() { footballStatus = 'تعذر الاتصال، تأكد من الإنترنت ❌'; footballColor = Colors.redAccent; });
    }
    setState(() => testingFootball = false);
  }

  Future<void> _testGemini() async {
    final key = _geminiCtrl.text.trim();
    if (key.isEmpty) return;
    setState(() { testingGemini = true; geminiStatus = 'جاري الفحص...'; geminiColor = Colors.amber; });
    try {
      final res = await http.post(Uri.parse('$geminiBase?key=$key'), headers: {'Content-Type': 'application/json'}, body: json.encode({'contents': [{'parts': [{'text': 'hi'}]}]}));
      if (res.statusCode == 200) {
        setState(() { geminiStatus = 'مفتاح المحلل الذكي شغال ✅'; geminiColor = const Color(0xFF10B981); });
      } else {
        setState(() { geminiStatus = 'غير صالح أو يحتاج VPN ❌'; geminiColor = Colors.redAccent; });
      }
    } catch (_) {
      setState(() { geminiStatus = 'فشل الاتصال ❌'; geminiColor = Colors.redAccent; });
    }
    setState(() => testingGemini = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('الإعدادات وفحص المفاتيح')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('1. مفتاح المباريات (API-Football)', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            TextField(controller: _footballCtrl, decoration: const InputDecoration(hintText: 'الصق المفتاح هنا', filled: true, fillColor: Color(0xFF1E293B))),
            const SizedBox(height: 8),
            ElevatedButton.icon(onPressed: testingFootball ? null : _testFootball, icon: const Icon(Icons.check_circle), label: const Text('فحص مفتاح المباريات')),
            if (footballStatus.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(footballStatus, style: TextStyle(color: footballColor, fontWeight: FontWeight.bold))),
            const Divider(height: 30),
            const Text('2. مفتاح المحلل الذكي (Gemini AI)', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            TextField(controller: _geminiCtrl, decoration: const InputDecoration(hintText: 'الصق مفتاح Gemini هنا', filled: true, fillColor: Color(0xFF1E293B))),
            const SizedBox(height: 8),
            ElevatedButton.icon(onPressed: testingGemini ? null : _testGemini, icon: const Icon(Icons.psychology), label: const Text('فحص مفتاح المحلل')),
            if (geminiStatus.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(geminiStatus, style: TextStyle(color: geminiColor, fontWeight: FontWeight.bold))),
            const SizedBox(height: 30),
            SizedBox(width: double.infinity, height: 48, child: ElevatedButton.icon(onPressed: _saveKeys, icon: const Icon(Icons.save), label: const Text('حفظ في الهاتف'), style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF10B981)))),
          ],
        ),
      ),
    );
  }
}

class MatchAnalysisScreen extends StatefulWidget {
  final dynamic match;
  final String footballApiKey, geminiApiKey;
  final Map<String, double> teamAdjustments;

  const MatchAnalysisScreen({super.key, required this.match, required this.footballApiKey, required this.geminiApiKey, required this.teamAdjustments});

  @override
  State<MatchAnalysisScreen> createState() => _MatchAnalysisScreenState();
}

class _MatchAnalysisScreenState extends State<MatchAnalysisScreen> {
  bool loadingDetails = true, loadingAi = false;
  List<dynamic> injuries = [];
  double homeWinProb = 0, drawProb = 0, awayWinProb = 0, over25Prob = 0, expectedCorners = 9.5, expHomeGoals = 1.3, expAwayGoals = 1.1;
  String aiPunditAnalysis = '';

  @override
  void initState() {
    super.initState();
    _analyzeMatch();
  }

  int _factorial(int n) => n <= 1 ? 1 : n * _factorial(n - 1);
  double _poisson(int k, double lambda) => (pow(lambda, k) * exp(-lambda)) / _factorial(k);
  Future<void> _analyzeMatch() async {
    final fixtureId = widget.match['fixture']['id'];
    final homeId = widget.match['teams']['home']['id'].toString();
    final awayId = widget.match['teams']['away']['id'].toString();

    try {
      final injRes = await cfGet('/injuries?fixture=$fixtureId', widget.footballApiKey);
      if (injRes.statusCode == 200) injuries = json.decode(injRes.body)['response'] ?? [];

      final predRes = await cfGet('/predictions?fixture=$fixtureId', widget.footballApiKey);
      if (predRes.statusCode == 200) {
        final predData = json.decode(predRes.body)['response'];
        if (predData != null && predData.isNotEmpty) {
          final comp = predData[0]['teams'];
          expHomeGoals = double.tryParse(comp['home']['last_5']['goals']['for']['average'].toString()) ?? 1.3;
          expAwayGoals = double.tryParse(comp['away']['last_5']['goals']['for']['average'].toString()) ?? 1.1;
        }
      }
    } catch (_) {}

    int homeInj = injuries.where((i) => i['team']['id'].toString() == homeId).length;
    int awayInj = injuries.where((i) => i['team']['id'].toString() == awayId).length;

    expHomeGoals = (expHomeGoals * (widget.teamAdjustments[homeId] ?? 1.0) * (1 - (homeInj * 0.03))).clamp(0.3, 4.5);
    expAwayGoals = (expAwayGoals * (widget.teamAdjustments[awayId] ?? 1.0) * (1 - (awayInj * 0.03))).clamp(0.3, 4.5);

    double hWin = 0, drw = 0, aWin = 0, under25 = 0;
    for (int h = 0; h <= 6; h++) {
      for (int a = 0; a <= 6; a++) {
        double p = _poisson(h, expHomeGoals) * _poisson(a, expAwayGoals);
        if (h > a) hWin += p; else if (h == a) drw += p; else aWin += p;
        if (h + a <= 2) under25 += p;
      }
    }

    expectedCorners = 6.5 + ((expHomeGoals + expAwayGoals) * 1.4);
    await _savePrediction(fixtureId.toString(), expHomeGoals, expAwayGoals);

    setState(() {
      homeWinProb = hWin * 100; drawProb = drw * 100; awayWinProb = aWin * 100;
      over25Prob = (1 - under25) * 100; loadingDetails = false;
    });

    if (widget.geminiApiKey.isNotEmpty) _generateAiAnalysis();
  }

  Future<void> _savePrediction(String id, double predH, double predA) async {
    final prefs = await SharedPreferences.getInstance();
    List<dynamic> hist = json.decode(prefs.getString('saved_history') ?? '[]');
    if (!hist.any((item) => item['id'] == id)) {
      hist.add({'id': id, 'match': '${widget.match['teams']['home']['name']} vs ${widget.match['teams']['away']['name']}', 'predHome': predH, 'predAway': predA, 'learned': false, 'actual': 'قيد الانتظار'});
      await prefs.setString('saved_history', json.encode(hist));
    }
  }

  Future<void> _generateAiAnalysis() async {
    setState(() => loadingAi = true);
    final home = widget.match['teams']['home']['name'], away = widget.match['teams']['away']['name'];
    final injText = injuries.isEmpty ? 'لا توجد إصابات.' : injuries.map((i) => '${i['player']['name']} (${i['team']['name']})').join('، ');
    final prompt = 'أنت محلل رياضي خبير. حلل مباراة $home ضد $away بالعربية باختصار ونقاط واضحة: الأهداف المتوقعة $home (${expHomeGoals.toStringAsFixed(1)}) - $away (${expAwayGoals.toStringAsFixed(1)})، نسب الفوز (${homeWinProb.toStringAsFixed(0)}% / ${drawProb.toStringAsFixed(0)}% / ${awayWinProb.toStringAsFixed(0)}%)، أكثر من 2.5 هدف ${over25Prob.toStringAsFixed(0)}%، الركنيات ${expectedCorners.toStringAsFixed(1)}، الغيابات: $injText.';

    try {
      final res = await http.post(Uri.parse('$geminiBase?key=${widget.geminiApiKey}'), headers: {'Content-Type': 'application/json'}, body: json.encode({'contents': [{'parts': [{'text': prompt}]}]}));
      if (res.statusCode == 200) {
        setState(() => aiPunditAnalysis = json.decode(res.body)['candidates'][0]['content']['parts'][0]['text']);
      } else {
        setState(() => aiPunditAnalysis = 'تعذر جلب تحليل المحلل، تأكد من المفتاح.');
      }
    } catch (_) {
      setState(() => aiPunditAnalysis = 'خطأ في الاتصال بالمحلل الذكي.');
    }
    setState(() => loadingAi = false);
  }
  @override
  Widget build(BuildContext context) {
    final home = widget.match['teams']['home']['name'], away = widget.match['teams']['away']['name'];
    return Scaffold(
      appBar: AppBar(title: Text('$home 🆚 $away')),
      body: loadingDetails
          ? const Center(child: CircularProgressIndicator(color: Color(0xFF10B981)))
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  _card('📊 توقع النتيجة (بواسون + التعلم الذاتي)', Column(children: [
                    Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
                      _prob('فوز $home', '${homeWinProb.toStringAsFixed(1)}%', const Color(0xFF10B981)),
                      _prob('تعادل', '${drawProb.toStringAsFixed(1)}%', Colors.amber),
                      _prob('فوز $away', '${awayWinProb.toStringAsFixed(1)}%', const Color(0xFF3B82F6)),
                    ]),
                    const SizedBox(height: 10),
                    Text('النتيجة الأقرب: ${expHomeGoals.round()} - ${expAwayGoals.round()}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                  ])),
                  _card('⚽ خط الأهداف والركنيات', Column(children: [
                    ListTile(title: const Text('خط الأهداف (2.5)'), trailing: Text(over25Prob >= 55 ? 'أكثر من 2.5 (${over25Prob.toStringAsFixed(0)}%)' : 'أقل من 2.5 (${(100 - over25Prob).toStringAsFixed(0)}%)', style: const TextStyle(color: Color(0xFF10B981), fontWeight: FontWeight.bold))),
                    ListTile(title: const Text('إجمالي الركنيات'), trailing: Text('${expectedCorners.toStringAsFixed(1)} (${expectedCorners > 9.5 ? "+9.5" : "-9.5"})', style: const TextStyle(color: Colors.amber, fontWeight: FontWeight.bold))),
                  ])),
                  _card('🏥 الإصابات والغيابات (${injuries.length})', injuries.isEmpty
                      ? const Text('لا توجد إصابات مسجلة.', style: TextStyle(color: Colors.grey))
                      : Column(children: injuries.map((i) => ListTile(dense: true, leading: const Icon(Icons.medical_services, color: Colors.redAccent), title: Text('${i['player']['name']} (${i['team']['name']})'), subtitle: Text('${i['player']['reason'] ?? 'إصابة'}'))).toList())),
                  _card('🎙️ تحليل المحلل الرياضي (AI)', widget.geminiApiKey.isEmpty
                      ? const Text('أضف مفتاح Gemini في الإعدادات لتفعيل التحليل.', style: TextStyle(color: Colors.grey))
                      : loadingAi ? const Center(child: CircularProgressIndicator()) : Text(aiPunditAnalysis, style: const TextStyle(height: 1.5))),
                ],
              ),
            ),
    );
  }

  Widget _card(String title, Widget child) => Card(margin: const EdgeInsets.only(bottom: 14), child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF10B981))), const Divider(), child])));
  Widget _prob(String l, String v, Color c) => Column(children: [Text(v, style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: c)), Text(l, style: const TextStyle(fontSize: 12, color: Colors.grey))]);
}

class HistoryScreen extends StatelessWidget {
  final List<dynamic> history;
  final int adjustmentsCount;
  const HistoryScreen({super.key, required this.history, required this.adjustmentsCount});

  @override
  Widget build(BuildContext context) {
    final completed = history.where((h) => h['learned'] == true).toList();
    int correctWinners = 0;

    for (var item in completed) {
      final pH = (item['predHome'] as num).round();
      final pA = (item['predAway'] as num).round();
      final parts = item['actual'].toString().split(' - ');
      if (parts.length == 2) {
        final aH = int.tryParse(parts[0]) ?? 0;
        final aA = int.tryParse(parts[1]) ?? 0;
        if ((pH > pA && aH > aA) || (pH < pA && aH < aA) || (pH == pA && aH == aA)) {
          correctWinners++;
        }
      }
    }

    final accuracy = completed.isEmpty ? 0.0 : (correctWinners / completed.length) * 100;

    return Scaffold(
      appBar: AppBar(title: const Text('تقييم التوقعات والتعلم الذاتي 🧠')),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            color: const Color(0xFF1E293B),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                Column(children: [
                  Text('${accuracy.toStringAsFixed(1)}%', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Color(0xFF10B981))),
                  const Text('دقة التوقعات', style: TextStyle(fontSize: 12, color: Colors.grey)),
                ]),
                Column(children: [
                  Text('$correctWinners / ${completed.length}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Colors.amber)),
                  const Text('توقعات صائبة', style: TextStyle(fontSize: 12, color: Colors.grey)),
                ]),
                Column(children: [
                  Text('$adjustmentsCount', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Color(0xFF3B82F6))),
                  const Text('فرق مُحدّثة', style: TextStyle(fontSize: 12, color: Colors.grey)),
                ]),
              ],
            ),
          ),
          Expanded(
            child: history.isEmpty
                ? const Center(child: Text('لا توجد توقعات محفوظة بعد. افتح أي مباراة لتسجيلها!'))
                : SingleChildScrollView(
                    scrollDirection: Axis.vertical,
                    child: DataTable(
                      columnSpacing: 14,
                      headingRowColor: WidgetStateProperty.all(const Color(0xFF1E293B)),
                      columns: const [
                        DataColumn(label: Text('المباراة', style: TextStyle(fontWeight: FontWeight.bold))),
                        DataColumn(label: Text('التوقع', style: TextStyle(fontWeight: FontWeight.bold))),
                        DataColumn(label: Text('النتيجة', style: TextStyle(fontWeight: FontWeight.bold))),
                        DataColumn(label: Text('التقييم', style: TextStyle(fontWeight: FontWeight.bold))),
                      ],
                      rows: history.reversed.map((item) {
                        final pH = (item['predHome'] as num).round();
                        final pA = (item['predAway'] as num).round();
                        final isDone = item['learned'] == true;
                        bool isHit = false;
                        if (isDone) {
                          final parts = item['actual'].toString().split(' - ');
                          if (parts.length == 2) {
                            final aH = int.tryParse(parts[0]) ?? 0;
                            final aA = int.tryParse(parts[1]) ?? 0;
                            isHit = (pH > pA && aH > aA) || (pH < pA && aH < aA) || (pH == pA && aH == aA);
                          }
                        }
                        return DataRow(cells: [
                          DataCell(SizedBox(width: 110, child: Text(item['match'], overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)))),
                          DataCell(Text('$pH - $pA', style: const TextStyle(color: Color(0xFF3B82F6), fontWeight: FontWeight.bold))),
                          DataCell(Text('${item['actual']}', style: const TextStyle(fontWeight: FontWeight.bold))),
                          DataCell(Icon(
                            !isDone ? Icons.hourglass_bottom : (isHit ? Icons.check_circle : Icons.cancel),
                            color: !isDone ? Colors.amber : (isHit ? const Color(0xFF10B981) : Colors.redAccent),
                            size: 20,
                          )),
                        ]);
                      }).toList(),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
