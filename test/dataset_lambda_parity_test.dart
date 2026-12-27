// اختبار تطابق λ والشبكة على مدخلات الفترة A فقط.
// lambda_inputs_A.json يُولَّد داخل CI من ملف A، ولا يُرفع إلى المستودع.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import '../lib/main.dart';

void main() {
  final data = jsonDecode(
    File('test/lambda_inputs_A.json').readAsStringSync(),
  ) as Map<String, dynamic>;

  final rows = (data['rows'] as List).cast<Map<String, dynamic>>();

  const eps = 1e-12;
  const epsP = 1e-9;

  test('ملف A ليس فارغاً وكل المعرّفات نصوص', () {
    expect(rows, isNotEmpty);
    expect(rows.every((r) => r['id'] is String), isTrue);
    expect(data['source'], 'A');
  });

  for (final r in rows) {
    final id = r['id'] as String;

    test('λ والشبكة مطابقان للمرجع: $id', () {
      double p(String s) => double.parse(s);

      final lam = preMatchLambda(
        hGf: p(r['hGf'] as String),
        hGa: p(r['hGa'] as String),
        aGf: p(r['aGf'] as String),
        aGa: p(r['aGa'] as String),
        hAtt: 1.0,
        hDef: 1.0,
        aAtt: 1.0,
        aDef: 1.0,
      )!;

      expect(
        (lam.home - (r['expH'] as num).toDouble()).abs() < eps,
        isTrue,
      );

      expect(
        (lam.away - (r['expA'] as num).toDouble()).abs() < eps,
        isTrue,
      );

      // مسار الحفظ: سقف 6 على كل قيمة.
      final lh = lam.home.clamp(0.0, 6.0).toDouble();
      final la = lam.away.clamp(0.0, 6.0).toDouble();

      for (final entry in [
        [12, r['probs12'] as Map<String, dynamic>],
        [20, r['probs20'] as Map<String, dynamic>],
      ]) {
        final maxK = entry[0] as int;
        final e = entry[1] as Map<String, dynamic>;

        final g = computeGridProbs(
          lh,
          la,
          maxK: maxK,
        )!;

        expect(
          (g.home - (e['home'] as num).toDouble()).abs() < epsP,
          isTrue,
          reason: 'home maxK=$maxK',
        );

        expect(
          (g.draw - (e['draw'] as num).toDouble()).abs() < epsP,
          isTrue,
          reason: 'draw maxK=$maxK',
        );

        expect(
          (g.away - (e['away'] as num).toDouble()).abs() < epsP,
          isTrue,
          reason: 'away maxK=$maxK',
        );

        expect(
          (g.over25 - (e['over25'] as num).toDouble()).abs() < epsP,
          isTrue,
          reason: 'over25 maxK=$maxK',
        );

        expect(
          (g.btts - (e['btts'] as num).toDouble()).abs() < epsP,
          isTrue,
          reason: 'btts maxK=$maxK',
        );
      }
    });
  }
}
