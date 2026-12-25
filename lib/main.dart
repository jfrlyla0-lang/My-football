import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

// Worker يعتمد على ESPN ولا يحتاج مفتاح API-Football.
Future<http.Response> cfGet(String path, String apiKey) async {
  return await http.get(Uri.parse('$apiBase$path'));
}

dynamic safeDecode(String? value, dynamic fallback) {
  if (value == null || value.isEmpty) return fallback;
  try {
    return json.decode(value);
  } catch (_) {
    return fallback;
  }
}

void main() => runApp(const ProFootballApp());

class ProFootballApp extends StatelessWidget {
  const ProFootballApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'محلل المباريات الذكي V4',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF070D19),
        primaryColor: const Color(0xFF10B981),
        cardColor: const Color(0xFF111A2E),
      ),
      home: const Directionality(
        textDirection: TextDirection.rtl,
        child: HomeScreen(),
      ),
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
  String clubSearchQuery = '';

  final TextEditingController _searchCtrl = TextEditingController();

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

      teamWeights = loadedWeights is Map
          ? Map<String, dynamic>.from(loadedWeights)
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

      // Worker يعيد مباريات ثلاثة أيام بتوقيت دمشق.
      final response = await cfGet(
        '/fixtures?date=$today',
        footballApiKey,
      );

      if (response.statusCode == 200) {
        final decoded = safeDecode(response.body, null);

        if (decoded is! Map || decoded['response'] is! List) {
          throw Exception('صيغة بيانات المباريات غير صحيحة');
        }

        final fetched = List<dynamic>.from(decoded['response']);

        final meta = decoded['meta'];
        final bool complete =
            meta is Map && meta['complete'] == true;

        fetched.sort((a, b) {
          return a['fixture']['date'].compareTo(
            b['fixture']['date'],
          );
        });

        if (!complete) {
          if (!mounted) return;

          setState(() {
            isLoading = false;
            errorMessage =
                'وصلت بيانات غير مكتملة. احتفظنا بالبيانات السابقة ولم نحدّث سجل التعلم.';
          });

          return;
        }

        final prefs = await SharedPreferences.getInstance();

        // لا نستبدل التخزين إلا بعد اكتمال جلب المباريات.
        await prefs.setString(
          'offline_matches_cache',
          json.encode(fetched),
        );

        await _selfLearnDual(fetched);

        if (!mounted) return;

        setState(() {
          allMatches = fetched;
          isLoading = false;
          errorMessage = '';
        });
      } else {
        if (!mounted) return;

        setState(() {
          errorMessage = allMatches.isEmpty
              ? 'فشل الاتصال (${response.statusCode})'
              : 'تعذر تحديث المباريات. نعرض البيانات المحفوظة.';
          isLoading = false;
        });
      }
    } catch (e) {
      if (!mounted) return;

      setState(() {
        errorMessage = allMatches.isEmpty
            ? 'خطأ في الاتصال: $e'
            : 'تعذر تحديث المباريات. نعرض البيانات المحفوظة.';
        isLoading = false;
      });
    }
  }

  Future<void> _selfLearnDual(List<dynamic> fetchedMatches) async {
    final prefs = await SharedPreferences.getInstance();

    bool updated = false;

    for (var m in fetchedMatches) {
      if (m['fixture']['status']['short'] == 'FT') {
        final actualH = (m['goals']['home'] ?? 0).toDouble();
        final actualA = (m['goals']['away'] ?? 0).toDouble();

        final homeId = m['teams']['home']['id'].toString();
        final awayId = m['teams']['away']['id'].toString();

        final homeName = m['teams']['home']['name'].toString();
        final awayName = m['teams']['away']['name'].toString();

        final id = m['fixture']['id'].toString();

        final idx = savedHistory.indexWhere(
          (h) => h['id'] == id && h['learned'] == false,
        );

        if (idx != -1) {
          final predH =
              (savedHistory[idx]['predHome'] as num).toDouble();

          final predA =
              (savedHistory[idx]['predAway'] as num).toDouble();

          final hData = Map<String, dynamic>.from(
            teamWeights[homeId] ?? {
              'name': homeName,
              'att': 1.0,
              'def': 1.0,
            },
          );

          final aData = Map<String, dynamic>.from(
            teamWeights[awayId] ?? {
              'name': awayName,
              'att': 1.0,
              'def': 1.0,
            },
          );

          hData['att'] = (
            (hData['att'] as num).toDouble() +
            ((actualH - predH) * 0.05)
          ).clamp(0.65, 1.50);

          hData['def'] = (
            (hData['def'] as num).toDouble() +
            ((actualA - predA) * 0.05)
          ).clamp(0.65, 1.50);

          aData['att'] = (
            (aData['att'] as num).toDouble() +
            ((actualA - predA) * 0.05)
          ).clamp(0.65, 1.50);

          aData['def'] = (
            (aData['def'] as num).toDouble() +
            ((actualH - predH) * 0.05)
          ).clamp(0.65, 1.50);

          teamWeights[homeId] = hData;
          teamWeights[awayId] = aData;

          savedHistory[idx]['learned'] = true;

          savedHistory[idx]['actual'] =
              '${actualH.toInt()} - ${actualA.toInt()}';

          updated = true;
        }
      }
    }

    if (updated) {
      await prefs.setString(
        'team_weights_v4',
        json.encode(teamWeights),
      );

      await prefs.setString(
        'saved_history',
        json.encode(savedHistory),
      );
    }
  }
    List<dynamic> get _tabMatchesOnly {
    final now = nowSyria();
    final todayDate = DateTime(now.year, now.month, now.day);
    final tomorrowDate = todayDate.add(const Duration(days: 1));
    final afterTomorrowDate = todayDate.add(const Duration(days: 2));

    return allMatches.where((m) {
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

        if (!h.contains(q) && !a.contains(q)) return false;
      }

      return true;
    }).toList();
  }

  String _countdown(
    String dateStr,
    String status,
    dynamic goals,
    int elapsed,
  ) {
    if (status == 'FT') {
      return 'انتهت: ${goals['home']} - ${goals['away']}';
    }

    if (['1H', '2H', 'HT', 'ET', 'P', 'LIVE'].contains(status)) {
      return 'مباشر ($elapsedد): ${goals['home']} - ${goals['away']} 🔴';
    }

    final diff = toSyriaTime(dateStr).difference(nowSyria());

    if (diff.isNegative) return 'جارية أو بدأت للتو';

    return 'متبقي: ${diff.inHours} س و ${diff.inMinutes % 60} د';
  }

  Widget _teamLogo(String? url) {
    if (url == null || url.isEmpty) {
      return const CircleAvatar(
        radius: 15,
        backgroundColor: Color(0xFF1E293B),
        child: Icon(
          Icons.shield,
          size: 16,
          color: Color(0xFF38BDF8),
        ),
      );
    }

    return Image.network(
      url,
      width: 30,
      height: 30,
      errorBuilder: (_, __, ___) => const CircleAvatar(
        radius: 15,
        backgroundColor: Color(0xFF1E293B),
        child: Icon(
          Icons.shield,
          size: 16,
          color: Color(0xFF38BDF8),
        ),
      ),
    );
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

    for (var m in candidates) {
      try {
        final fId = m['fixture']['id'];
        final hId = m['teams']['home']['id'].toString();
        final aId = m['teams']['away']['id'].toString();

        final res = await cfGet(
          '/predictions?fixture=$fId',
          footballApiKey,
        );

        if (res.statusCode != 200) continue;

        final decoded = json.decode(utf8.decode(res.bodyBytes));
        final pList = decoded['response'] as List?;

        if (pList == null || pList.isEmpty) continue;

        final item = pList[0];

        final hGf = double.tryParse(
          item['teams']?['home']?['last_5']?['goals']?['for']?['average']
                  ?.toString() ??
              '',
        );

        final hGa = double.tryParse(
          item['teams']?['home']?['last_5']?['goals']?['against']?['average']
                  ?.toString() ??
              '',
        );

        final aGf = double.tryParse(
          item['teams']?['away']?['last_5']?['goals']?['for']?['average']
                  ?.toString() ??
              '',
        );

        final aGa = double.tryParse(
          item['teams']?['away']?['last_5']?['goals']?['against']?['average']
                  ?.toString() ??
              '',
        );

        // لا نضع معدلات افتراضية عند نقص بيانات المباريات السابقة.
        if (hGf == null || hGa == null || aGf == null || aGa == null) {
          continue;
        }

        if ([hGf, hGa, aGf, aGa].any(
          (v) => !v.isFinite || v < 0,
        )) {
          continue;
        }

        final hAtt =
            (teamWeights[hId]?['att'] as num?)?.toDouble() ?? 1.0;
        final hDef =
            (teamWeights[hId]?['def'] as num?)?.toDouble() ?? 1.0;
        final aAtt =
            (teamWeights[aId]?['att'] as num?)?.toDouble() ?? 1.0;
        final aDef =
            (teamWeights[aId]?['def'] as num?)?.toDouble() ?? 1.0;

        final expH = (hGf * hAtt + aGa * aDef) / 2.0;
        final expA = (aGf * aAtt + hGa * hDef) / 2.0;

        final diff = (expH - expA).abs();

        final pick = expH > expA
            ? 'أفضلية ${m['teams']['home']['name']}'
            : expA > expH
                ? 'أفضلية ${m['teams']['away']['name']}'
                : 'المؤشرات متقاربة';

        evaluated.add({
          'match':
              '${m['teams']['home']['name']} 🆚 ${m['teams']['away']['name']}',
          'pick': pick,
          'difference': diff,
          'homeExpected': expH,
          'awayExpected': expA,
        });
      } catch (_) {
        continue;
      }
    }

    if (mounted) Navigator.pop(context);

    if (evaluated.isEmpty) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'لا توجد بيانات أهداف حقيقية كافية لاستخراج الورقة الذهبية.',
          ),
        ),
      );

      return;
    }

    evaluated.sort(
      (a, b) => (b['difference'] as double).compareTo(
        a['difference'] as double,
      ),
    );

    final top3 = evaluated.take(3).toList();

    final shareText =
        '🏆 ورقة اليوم الذهبية (محلل المباريات الذكي V4):\n\n'
        '${top3.map((e) {
          return '⚽ ${e['match']}\n'
              '📊 ${e['pick']}\n'
              'الأهداف المتوقعة: '
              '${(e['homeExpected'] as double).toStringAsFixed(2)} - '
              '${(e['awayExpected'] as double).toStringAsFixed(2)}';
        }).join('\n\n')}';

    if (!mounted) return;

    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: const Color(0xFF111A2E),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: Colors.amber, width: 1),
          ),
          title: const Row(
            children: [
              Icon(Icons.workspace_premium, color: Colors.amber),
              SizedBox(width: 8),
              Text(
                'ورقة اليوم الذهبية (محسوبة)',
                style: TextStyle(
                  color: Colors.amber,
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: top3.map((item) {
              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFF070D19),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item['match'].toString(),
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '📊 ${item['pick']}',
                      style: const TextStyle(
                        color: Color(0xFF10B981),
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      'الأهداف المتوقعة: '
                      '${(item['homeExpected'] as double).toStringAsFixed(2)} - '
                      '${(item['awayExpected'] as double).toStringAsFixed(2)}',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
          actions: [
            TextButton.icon(
              onPressed: () {
                Clipboard.setData(
                  ClipboardData(text: shareText),
                );
                Navigator.pop(ctx);

                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('تم نسخ الورقة الذهبية ✅'),
                    backgroundColor: Color(0xFF10B981),
                  ),
                );
              },
              icon: const Icon(Icons.copy, color: Colors.amber),
              label: const Text(
                'نسخ للمشاركة',
                style: TextStyle(color: Colors.amber),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إغلاق'),
            ),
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
                      Color(0xFF10B981),
                      Color(0xFF059669),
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
    final bubbles = _leagueBubbles;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'محلل المباريات الذكي V4 ⚽',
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
              color: Color(0xFF10B981),
            ),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => Directionality(
                  textDirection: TextDirection.rtl,
                  child: HistoryScreen(
                    history: savedHistory,
                    teamWeights: teamWeights,
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: fetchTodayMatches,
          ),
          IconButton(
            icon: const Icon(Icons.settings),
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
                hintText: 'ابحث باسم النادي (مثال: Liverpool, Arsenal)...',
                hintStyle: const TextStyle(
                  fontSize: 13,
                  color: Colors.grey,
                ),
                prefixIcon: const Icon(
                  Icons.search,
                  color: Color(0xFF10B981),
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
                fillColor: const Color(0xFF111A2E),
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
          if (bubbles.length > 1)
            SizedBox(
              height: 50,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 4,
                ),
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
                                  Color(0xFF10B981),
                                  Color(0xFF0EA5E9),
                                ],
                              )
                            : null,
                        color: isSel ? null : const Color(0xFF111A2E),
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(
                          color: isSel
                              ? Colors.transparent
                              : Colors.white12,
                        ),
                      ),
                      child: Row(
                        children: [
                          Text(
                            name,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: isSel ? Colors.black : Colors.white,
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
                                color: isSel
                                    ? Colors.black
                                    : const Color(0xFF10B981),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          Expanded(
            child: isLoading && allMatches.isEmpty
                ? const Center(
                    child: CircularProgressIndicator(
                      color: Color(0xFF10B981),
                    ),
                  )
                : errorMessage.isNotEmpty && allMatches.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Text(
                            errorMessage,
                            textAlign: TextAlign.center,
                          ),
                        ),
                      )
                    : displayed.isEmpty
                        ? const Center(
                            child: Text(
                              'لا توجد مباريات مطابقة حالياً.',
                              style: TextStyle(color: Colors.grey),
                            ),
                          )
                        : ListView.builder(
                            padding: const EdgeInsets.all(10),
                            itemCount: displayed.length,
                            itemBuilder: (context, index) {
                              final m = displayed[index];
                              final dateStr = m['fixture']['date'];
                              final elapsed =
                                  m['fixture']['status']['elapsed'] ?? 45;
                              final localTime =
                                  intl.DateFormat('hh:mm a').format(
                                toSyriaTime(dateStr),
                              );

                              return Card(
                                margin: const EdgeInsets.symmetric(
                                  vertical: 6,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                  side: BorderSide(
                                    color: Colors.white.withOpacity(0.07),
                                  ),
                                ),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(16),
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
                                  child: Padding(
                                    padding: const EdgeInsets.all(14),
                                    child: Column(
                                      children: [
                                        Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.spaceBetween,
                                          children: [
                                            Text(
                                              '🏆 ${m['league']['name']}',
                                              style: const TextStyle(
                                                color: Color(0xFF38BDF8),
                                                fontSize: 11,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                            Text(
                                              _countdown(
                                                dateStr,
                                                m['fixture']['status']['short'],
                                                m['goals'],
                                                elapsed,
                                              ),
                                              style: const TextStyle(
                                                color: Color(0xFF10B981),
                                                fontSize: 11,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 12),
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Column(
                                                children: [
                                                  _teamLogo(
                                                    m['teams']['home']['logo'],
                                                  ),
                                                  const SizedBox(height: 6),
                                                  Text(
                                                    m['teams']['home']['name'],
                                                    textAlign: TextAlign.center,
                                                    maxLines: 2,
                                                    style: const TextStyle(
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      fontSize: 13,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 12,
                                                vertical: 6,
                                              ),
                                              decoration: BoxDecoration(
                                                color:
                                                    const Color(0xFF070D19),
                                                borderRadius:
                                                    BorderRadius.circular(10),
                                                border: Border.all(
                                                  color: Colors.white10,
                                                ),
                                              ),
                                              child: Text(
                                                '🕒 $localTime',
                                                style: const TextStyle(
                                                  color: Colors.white,
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ),
                                            Expanded(
                                              child: Column(
                                                children: [
                                                  _teamLogo(
                                                    m['teams']['away']['logo'],
                                                  ),
                                                  const SizedBox(height: 6),
                                                  Text(
                                                    m['teams']['away']['name'],
                                                    textAlign: TextAlign.center,
                                                    maxLines: 2,
                                                    style: const TextStyle(
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      fontSize: 13,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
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
          backgroundColor: Color(0xFF10B981),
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
          footballColor = const Color(0xFF10B981);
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
      final res = await http.post(
        Uri.parse(geminiBase),
        headers: {
          'Content-Type': 'application/json',
        },
        body: json.encode({
          'apiKey': key,
          'request': {
            'contents': [
              {
                'role': 'user',
                'parts': [
                  {'text': 'رد بكلمة OK فقط'}
                ]
              }
            ]
          }
        }),
      );

      if (res.statusCode == 200) {
        if (!mounted) return;

        setState(() {
          geminiStatus = 'مفتاح Gemini يعمل بنجاح ✅';
          geminiColor = const Color(0xFF10B981);
        });
      } else {
        final err = safeDecode(res.body, {});

        if (!mounted) return;

        setState(() {
          geminiStatus =
              'خطأ (${res.statusCode}): '
              '${err is Map ? err['error'] ?? res.body : res.body}';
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
                    color: Colors.black,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF10B981),
                ),
              ),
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
  double bttsProb = 0;

  double expectedCorners = 0;
  double expectedCards = 0;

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
  String valuePick = '';
  String trapAlert = '';
  String liveInsight = '';

  @override
  void initState() {
    super.initState();
    _analyzeMatch();
  }

  int _factorial(int n) =>
      n <= 1 ? 1 : n * _factorial(n - 1);

  double _poisson(int k, double lambda) {
    if (lambda < 0 || !lambda.isFinite) return 0;
    return (pow(lambda, k) * exp(-lambda)) / _factorial(k);
  }

  // سحب عينة Poisson بطريقة Knuth لمحاكاة الأهداف.
  int _samplePoisson(double lambda, Random rng) {
    if (lambda <= 0) return 0;

    final limit = exp(-lambda);
    int k = 0;
    double product = 1;

    do {
      k++;
      product *= rng.nextDouble();
    } while (product > limit);

    return k - 1;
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
        (widget.match['fixture']['status']['elapsed'] ?? 45) as int;

    double? hGf;
    double? hGa;
    double? aGf;
    double? aGa;

    double marketH = 0;
    double marketD = 0;
    double marketA = 0;

    try {
      final injRes = await cfGet(
        '/injuries?fixture=$fixtureId',
        widget.footballApiKey,
      );

      if (injRes.statusCode == 200) {
        final injuryData = safeDecode(injRes.body, {});
        if (injuryData is Map &&
            injuryData['response'] is List) {
          injuries = injuryData['response'];
        }
      }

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
            item['teams']?['home']?['last_5']?['goals']?['for']
                        ?['average']
                    ?.toString() ??
                '',
          );

          hGa = double.tryParse(
            item['teams']?['home']?['last_5']?['goals']?['against']
                        ?['average']
                    ?.toString() ??
                '',
          );

          aGf = double.tryParse(
            item['teams']?['away']?['last_5']?['goals']?['for']
                        ?['average']
                    ?.toString() ??
                '',
          );

          aGa = double.tryParse(
            item['teams']?['away']?['last_5']?['goals']?['against']
                        ?['average']
                    ?.toString() ??
                '',
          );

          h2hInfo = item['h2h']?.toString() ?? '';
          homeForm = item['homeForm']?.toString() ?? '';
          awayForm = item['awayForm']?.toString() ?? '';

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

    final validStats = [
      hGf,
      hGa,
      aGf,
      aGa,
    ].every(
      (v) => v != null && v.isFinite && v >= 0,
    );

    if (!validStats) {
      if (!mounted) return;

      setState(() {
        analysisDataAvailable = false;
        loadingDetails = false;
        trapAlert =
            'لا تتوفر بيانات أهداف كافية من آخر خمس مباريات لكل فريق. '
            'لن نعرض توقعات رقمية غير موثوقة.';
      });

      return;
    }

    analysisDataAvailable = true;

    final homeAttack =
        (widget.teamWeights[homeId]?['att'] as num?)?.toDouble() ?? 1.0;

    final homeDefense =
        (widget.teamWeights[homeId]?['def'] as num?)?.toDouble() ?? 1.0;

    final awayAttack =
        (widget.teamWeights[awayId]?['att'] as num?)?.toDouble() ?? 1.0;

    final awayDefense =
        (widget.teamWeights[awayId]?['def'] as num?)?.toDouble() ?? 1.0;

    expHomeGoals =
        ((hGf! * homeAttack + aGa! * awayDefense) / 2.0)
            .clamp(0.0, 6.0);

    expAwayGoals =
        ((aGf! * awayAttack + hGa! * homeDefense) / 2.0)
            .clamp(0.0, 6.0);

    double calcHomeLambda = expHomeGoals;
    double calcAwayLambda = expAwayGoals;

    int curH = (widget.match['goals']['home'] ?? 0) as int;
    int curA = (widget.match['goals']['away'] ?? 0) as int;

    if (['1H', '2H', 'HT', 'ET', 'P', 'LIVE'].contains(status)) {
      final remRatio =
          ((90 - elapsed).clamp(5, 90)) / 90.0;

      calcHomeLambda =
          (expHomeGoals * remRatio).clamp(0.0, 6.0);

      calcAwayLambda =
          (expAwayGoals * remRatio).clamp(0.0, 6.0);

      final probMoreGoal =
          (1 - exp(-(calcHomeLambda + calcAwayLambda))) * 100;

      liveInsight =
          '🔴 مباشر (دقيقة $elapsed): احتمال تسجيل هدف إضافي '
          '${probMoreGoal.toStringAsFixed(0)}%';
    } else {
      curH = 0;
      curA = 0;

      liveInsight =
          'التوقع مبني على معدلات الأهداف المتاحة من آخر خمس مباريات.';
    }

    double hWin = 0;
    double drw = 0;
    double aWin = 0;
    double under25 = 0;
    double btts = 0;
    double maxScoreP = -1;

    for (int h = 0; h <= 12; h++) {
      for (int a = 0; a <= 12; a++) {
        final p = _poisson(h, calcHomeLambda) *
            _poisson(a, calcAwayLambda);

        final finalH = curH + h;
        final finalA = curA + a;

        if (finalH > finalA) {
          hWin += p;
        } else if (finalH == finalA) {
          drw += p;
        } else {
          aWin += p;
        }

        if (finalH + finalA <= 2) under25 += p;

        if (finalH > 0 && finalA > 0) btts += p;

        if (p > maxScoreP) {
          maxScoreP = p;
          bestExactScore = '$finalH - $finalA';
        }
      }
    }

    final rng = Random(fixtureId);
    int mcH = 0;
    int mcD = 0;
    int mcA = 0;

    for (int s = 0; s < 5000; s++) {
      final simH =
          curH + _samplePoisson(calcHomeLambda, rng);

      final simA =
          curA + _samplePoisson(calcAwayLambda, rng);

      if (simH > simA) {
        mcH++;
      } else if (simH == simA) {
        mcD++;
      } else {
        mcA++;
      }
    }

    final mcTotal = mcH + mcD + mcA;

    if (mcTotal == 0) {
      if (mounted) {
        setState(() {
          loadingDetails = false;
          analysisDataAvailable = false;
          trapAlert = 'تعذرت محاكاة المباراة.';
        });
      }
      return;
    }

    homeWinProb = mcH / mcTotal * 100;
    drawProb = mcD / mcTotal * 100;
    awayWinProb = mcA / mcTotal * 100;

    over25Prob = (1 - under25) * 100;
    bttsProb = btts * 100;

    final maxProb = max(
      homeWinProb,
      max(drawProb, awayWinProb),
    );

    confidenceScore = maxProb;

    safePick = homeWinProb >= drawProb &&
            homeWinProb >= awayWinProb
        ? 'أعلى احتمال: فوز $homeName'
        : drawProb >= homeWinProb &&
                drawProb >= awayWinProb
            ? 'أعلى احتمال: التعادل'
            : 'أعلى احتمال: فوز $awayName';

    valuePick = safePick;

    // لا نخلط احتمالات السوق مع احتمالات النموذج.
    // المقارنة متاحة فقط عند توفر الاحتمالات الثلاثة.
    if (marketH > 0 && marketD > 0 && marketA > 0) {
      final marketTotal = marketH + marketD + marketA;

      if (marketTotal > 0) {
        final normalizedH = marketH / marketTotal * 100;
        final normalizedD = marketD / marketTotal * 100;
        final normalizedA = marketA / marketTotal * 100;

        if ((normalizedH - homeWinProb).abs() > 18 ||
            (normalizedD - drawProb).abs() > 18 ||
            (normalizedA - awayWinProb).abs() > 18) {
          trapAlert =
              '⚠️ يوجد اختلاف بين احتمالات النموذج واحتمالات السوق.';
        }
      }
    }

    final prefs = await SharedPreferences.getInstance();

    final hist = safeDecode(
      prefs.getString('saved_history'),
      <dynamic>[],
    );

    if (hist is List &&
        !hist.any(
          (item) => item['id'] == fixtureId.toString(),
        )) {
      hist.add({
        'id': fixtureId.toString(),
        'match': '$homeName vs $awayName',
        'predHome': expHomeGoals,
        'predAway': expAwayGoals,
        'learned': false,
        'actual': 'قيد الانتظار',
      });

      await prefs.setString(
        'saved_history',
        json.encode(hist),
      );
    }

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

      final res = await http.post(
        Uri.parse(geminiBase),
        headers: {
          'Content-Type': 'application/json',
        },
        body: json.encode({
          'apiKey': key,
          'request': {
            'contents': [
              {
                'role': 'user',
                'parts': [
                  {'text': prompt}
                ]
              }
            ]
          }
        }),
      );

      final data = safeDecode(res.body, {});

      if (res.statusCode == 200) {
        final rawText =
            data['candidates']?[0]?['content']?['parts']?[0]?['text']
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
              '${data['error']?['message'] ?? res.body}';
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

  Widget _probBar(String title, double val, Color color) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              Text(
                '${val.toStringAsFixed(1)}%',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: color,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: (val / 100).clamp(0.0, 1.0),
              minHeight: 8,
              backgroundColor: Colors.white10,
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ),
        ],
      ),
    );
  }

  Widget _formBadges(String label, String formStr) {
    if (formStr.isEmpty) {
      return const SizedBox.shrink();
    }

    final parts = formStr.split('-');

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
              ? const Color(0xFF10B981)
              : (r == 'L' ? Colors.redAccent : Colors.amber);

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
              r,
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
    @override
  Widget build(BuildContext context) {
    final home = widget.match['teams']['home']['name'];
    final away = widget.match['teams']['away']['name'];
    final syTime = intl.DateFormat('hh:mm a')
        .format(toSyriaTime(widget.match['fixture']['date']));

    return Scaffold(
      appBar: AppBar(
        title: Text('$home 🆚 $away',
            style: const TextStyle(fontSize: 15)),
        backgroundColor: const Color(0xFF0B1222),
        actions: [
          IconButton(
            icon: const Icon(Icons.copy, color: Color(0xFF10B981)),
            tooltip: 'نسخ ملخص التحليل',
            onPressed: () {
              final summary =
                  '⚽ $home 🆚 $away ($syTime)\n'
                  '✅ الخيار الآمن: $safePick\n'
                  '💎 خيار القيمة: $valuePick\n'
                  '🎯 النتيجة الأقرب: $bestExactScore\n'
                  '📊 أعلى احتمال: ${confidenceScore.toStringAsFixed(0)}%';

              Clipboard.setData(ClipboardData(text: summary));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('تم نسخ ملخص التحليل ✅'),
                  backgroundColor: Color(0xFF10B981),
                ),
              );
            },
          ),
        ],
      ),
      body: loadingDetails
          ? const Center(
              child: CircularProgressIndicator(
                  color: Color(0xFF10B981)))
          : !analysisDataAvailable
              ? Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.info_outline,
                            color: Colors.amber, size: 48),
                        const SizedBox(height: 14),
                        const Text(
                          'لا تتوفر بيانات إحصائية كافية لهذه المباراة',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          trapAlert.isNotEmpty
                              ? trapAlert
                              : 'لن يتم عرض توقعات رقمية دون بيانات حقيقية كافية.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              color: Colors.white70, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                )
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (recordsInfo.isNotEmpty ||
                          homeForm.isNotEmpty ||
                          awayForm.isNotEmpty)
                        Card(
                          margin: const EdgeInsets.only(bottom: 10),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14)),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              children: [
                                if (recordsInfo.isNotEmpty)
                                  Text(
                                    recordsInfo,
                                    style: const TextStyle(
                                      color: Color(0xFF38BDF8),
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                if (homeForm.isNotEmpty ||
                                    awayForm.isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 12,
                                    runSpacing: 6,
                                    alignment: WrapAlignment.center,
                                    children: [
                                      _formBadges('المضيف', homeForm),
                                      _formBadges('الضيف', awayForm),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),

                      if (trapAlert.isNotEmpty)
                        Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.redAccent.withOpacity(0.15),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.redAccent),
                          ),
                          child: Text(
                            trapAlert,
                            style: const TextStyle(
                              color: Colors.redAccent,
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                            ),
                          ),
                        ),

                      Row(
                        children: [
                          Expanded(
                            child: Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: const Color(0xFF10B981)
                                    .withOpacity(0.12),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                    color: const Color(0xFF10B981)),
                              ),
                              child: Column(
                                crossAxisAlignment:
                                    CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    '✅ الخيار الآمن',
                                    style: TextStyle(
                                      color: Color(0xFF10B981),
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    safePick,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: Colors.amber.withOpacity(0.12),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: Colors.amber),
                              ),
                              child: Column(
                                crossAxisAlignment:
                                    CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    '💎 خيار القيمة',
                                    style: TextStyle(
                                      color: Colors.amber,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    valuePick,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),

                      const SizedBox(height: 10),

                      Card(
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14)),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  const Expanded(
                                    child: Text(
                                      '📊 الاحتمالات (Poisson + Monte Carlo)',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                        color: Color(0xFF10B981),
                                      ),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF10B981)
                                          .withOpacity(0.15),
                                      borderRadius:
                                          BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      'أعلى احتمال ${confidenceScore.toStringAsFixed(0)}%',
                                      style: const TextStyle(
                                        color: Color(0xFF10B981),
                                        fontWeight: FontWeight.bold,
                                        fontSize: 10,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              _probBar(
                                  'فوز $home',
                                  homeWinProb,
                                  const Color(0xFF10B981)),
                              _probBar(
                                  'التعادل',
                                  drawProb,
                                  Colors.amber),
                              _probBar(
                                  'فوز $away',
                                  awayWinProb,
                                  const Color(0xFF38BDF8)),
                              const Divider(height: 24),
                              Center(
                                child: Text(
                                  'النتيجة الأقرب: $bestExactScore',
                                  style: const TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                                            const SizedBox(height: 10),

                      Card(
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14)),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            children: [
                              const Text(
                                '⚽ مؤشرات الأهداف والركنيات والبطاقات',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                  color: Color(0xFF10B981),
                                ),
                              ),
                              const SizedBox(height: 12),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text('أكثر من 2.5 هدف'),
                                  Text(
                                    '${over25Prob.toStringAsFixed(0)}%',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: Color(0xFF10B981),
                                    ),
                                  ),
                                ],
                              ),
                              const Divider(height: 18),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text('تسجيل الفريقين (BTTS)'),
                                  Text(
                                    '${bttsProb.toStringAsFixed(0)}%',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: Color(0xFF38BDF8),
                                    ),
                                  ),
                                ],
                              ),
                              const Divider(height: 18),
                              const Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text('الركنيات'),
                                  Text(
                                    'غير متاح من المصدر',
                                    style: TextStyle(
                                        color: Colors.amber,
                                        fontSize: 12),
                                  ),
                                ],
                              ),
                              const Divider(height: 18),
                              const Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text('البطاقات'),
                                  Text(
                                    'غير متاح من المصدر',
                                    style: TextStyle(
                                        color: Colors.orangeAccent,
                                        fontSize: 12),
                                  ),
                                ],
                              ),
                              const Divider(height: 18),
                              Text(
                                liveInsight,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Colors.white70,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                      const SizedBox(height: 10),

                      Card(
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14)),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '🏥 الإصابات والغيابات (${injuries.length})',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                  color: Color(0xFF10B981),
                                ),
                              ),
                              const SizedBox(height: 8),
                              injuries.isEmpty
                                  ? const Text(
                                      'لا توجد إصابات مسجلة في بيانات المصدر.',
                                      style: TextStyle(color: Colors.grey),
                                    )
                                  : Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: injuries.map((i) {
                                        final player =
                                            i['player']?['name'] ??
                                                'لاعب غير محدد';
                                        final team =
                                            i['team']?['name'] ??
                                                'فريق غير محدد';
                                        return Padding(
                                          padding:
                                              const EdgeInsets.only(
                                                  bottom: 5),
                                          child: Text('• $player ($team)'),
                                        );
                                      }).toList(),
                                    ),
                            ],
                          ),
                        ),
                      ),

                      const SizedBox(height: 10),

                      Card(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: BorderSide(
                            color: const Color(0xFF10B981)
                                .withOpacity(0.4),
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                '🎙️ تقرير المحلل الرياضي (Gemini AI)',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                  color: Color(0xFF10B981),
                                ),
                              ),
                              const SizedBox(height: 10),
                              if (widget.geminiApiKey.isEmpty)
                                const Text(
                                  'أضف مفتاح Gemini AI من الإعدادات لتفعيل التحليل الذكي.',
                                  style: TextStyle(color: Colors.grey),
                                )
                              else if (loadingAi)
                                const Center(
                                  child: CircularProgressIndicator(
                                      color: Color(0xFF10B981)),
                                )
                              else
                                Text(
                                  aiPunditAnalysis,
                                  style: const TextStyle(height: 1.6),
                                ),
                            ],
                          ),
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
  final Map<String, dynamic> teamWeights;

  const HistoryScreen({
    super.key,
    required this.history,
    required this.teamWeights,
  });

  @override
  Widget build(BuildContext context) {
    final completed =
        history.where((h) => h['learned'] == true).toList();

    int correctWinners = 0;

    for (final item in completed) {
      final predHome =
          (item['predHome'] as num?)?.round();
      final predAway =
          (item['predAway'] as num?)?.round();

      final parts = item['actual']
          .toString()
          .split('-')
          .map((e) => int.tryParse(e.trim()))
          .toList();

      if (predHome != null &&
          predAway != null &&
          parts.length == 2 &&
          parts[0] != null &&
          parts[1] != null) {
        final actualHome = parts[0]!;
        final actualAway = parts[1]!;

        if ((predHome > predAway &&
                actualHome > actualAway) ||
            (predHome < predAway &&
                actualHome < actualAway) ||
            (predHome == predAway &&
                actualHome == actualAway)) {
          correctWinners++;
        }
      }
    }

    final accuracy = completed.isEmpty
        ? 0.0
        : (correctWinners / completed.length) * 100;

    final learnedTeams = teamWeights.values.toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('جدول التقييم والتعلم الذاتي 📊'),
        backgroundColor: const Color(0xFF0B1222),
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            margin: const EdgeInsets.all(12),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFF111A2E),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              children: [
                Text(
                  'دقة اتجاه النتيجة: ${accuracy.toStringAsFixed(1)}%',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF10B981),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'الفرق المتعلمة: ${learnedTeams.length} | '
                  'المباريات المقيمة: ${completed.length}',
                  style: const TextStyle(color: Colors.grey),
                ),
              ],
            ),
          ),

          if (learnedTeams.isNotEmpty)
            SizedBox(
              height: 44,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12),
                itemCount: learnedTeams.length,
                itemBuilder: (ctx, i) {
                  final team = learnedTeams[i];

                  final attValue =
                      (team['att'] as num?)?.toDouble() ?? 1.0;
                  final defValue =
                      (team['def'] as num?)?.toDouble() ?? 1.0;

                  final att =
                      ((attValue - 1.0) * 100).toStringAsFixed(0);
                  final def =
                      ((defValue - 1.0) * 100).toStringAsFixed(0);

                  return Container(
                    margin: const EdgeInsets.only(left: 8),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: const Color(0xFF10B981)
                            .withOpacity(0.4),
                      ),
                    ),
                    child: Center(
                      child: Text(
                        '${team['name'] ?? 'فريق'}: '
                        'هجوم $att% | دفاع $def%',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),

          Expanded(
            child: history.isEmpty
                ? const Center(
                    child: Text('لا توجد توقعات محفوظة بعد.'),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: history.length,
                    itemBuilder: (context, index) {
                      final item =
                          history[history.length - 1 - index];

                      final predHome =
                          (item['predHome'] as num?)?.round() ?? 0;
                      final predAway =
                          (item['predAway'] as num?)?.round() ?? 0;

                      return Card(
                        child: ListTile(
                          title: Text(
                            item['match']?.toString() ??
                                'مباراة غير محددة',
                            style: const TextStyle(
                                fontWeight: FontWeight.bold),
                          ),
                          subtitle: Text(
                            'التوقع: $predHome - $predAway'
                            '  |  الفعلي: ${item['actual'] ?? 'غير متوفر'}',
                          ),
                          trailing: Icon(
                            item['learned'] == true
                                ? Icons.check_circle
                                : Icons.hourglass_bottom,
                            color: item['learned'] == true
                                ? const Color(0xFF10B981)
                                : Colors.amber,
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
