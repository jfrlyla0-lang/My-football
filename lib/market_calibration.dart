import 'dart:math';

/// معايرة أسواق الأهداف وBTTS.
/// المعاملات مدرّبة على Dataset A فقط.
double calibrateProbability(
  double probability,
  double intercept,
  double slope,
) {
  final p = (probability / 100.0)
      .clamp(0.000001, 0.999999)
      .toDouble();

  final logit = log(p / (1.0 - p));
  final x = intercept + slope * logit;

  final calibrated = x >= 0
      ? 1.0 / (1.0 + exp(-x))
      : exp(x) / (1.0 + exp(x));

  return (calibrated * 100.0)
      .clamp(0.0, 100.0)
      .toDouble();
}

class CalibratedGoalMarkets {
  const CalibratedGoalMarkets({
    required this.over15,
    required this.under15,
    required this.over25,
    required this.under25,
    required this.over35,
    required this.under35,
    required this.over45,
    required this.under45,
    required this.btts,
  });

  final double over15;
  final double under15;
  final double over25;
  final double under25;
  final double over35;
  final double under35;
  final double over45;
  final double under45;
  final double btts;
}

CalibratedGoalMarkets calibrateGoalMarkets({
  required double over15,
  required double over25,
  required double over35,
  required double over45,
  required double btts,
}) {
  final o15 = calibrateProbability(
    over15, 0.8420227222694169, 0.34332347712951855);
  final o25 = calibrateProbability(
    over25, 0.39255617427521794, 0.20901217283462184);
  final o35 = calibrateProbability(
    over35, -0.22134054219774232, 0.45888457907489055);
  final o45 = calibrateProbability(
    over45, -0.8569928963916738, 0.33012910563187897);
  final b = calibrateProbability(
    btts, 0.2611626550911554, 0.03026646322150737);

  return CalibratedGoalMarkets(
    over15: o15,
    under15: 100.0 - o15,
    over25: o25,
    under25: 100.0 - o25,
    over35: o35,
    under35: 100.0 - o35,
    over45: o45,
    under45: 100.0 - o45,
    btts: b,
  );
}
