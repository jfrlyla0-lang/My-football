// اختبارات معادلة λ قبل المباراة. لا تُشغَّل قبل تطبيق الاستخراج في main.dart (انظر PROPOSED_main_dart_change.md).
import 'package:flutter_test/flutter_test.dart';
// BLOCKED: يُستبدل PACKAGE باسم الحزمة من pubspec.yaml أثناء CI.
import 'package:my_football_ai/main.dart';

void main() {
  extraChecks();
  settlementChecks();
  pauseChecks();
  const eps = 1e-12;

  group('preMatchLambda: الأوزان المحايدة', () {
    test('يطابق الحساب اليدوي', () {
      // λH = (hGf + aGa)/2 = (1.8 + 1.4)/2 = 1.6 ; λA = (aGf + hGa)/2 = (1.2 + 1.0)/2 = 1.1
      final l = preMatchLambda(hGf: 1.8, hGa: 1.0, aGf: 1.2, aGa: 1.4,
          hAtt: 1, hDef: 1, aAtt: 1, aDef: 1)!;
      expect((l.home - 1.6).abs() < eps, isTrue);
      expect((l.away - 1.1).abs() < eps, isTrue);
    });
  });

  group('preMatchLambda: الأوزان المخزّنة', () {
    test('كل وزن يُستخدم في موضعه الصحيح', () {
      // hAtt يضرب hGf، وaDef يضرب aGa، وaAtt يضرب aGf، وhDef يضرب hGa
      const hGf = 2.0, hGa = 3.0, aGf = 5.0, aGa = 7.0;
      const hAtt = 1.1, hDef = 0.9, aAtt = 0.8, aDef = 1.2;
      final l = preMatchLambda(hGf: hGf, hGa: hGa, aGf: aGf, aGa: aGa,
          hAtt: hAtt, hDef: hDef, aAtt: aAtt, aDef: aDef)!;
      expect((l.home - (hGf * hAtt + aGa * aDef) / 2.0).abs() < eps, isTrue);
      expect((l.away - (aGf * aAtt + hGa * hDef) / 2.0).abs() < eps, isTrue);
    });

    test('تبديل الهجوم والدفاع يغيّر النتيجة (يكشف الخلط بين الأدوار)', () {
      final a = preMatchLambda(hGf: 2, hGa: 3, aGf: 5, aGa: 7,
          hAtt: 1.2, hDef: 0.8, aAtt: 1.0, aDef: 1.0)!;
      final b = preMatchLambda(hGf: 2, hGa: 3, aGf: 5, aGa: 7,
          hAtt: 0.8, hDef: 1.2, aAtt: 1.0, aDef: 1.0)!;
      expect((a.home - b.home).abs() > 1e-6, isTrue);
    });
  });

  group('preMatchLambda: مدخلات ناقصة', () {
    test('أي متوسط ناقص يُرجع null', () {
      expect(preMatchLambda(hGf: null, hGa: 1, aGf: 1, aGa: 1,
          hAtt: 1, hDef: 1, aAtt: 1, aDef: 1), isNull);
      expect(preMatchLambda(hGf: 1, hGa: 1, aGf: 1, aGa: null,
          hAtt: 1, hDef: 1, aAtt: 1, aDef: 1), isNull);
    });
  });

  group('readAverageFrom: قراءة الاستجابة', () {
    final item = {
      'teams': {
        'home': {'last_5': {'goals': {'for': {'average': '1.800'}, 'against': {'average': '1.000'}}}},
      },
    };
    test('يقرأ المتوسط النصي', () {
      expect(readAverageFrom(item, ['teams', 'home', 'last_5', 'goals', 'for', 'average']), 1.8);
    });
    test('مسار غائب يُرجع null', () {
      expect(readAverageFrom(item, ['teams', 'away', 'last_5', 'goals', 'for', 'average']), isNull);
    });
    test('قيمة سالبة أو غير رقمية تُرجع null', () {
      final bad = {'teams': {'home': {'last_5': {'goals': {'for': {'average': '-1'}}}}}};
      final nan = {'teams': {'home': {'last_5': {'goals': {'for': {'average': 'abc'}}}}}};
      expect(readAverageFrom(bad, ['teams', 'home', 'last_5', 'goals', 'for', 'average']), isNull);
      expect(readAverageFrom(nan, ['teams', 'home', 'last_5', 'goals', 'for', 'average']), isNull);
    });
  });

  group('weightOf: الإدخال الغائب أو التالف', () {
    test('يعطي 1.0', () {
      expect(weightOf(null, 'att'), 1.0);
      expect(weightOf({'att': 'x'}, 'att'), 1.0);
      expect(weightOf({'att': 1.3}, 'att'), 1.3);
    });
  });
}

// ---- إضافات: وضع الأوزان وتعطيل التعلم ----
void extraChecks() {
  group('effectiveWeight: الوضع المحايد', () {
    test('kUseLearnedWeights معطّل', () {
      expect(kUseLearnedWeights, isFalse);
    });
    test('يعيد 1.0 حتى لو كان الوزن المخزّن مختلفاً، والمخزّن لا يُمسّ', () {
      final stored = {'att': 1.3, 'def': 0.8};
      expect(effectiveWeight(stored, 'att'), 1.0);
      expect(effectiveWeight(stored, 'def'), 1.0);
      expect(stored['att'], 1.3);
      expect(stored['def'], 0.8);
    });
    test('الإدخال الغائب يعطي 1.0 أيضاً', () {
      expect(effectiveWeight(null, 'att'), 1.0);
    });
  });

  group('التعلم الذاتي', () {
    test('مُعطّل', () {
      expect(kSelfLearningEnabled, isFalse);
    });
  });
}

void settlementChecks() {
  group('قائمة التسوية', () {
    test('التسوية FT فقط', () {
      expect(kSettleableStatuses, {'FT'});
    });
    test('AET وPEN لا تُسوَّيان بالنتيجة الكاملة', () {
      expect(kSettleableStatuses.contains('AET'), isFalse);
      expect(kSettleableStatuses.contains('PEN'), isFalse);
    });
    test('قائمة العرض ما زالت تشمل AET وPEN كما كانت', () {
      expect(kFinishedStatuses, {'FT', 'AET', 'PEN'});
    });
  });
}

void pauseChecks() {
  group('إيقاف التسوية المؤقت', () {
    test('التسوية متوقفة بالكامل', () {
      expect(kSettlementEnabled, isFalse);
    });
  });
}
