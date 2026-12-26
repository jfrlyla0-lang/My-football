// اختبارات الدوال النقية في lib/main.dart.
// ملاحظة: لم تُشغَّل هذه الاختبارات في بيئة التطوير الحالية (لا يوجد Flutter SDK هنا).
// تُشغَّل بالأمر: flutter test
import 'package:flutter_test/flutter_test.dart';
import 'package:my_football_ai/main.dart';

void main() {
  group('readGoal / validNonNegative', () {
    test('يقبل الأعداد الصحيحة غير السالبة فقط', () {
      expect(readGoal({'home': 2, 'away': 0}, 'home'), 2);
      expect(readGoal({'home': 2, 'away': 0}, 'away'), 0);
      expect(readGoal({'home': null}, 'home'), isNull);
      expect(readGoal({'home': -1}, 'home'), isNull);
      expect(readGoal({'home': 1.5}, 'home'), isNull);
      expect(readGoal({'home': '2'}, 'home'), isNull);
      expect(readGoal(null, 'home'), isNull);
    });

    test('validNonNegative يرفض السالب وغير المنتهي', () {
      expect(validNonNegative(1.25), 1.25);
      expect(validNonNegative(0), 0.0);
      expect(validNonNegative(-0.1), isNull);
      expect(validNonNegative(double.nan), isNull);
      expect(validNonNegative('1'), isNull);
    });
  });

  group('weights', () {
    test('weightOf يعيد 1.0 للإدخال الغائب أو التالف', () {
      expect(weightOf(null, 'att'), 1.0);
      expect(weightOf({'att': 'x'}, 'att'), 1.0);
      expect(weightOf({'att': 1.2}, 'att'), 1.2);
    });

    test('isValidWeightEntry يتطلب att و def رقمين منتهيين', () {
      expect(isValidWeightEntry({'att': 1.0, 'def': 1.0}), isTrue);
      expect(isValidWeightEntry({'att': 1.0}), isFalse);
      expect(isValidWeightEntry({'att': double.infinity, 'def': 1.0}), isFalse);
      expect(isValidWeightEntry('bad'), isFalse);
    });

    test('nudgeWeight يبقى ضمن الحدود ولا يصبح غير منتهٍ', () {
      expect(nudgeWeight(1.0, 1000), kWeightMax);
      expect(nudgeWeight(1.0, -1000), kWeightMin);
      expect(nudgeWeight(1.0, double.nan), 1.0);
    });
  });

  group('Poisson / شبكة الاحتمالات', () {
    test('مجموع pmf قريب من 1', () {
      final pmf = poissonPmf(1.4, 12);
      final sum = pmf.reduce((a, b) => a + b);
      expect(sum, closeTo(1.0, 1e-6));
    });

    test('λ غير صالح يعطي صفراً (لا توقع)', () {
      expect(poissonPmf(double.nan, 12).every((v) => v == 0), isTrue);
      expect(poissonPmf(-1, 12).every((v) => v == 0), isTrue);
    });

    test('الأسواق الثلاثة 1X2 مجموعها 100 بعد التطبيع', () {
      final g = computeGridProbs(1.6, 1.1)!;
      expect(g.home + g.draw + g.away, closeTo(100.0, 1e-6));
      expect(g.under25, inInclusiveRange(0.0, 100.0));
      expect(g.btts, inInclusiveRange(0.0, 100.0));
    });

    test('الحالة المباشرة: هدف متقدم يعطي فوزاً مؤكداً عند λ=0', () {
      final g = computeGridProbs(0, 0, curH: 1, curA: 0)!;
      expect(g.home, closeTo(100.0, 1e-9));
      expect(g.bestScore, '1 - 0');
    });

    test('λ=0 بدون نتيجة سابقة: التعادل 0-0 مؤكد', () {
      final g = computeGridProbs(0, 0)!;
      expect(g.draw, closeTo(100.0, 1e-9));
      expect(g.bestScore, '0 - 0');
      expect(g.under25, closeTo(100.0, 1e-9));
      expect(g.btts, closeTo(0.0, 1e-9));
    });

    test('λ غير صالح يعيد null بدل قيم مزيفة', () {
      expect(computeGridProbs(double.nan, 1.0), isNull);
    });
  });

  group('تحليل التواريخ والأسماء', () {
    test('tryParseSyria يحوّل إلى UTC+3 ويتجاهل التالف', () {
      final t = tryParseSyria('2026-12-27T15:00:00Z');
      expect(t, isNotNull);
      expect(t!.hour, 18);
      expect(tryParseSyria('not a date'), isNull);
      expect(tryParseSyria(null), isNull);
      expect(tryParseSyria('   '), isNull);
    });

    test('safeTeamName يمنع null والنص الفارغ', () {
      expect(safeTeamName(null), '—');
      expect(safeTeamName('   '), '—');
      expect(safeTeamName(' Real '), 'Real');
      expect(safeTeamName(42), '—');
    });
  });

  group('Gemini / الأخطاء', () {
    test('geminiHasCandidates: candidates غير موجودة => فشل', () {
      expect(geminiHasCandidates('{"error":{"message":"x"}}'), isFalse);
      expect(geminiHasCandidates('{}'), isFalse);
      expect(geminiHasCandidates('not json'), isFalse);
      expect(geminiHasCandidates('[]'), isFalse);
    });

    test('geminiHasCandidates: قائمة candidates فارغة => فشل', () {
      expect(geminiHasCandidates('{"candidates":[]}'), isFalse);
      expect(geminiHasCandidates('{"candidates":"x"}'), isFalse);
    });

    test('geminiHasCandidates: مرشح بلا parts صالحة => فشل', () {
      expect(geminiHasCandidates('{"candidates":[{"content":{"parts":[]}}]}'), isFalse);
      expect(geminiHasCandidates('{"candidates":[{"finishReason":"SAFETY"}]}'), isFalse);
    });

    test('geminiHasCandidates: مرشح صالح => نجاح', () {
      const ok = '{"candidates":[{"content":{"parts":[{"text":"مرحبا"}]}}]}';
      expect(geminiHasCandidates(ok), isTrue);
    });

    test('errorMessageFrom يقرأ الشكل الموحّد ويعود إلى النص الافتراضي', () {
      expect(errorMessageFrom({'error': {'message': 'boom'}}, fallback: 'f'), 'boom');
      expect(errorMessageFrom({'error': 'plain'}, fallback: 'f'), 'plain');
      expect(errorMessageFrom({}, fallback: 'f'), 'f');
    });
  });

  group('التخزين الصارم', () {
    test('readStoredStrict: الفارغ افتراضي، والتالف null (لا كتابة فوقه)', () {
      expect(readStoredStrict(null, <dynamic>[], (v) => v is List), <dynamic>[]);
      expect(readStoredStrict('', <dynamic>[], (v) => v is List), <dynamic>[]);
      expect(readStoredStrict('{broken', <dynamic>[], (v) => v is List), isNull);
      expect(readStoredStrict('{}', <dynamic>[], (v) => v is List), isNull);
      expect(readStoredStrict('[1]', <dynamic>[], (v) => v is List), <dynamic>[1]);
    });

    test('withStoreLock ينفّذ العمليات بالترتيب دون تداخل', () async {
      final order = <String>[];
      final a = withStoreLock(() async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        order.add('a');
      });
      final b = withStoreLock(() async {
        order.add('b');
      });
      await Future.wait([a, b]);
      expect(order, ['a', 'b']);
    });
  });

  group('العرض العربي (للعرض فقط)', () {
    test('اسم فريق معروف يُترجم، وغير المعروف يبقى كما هو', () {
      expect(displayTeamName('Liverpool'), 'ليفربول');
      expect(displayTeamName('  Real Madrid '), 'ريال مدريد');
      expect(displayTeamName('Unknown FC'), 'Unknown FC');
      expect(displayTeamName(null), '—');
      expect(displayTeamName('   '), '—');
    });

    test('دوري معروف يُترجم، وغير المعروف يبقى، والفارغ يصبح أخرى', () {
      expect(displayLeagueName('English Premier League'), 'الدوري الإنجليزي الممتاز');
      expect(displayLeagueName('Some League'), 'Some League');
      expect(displayLeagueName(null), 'أخرى');
    });

    test('سطر المباراة المحفوظ يُعرض بالعربية لكل طرف', () {
      expect(displayMatchString('Liverpool vs Arsenal'), 'ليفربول ضد آرسنال');
      expect(displayMatchString('بدون فاصل'), 'بدون فاصل');
    });

    test('الوقت بصيغة 12 ساعة بالعربية ص/م', () {
      expect(formatTimeAr(DateTime(2026, 12, 27, 9, 5)), '09:05 ص');
      expect(formatTimeAr(DateTime(2026, 12, 27, 15, 0)), '03:00 م');
      expect(formatTimeAr(DateTime(2026, 12, 27, 0, 30)), '12:30 ص');
    });
  });
}
