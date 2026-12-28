// اختبار Dart. لم يُشغَّل: يحتاج Flutter SDK واسم الحزمة من pubspec.yaml (انظر RUN_DART_TESTS.md).
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
// BLOCKED: استبدل PACKAGE باسم الحزمة من pubspec.yaml ثم شغّل flutter test.
import 'package:my_football_ai/main.dart';

void main() {
  final golden = jsonDecode(File('test/golden_vectors.json').readAsStringSync()) as Map<String, dynamic>;
  const eps = 1e-9;
  bool near(double a, double b) => (a - b).abs() <= eps;

  // 1) مطابقة golden عند maxK=12 (الإعداد الحالي)
  for (final c in golden['grid'] as List) {
    final e = c['expected'] as Map<String, dynamic>;
    test('golden grid ${c['name']}', () {
      final g = computeGridProbs((c['lh'] as num).toDouble(), (c['la'] as num).toDouble(),
          curH: (c['curH'] ?? 0) as int, curA: (c['curA'] ?? 0) as int, maxK: 12)!;
      expect(near(g.home, (e['home'] as num).toDouble()), isTrue);
      expect(near(g.draw, (e['draw'] as num).toDouble()), isTrue);
      expect(near(g.away, (e['away'] as num).toDouble()), isTrue);
      expect(near(g.over25, (e['over25'] as num).toDouble()), isTrue);
      expect(near(g.btts, (e['btts'] as num).toDouble()), isTrue);
      expect(g.bestScore, e['bestScore']);
    });
  }

  // 2) صلاحية الاحتمالات عند maxK=12 و20 لحالات عادية ومرتفعة
  const cases = [
    [0.0, 0.0], [0.5, 1.2], [1.35, 1.10], [2.2, 1.6], [4.0, 4.0], [6.0, 6.0], [9.0, 2.0], [12.0, 3.0], [15.0, 15.0],
  ];
  for (final k in [12, 20]) {
    for (final c in cases) {
      test('validity maxK=$k λ=${c[0]},${c[1]}', () {
        final g = computeGridProbs(c[0], c[1], maxK: k);
        expect(g, isNotNull);
        final v = [g!.home, g.draw, g.away, g.under15, g.over15, g.under25, g.over25, g.under35, g.over35,
          g.under45, g.over45, g.doubleChance1X, g.doubleChanceX2, g.doubleChance12, g.btts];
        for (final x in v) {
          expect(x.isFinite, isTrue);
          expect(x >= -eps && x <= 100 + eps, isTrue);
        }
        expect(near(g.home + g.draw + g.away, 100), isTrue);
        expect(near(g.under25 + g.over25, 100), isTrue);
      });
    }
  }

  // 3) مدخلات غير صالحة تُرجع null
  for (final c in golden['invalid'] as List) {
    test('invalid ${c['name']} returns null', () {
      // JSON لا يحمل NaN: يُسجَّل كـ null، ونعيده هنا إلى NaN.
      double readD(dynamic v) => v == null ? double.nan : (v as num).toDouble();
      expect(computeGridProbs(readD(c['lh']), readD(c['la'])), isNull);
    });
  }
}
