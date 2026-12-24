import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart' as intl;
import 'package:shared_preferences/shared_preferences.dart';

const String apiBase = 'https://' 'football.shamsy1.workers.dev';
const String geminiBase = 'https://' 'football.shamsy1.workers.dev/ai';

DateTime toSyriaTime(String dateStr) {
  return DateTime.parse(dateStr).toUtc().add(const Duration(hours: 3));
}

DateTime nowSyria() {
  return DateTime.now().toUtc().add(const Duration(hours: 3));
}

Future<http.Response> cfGet(String path, String apiKey) async {
  return await http.get(Uri.parse('$apiBase$path'), headers: {'x-apisports-key': apiKey});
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
        scaffoldBackgroundColor: const Color(0xFF0B1120),
        primaryColor: const Color(0xFF10B981),
        cardColor: const Color(0xFF162032),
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
  String selectedLeague = 'الكل';
  List<dynamic> allMatches = [], savedHistory = [];
  bool isLoading = false;
  int selectedTab = 0;
  Map<String, double> teamAdjustments = {};

  @override
  void initState() { super.initState(); _loadLocalData(); }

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
    if (footballApiKey.isEmpty) { setState(() => errorMessage = 'يرجى إدخال مفتاح المباريات من الإعدادات أولاً.'); return; }
    setState(() { isLoading = true; errorMessage = ''; });
    try {
      final today = intl.DateFormat('yyyy-MM-dd').format(nowSyria());
      final response = await cfGet('/fixtures?date=$today', footballApiKey);
      if (response.statusCode == 200) {
        final fetched = (json.decode(response.body)['response'] ?? []) as List<dynamic>;
        fetched.sort((a, b) => a['fixture']['date'].compareTo(b['fixture']['date']));
        await _selfLearn(fetched);
        setState(() { allMatches = fetched; isLoading = false; });
      } else {
        setState(() { errorMessage = 'فشل الاتصال (${response.statusCode})'; isLoading = false; });
      }
    } catch (e) { setState(() { errorMessage = 'خطأ في الاتصال: $e'; isLoading = false; }); }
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
  List<String> get _leaguesList {
    final set = <String>{'الكل'};
    for (var m in allMatches) {
      set.add(m['league']['name'] ?? 'أخرى');
    }
    return set.toList();
  }

  List<dynamic> get _filteredMatches {
    final now = nowSyria();
    final todayDate = DateTime(now.year, now.month, now.day);
    final tomorrowDate = todayDate.add(const Duration(days: 1));
    final afterTomorrowDate = todayDate.add(const Duration(days: 2));
    return allMatches.where((m) {
      if (selectedLeague != 'الكل' && m['league']['name'] != selectedLeague) return false;
      final status = m['fixture']['status']['short'];
      if (selectedTab == 3) return status == 'FT';
      if (status == 'FT') return false;
      final mTime = toSyriaTime(m['fixture']['date']);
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
    final diff = toSyriaTime(dateStr).difference(nowSyria());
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
            color: isSelected ? const Color(0xFF10B981) : const Color(0xFF162032),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: isSelected ? const Color(0xFF10B981) : Colors.white10),
          ),
          child: Text(label, textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: isSelected ? Colors.black : Colors.white)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final displayed = _filteredMatches;
    final leagues = _leaguesList;
    return Scaffold(
      appBar: AppBar(
        title: const Text('محلل المباريات الذكي ⚽', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
        backgroundColor: const Color(0xFF0F172A),
        elevation: 0,
        actions: [
          IconButton(icon: const Icon(Icons.bar_chart, color: Color(0xFF10B981)), onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => Directionality(textDirection: TextDirection.rtl, child: HistoryScreen(history: savedHistory, adjustmentsCount: teamAdjustments.length))))),
          IconButton(icon: const Icon(Icons.refresh), onPressed: fetchTodayMatches),
          IconButton(icon: const Icon(Icons.settings), onPressed: () async { await Navigator.push(context, MaterialPageRoute(builder: (_) => const Directionality(textDirection: TextDirection.rtl, child: SettingsScreen()))); _loadLocalData(); }),
        ],
      ),
      body: Column(
        children: [
          Padding(padding: const EdgeInsets.fromLTRB(8, 10, 8, 6), child: Row(children: [_tabButton('اليوم', 0), _tabButton('غداً', 1), _tabButton('بعد غد', 2), _tabButton('المنتهية', 3)])),
          if (leagues.length > 1)
            SizedBox(
              height: 42,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                itemCount: leagues.length,
                itemBuilder: (ctx, i) {
                  final lg = leagues[i];
                  final isSel = selectedLeague == lg;
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: ChoiceChip(
                      label: Text(lg, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: isSel ? Colors.black : Colors.white)),
                      selected: isSel,
                      selectedColor: const Color(0xFF10B981),
                      backgroundColor: const Color(0xFF162032),
                      onSelected: (_) => setState(() => selectedLeague = lg),
                    ),
                  );
                },
              ),
            ),
          Expanded(
            child: isLoading
                ? const Center(child: CircularProgressIndicator(color: Color(0xFF10B981)))
                : errorMessage.isNotEmpty
                    ? Center(child: Padding(padding: const EdgeInsets.all(20), child: Text(errorMessage, textAlign: TextAlign.center)))
                    : displayed.isEmpty
                        ? const Center(child: Text('لا توجد مباريات في هذا القسم حالياً.', style: TextStyle(color: Colors.grey)))
                        : ListView.builder(
                            padding: const EdgeInsets.all(10),
                            itemCount: displayed.length,
                            itemBuilder: (context, index) {
                              final m = displayed[index];
                              final dateStr = m['fixture']['date'];
                              final syTime = toSyriaTime(dateStr);
                              final localTime = intl.DateFormat('hh:mm a').format(syTime);
                              return Card(
                                margin: const EdgeInsets.symmetric(vertical: 6),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: Colors.white.withOpacity(0.06))),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(14),
                                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => Directionality(textDirection: TextDirection.rtl, child: MatchAnalysisScreen(match: m, footballApiKey: footballApiKey, geminiApiKey: geminiApiKey, teamAdjustments: teamAdjustments)))).then((_) => _loadLocalData()),
                                  child: Padding(
                                    padding: const EdgeInsets.all(14),
                                    child: Column(
                                      children: [
                                        Row(
                                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                          children: [
                                            Text('🏆 ${m['league']['name']}', style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 11, fontWeight: FontWeight.bold)),
                                            Text(_countdown(dateStr, m['fixture']['status']['short'], m['goals']), style: const TextStyle(color: Color(0xFF10B981), fontSize: 12, fontWeight: FontWeight.bold)),
                                          ],
                                        ),
                                        const SizedBox(height: 10),
                                        Row(
                                          children: [
                                            Expanded(child: Text(m['teams']['home']['name'], textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14))),
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                                              decoration: BoxDecoration(color: const Color(0xFF0F172A), borderRadius: BorderRadius.circular(8)),
                                              child: Text('🕒 $localTime', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                                            ),
                                            Expanded(child: Text(m['teams']['away']['name'], textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14))),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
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
    } catch (_) { setState(() { footballStatus = 'تعذر الاتصال ❌'; footballColor = Colors.redAccent; }); }
    setState(() => testingFootball = false);
  }

  Future<void> _testGemini() async {
    final key = _geminiCtrl.text.trim();
    if (key.isEmpty) return;
    setState(() { testingGemini = true; geminiStatus = 'جاري الفحص...'; geminiColor = Colors.amber; });
    try {
      final res = await http.post(Uri.parse('$geminiBase?key=${Uri.encodeComponent(key)}'), headers: {'Content-Type': 'application/json', 'x-goog-api-key': key}, body: json.encode({'contents': [{'role': 'user', 'parts': [{'text': 'hi'}]}]}));
      if (res.statusCode == 200) {
        setState(() { geminiStatus = 'مفتاح المحلل الذكي شغال ✅'; geminiColor = const Color(0xFF10B981); });
      } else {
        final err = json.decode(utf8.decode(res.bodyBytes));
        setState(() { geminiStatus = 'خطأ (${res.statusCode}): ${err['error']?['message'] ?? res.body}'; geminiColor = Colors.redAccent; });
      }
    } catch (e) { setState(() { geminiStatus = 'فشل الاتصال: $e'; geminiColor = Colors.redAccent; }); }
    setState(() => testingGemini = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('الإعدادات وفحص المفاتيح'), backgroundColor: const Color(0xFF0F172A)),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('1. مفتاح المباريات (API-Football)', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            TextField(controller: _footballCtrl, decoration: const InputDecoration(hintText: 'الصق المفتاح هنا', filled: true, fillColor: Color(0xFF162032))),
            const SizedBox(height: 8),
            ElevatedButton.icon(onPressed: testingFootball ? null : _testFootball, icon: const Icon(Icons.check_circle), label: const Text('فحص مفتاح المباريات')),
            if (footballStatus.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(footballStatus, style: TextStyle(color: footballColor, fontWeight: FontWeight.bold))),
            const Divider(height: 30),
            const Text('2. مفتاح المحلل الذكي (Gemini AI)', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            TextField(controller: _geminiCtrl, decoration: const InputDecoration(hintText: 'الصق مفتاح Gemini هنا', filled: true, fillColor: Color(0xFF162032))),
            const SizedBox(height: 8),
            ElevatedButton.icon(onPressed: testingGemini ? null : _testGemini, icon: const Icon(Icons.psychology), label: const Text('فحص مفتاح المحلل')),
            if (geminiStatus.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(geminiStatus, style: TextStyle(color: geminiColor, fontWeight: FontWeight.bold))),
            const SizedBox(height: 30),
            SizedBox(width: double.infinity, height: 48, child: ElevatedButton.icon(onPressed: _saveKeys, icon: const Icon(Icons.save), label: const Text('حفظ في الهاتف', style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold)), style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF10B981)))),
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
  double homeWinProb = 0, drawProb = 0, awayWinProb = 0, over25Prob = 0, bttsProb = 0, expectedCorners = 9.5, expHomeGoals = 1.3, expAwayGoals = 1.1;
  String aiPunditAnalysis = '', bestExactScore = '1 - 1', h2hInfo = '', recordsInfo = '';

  @override
  void initState() { super.initState(); _analyzeMatch(); }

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
        final predData = json.decode(predRes.body)['response'] as List?;
        if (predData != null && predData.isNotEmpty) {
          final item = predData[0];
          expHomeGoals = double.tryParse(item['teams']['home']['last_5']['goals']['for']['average'].toString()) ?? 1.3;
          expAwayGoals = double.tryParse(item['teams']['away']['last_5']['goals']['for']['average'].toString()) ?? 1.1;
          h2hInfo = item['h2h'] ?? '';
          final hRec = item['homeRecord'] ?? '';
          final aRec = item['awayRecord'] ?? '';
          if (hRec.isNotEmpty || aRec.isNotEmpty) recordsInfo = 'سجل المضيف: $hRec | سجل الضيف: $aRec';
        }
      }
    } catch (_) {}

    int homeInj = injuries.where((i) => i['team']['id'].toString() == homeId).length;
    int awayInj = injuries.where((i) => i['team']['id'].toString() == awayId).length;
    expHomeGoals = (expHomeGoals * (widget.teamAdjustments[homeId] ?? 1.0) * (1 - (homeInj * 0.03)) * 1.10).clamp(0.3, 4.5);
    expAwayGoals = (expAwayGoals * (widget.teamAdjustments[awayId] ?? 1.0) * (1 - (awayInj * 0.03))).clamp(0.3, 4.5);

    double hWin = 0, drw = 0, aWin = 0, under25 = 0, btts = 0, maxScoreP = -1;
    for (int h = 0; h <= 6; h++) {
      for (int a = 0; a <= 6; a++) {
        double p = _poisson(h, expHomeGoals) * _poisson(a, expAwayGoals);
        if (h > a) hWin += p; else if (h == a) drw += p; else aWin += p;
        if (h + a <= 2) under25 += p;
        if (h > 0 && a > 0) btts += p;
        if (p > maxScoreP) { maxScoreP = p; bestExactScore = '$h - $a'; }
      }
    }
    final totalP = hWin + drw + aWin;
    expectedCorners = 6.8 + ((expHomeGoals + expAwayGoals) * 1.35);

    final prefs = await SharedPreferences.getInstance();
    List<dynamic> hist = json.decode(prefs.getString('saved_history') ?? '[]');
    if (!hist.any((item) => item['id'] == fixtureId.toString())) {
      hist.add({'id': fixtureId.toString(), 'match': '${widget.match['teams']['home']['name']} vs ${widget.match['teams']['away']['name']}', 'predHome': expHomeGoals, 'predAway': expAwayGoals, 'learned': false, 'actual': 'قيد الانتظار'});
      await prefs.setString('saved_history', json.encode(hist));
    }
    setState(() {
      homeWinProb = (hWin / totalP) * 100;
      drawProb = (drw / totalP) * 100;
      awayWinProb = (aWin / totalP) * 100;
      over25Prob = (1 - under25) * 100;
      bttsProb = btts * 100;
      loadingDetails = false;
    });
    if (widget.geminiApiKey.isNotEmpty) _generateAiAnalysis();
  }

  Future<void> _generateAiAnalysis() async {
    setState(() => loadingAi = true);
    final home = widget.match['teams']['home']['name'], away = widget.match['teams']['away']['name'];
    final injText = injuries.isEmpty ? 'لا توجد إصابات.' : injuries.map((i) => '${i['player']['name']} (${i['team']['name']})').join('، ');
    final prompt = 'أنت محلل رياضي خبير. حلل مباراة $home ضد $away بالعربية في 3 نقاط منظمة (القراءة الفنية، تأثير الأرض والغيابات، الخلاصة وأفضل خيار منطقي): الأهداف المتوقعة $home (${expHomeGoals.toStringAsFixed(1)}) - $away (${expAwayGoals.toStringAsFixed(1)})، النتيجة الأقرب $bestExactScore، نسب الفوز (${homeWinProb.toStringAsFixed(0)}% / ${drawProb.toStringAsFixed(0)}% / ${awayWinProb.toStringAsFixed(0)}%)، أكثر من 2.5 هدف ${over25Prob.toStringAsFixed(0)}%، تسجيل الفريقين ${bttsProb.toStringAsFixed(0)}%، الركنيات ${expectedCorners.toStringAsFixed(1)}، السجل: $recordsInfo، المواجهات المباشرة: $h2hInfo، الغيابات: $injText.';
    try {
      final key = widget.geminiApiKey.trim();
      final res = await http.post(Uri.parse('$geminiBase?key=${Uri.encodeComponent(key)}'), headers: {'Content-Type': 'application/json', 'x-goog-api-key': key}, body: json.encode({'contents': [{'role': 'user', 'parts': [{'text': prompt}]}]}));
      final data = json.decode(utf8.decode(res.bodyBytes));
      if (res.statusCode == 200) {
        setState(() { aiPunditAnalysis = data['candidates']?[0]?['content']?['parts']?[0]?['text'] ?? 'لم يصل رد من المحلل.'; loadingAi = false; });
      } else {
        setState(() { aiPunditAnalysis = 'خطأ (${res.statusCode}): ${data['error']?['message'] ?? 'خطأ غير معروف'}'; loadingAi = false; });
      }
    } catch (e) { setState(() { aiPunditAnalysis = 'فشل الاتصال: $e'; loadingAi = false; }); }
  }
  Widget _probBar(String title, double val, Color color) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Column(
        children: [
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Expanded(child: Text(title, style: const TextStyle(fontSize: 13))), Text('${val.toStringAsFixed(1)}%', style: TextStyle(fontWeight: FontWeight.bold, color: color))]),
          const SizedBox(height: 4),
          ClipRRect(borderRadius: BorderRadius.circular(6), child: LinearProgressIndicator(value: (val / 100).clamp(0.0, 1.0), minHeight: 8, backgroundColor: Colors.white10, valueColor: AlwaysStoppedAnimation<Color>(color))),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final home = widget.match['teams']['home']['name'], away = widget.match['teams']['away']['name'];
    final syTime = intl.DateFormat('hh:mm a').format(toSyriaTime(widget.match['fixture']['date']));
    return Scaffold(
      appBar: AppBar(title: Text('$home 🆚 $away', style: const TextStyle(fontSize: 16)), backgroundColor: const Color(0xFF0F172A)),
      body: loadingDetails
          ? const Center(child: CircularProgressIndicator(color: Color(0xFF10B981)))
          : SingleChildScrollView(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Card(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(children: [
                        Text('🕒 $syTime بتوقيت دمشق', style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold)),
                        if (recordsInfo.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(recordsInfo, style: const TextStyle(color: Colors.grey, fontSize: 12))),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Card(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Text('📊 احتمالات الفوز (بواسون + التعلم الذاتي)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFF10B981))),
                        const SizedBox(height: 12),
                        _probBar('فوز $home', homeWinProb, const Color(0xFF10B981)),
                        _probBar('التعادل', drawProb, Colors.amber),
                        _probBar('فوز $away', awayWinProb, const Color(0xFF38BDF8)),
                        const Divider(height: 24),
                        Center(child: Text('النتيجة الأقرب: $bestExactScore', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold))),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Card(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(children: [
                        const Text('⚽ مؤشرات الأهداف والركنيات', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFF10B981))),
                        const SizedBox(height: 12),
                        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [const Text('أكثر من 2.5 هدف'), Text('${over25Prob.toStringAsFixed(0)}%', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF10B981)))]),
                        const Divider(height: 20),
                        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [const Text('تسجيل الفريقين (BTTS)'), Text('${bttsProb.toStringAsFixed(0)}%', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF38BDF8)))]),
                        const Divider(height: 20),
                        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [const Text('إجمالي الركنيات'), Text('${expectedCorners.toStringAsFixed(1)} (${expectedCorners >= 9.5 ? '+9.5' : '-9.5'})', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.amber))]),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Card(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('🏥 الإصابات والغيابات (${injuries.length})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFF10B981))),
                        const SizedBox(height: 8),
                        injuries.isEmpty ? const Text('لا توجد إصابات مسجلة.', style: TextStyle(color: Colors.grey)) : Column(crossAxisAlignment: CrossAxisAlignment.start, children: injuries.map((i) => Text('• ${i['player']['name']} (${i['team']['name']})')).toList()),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Card(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: const Color(0xFF10B981).withOpacity(0.4))),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Text('🎙️ تقرير المحلل الرياضي (Gemini AI)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFF10B981))),
                        const SizedBox(height: 10),
                        if (widget.geminiApiKey.isEmpty) const Text('أضف مفتاح Gemini AI من الإعدادات لتفعيل التحليل الذكي.', style: TextStyle(color: Colors.grey)) else if (loadingAi) const Center(child: CircularProgressIndicator(color: Color(0xFF10B981))) else Text(aiPunditAnalysis, style: const TextStyle(height: 1.6)),
                      ]),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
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
      final pH = (item['predHome'] as num).round(), pA = (item['predAway'] as num).round();
      final parts = item['actual'].toString().split('-').map((e) => int.tryParse(e.trim()) ?? 0).toList();
      if (parts.length == 2 && ((pH > pA && parts[0] > parts[1]) || (pH < pA && parts[0] < parts[1]) || (pH == pA && parts[0] == parts[1]))) correctWinners++;
    }
    final accuracy = completed.isEmpty ? 0.0 : (correctWinners / completed.length) * 100;
    return Scaffold(
      appBar: AppBar(title: const Text('جدول تقييم التوقعات 📊'), backgroundColor: const Color(0xFF0F172A)),
      body: Column(
        children: [
          Container(width: double.infinity, margin: const EdgeInsets.all(12), padding: const EdgeInsets.all(16), decoration: BoxDecoration(color: const Color(0xFF162032), borderRadius: BorderRadius.circular(14)), child: Column(children: [Text('نسبة دقة التوقعات: ${accuracy.toStringAsFixed(1)}%', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF10B981))), const SizedBox(height: 6), Text('عدد الفرق المتعلمة: $adjustmentsCount | المباريات المقيمة: ${completed.length}', style: const TextStyle(color: Colors.grey))])),
          Expanded(child: history.isEmpty ? const Center(child: Text('لا توجد توقعات محفوظة بعد.')) : ListView.builder(padding: const EdgeInsets.symmetric(horizontal: 12), itemCount: history.length, itemBuilder: (context, index) { final item = history[history.length - 1 - index]; return Card(child: ListTile(title: Text(item['match'], style: const TextStyle(fontWeight: FontWeight.bold)), subtitle: Text('التوقع: ${(item['predHome'] as num).round()} - ${(item['predAway'] as num).round()}  |  الفعلي: ${item['actual']}'), trailing: Icon(item['learned'] == true ? Icons.check_circle : Icons.hourglass_bottom, color: item['learned'] == true ? const Color(0xFF10B981) : Colors.amber))); })),
        ],
      ),
    );
  }
}
