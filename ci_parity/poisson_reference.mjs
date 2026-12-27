// مرجع JS مطابق حرفياً لـ main.dart: poissonPmf و computeGridProbs ومعادلة λ.
// الوحدات: كل النسب 0–100 كما في Dart. لا تُعدَّل أي معادلة هنا دون تعديل Dart بالمثل.

export const MAX_K = 12; // كما في computeGridProbs

export function poissonPmf(lambda, maxK = MAX_K) {
  const out = new Array(maxK + 1).fill(0);
  if (!Number.isFinite(lambda) || lambda < 0) return out;
  let p = Math.exp(-lambda);
  out[0] = p;
  for (let k = 1; k <= maxK; k++) {
    p = p * lambda / k;
    out[k] = p;
  }
  return out;
}

// معادلة λ من _HomeScreenState: نصف مجموع (هجوم الفريق × دفاع الخصم).
// الأوزان المعطّلة تُمرَّر كـ 1.0 (محايد)، كما تفعل weightOf عند غياب الإدخال.
export function lambdas({ hGf, hGa, aGf, aGa, attH = 1, defH = 1, attA = 1, defA = 1 }) {
  const expH = (hGf * attH + aGa * defA) / 2.0;
  const expA = (aGf * attA + hGa * defH) / 2.0;
  return { expH, expA };
}

// computeGridProbs من Dart، بنفس ترتيب العمليات. يُرجع null إن كانت البيانات غير صالحة.
export function computeGridProbs(lambdaH, lambdaA, { curH = 0, curA = 0, maxK = MAX_K } = {}) {
  const pH = poissonPmf(lambdaH, maxK);
  const pA = poissonPmf(lambdaA, maxK);
  let hWin = 0, drw = 0, aWin = 0, under15 = 0, under25 = 0, under35 = 0, under45 = 0, btts = 0, total = 0;
  let maxP = -1, bestH = curH, bestA = curA;
  for (let h = 0; h <= maxK; h++) {
    for (let a = 0; a <= maxK; a++) {
      const p = pH[h] * pA[a];
      total += p;
      const fh = curH + h, fa = curA + a;
      if (fh > fa) hWin += p; else if (fh === fa) drw += p; else aWin += p;
      const tg = fh + fa;
      if (tg <= 1) under15 += p;
      if (tg <= 2) under25 += p;
      if (tg <= 3) under35 += p;
      if (tg <= 4) under45 += p;
      if (fh > 0 && fa > 0) btts += p;
      if (p > maxP) { maxP = p; bestH = fh; bestA = fa; }
    }
  }
  if (!Number.isFinite(total) || total <= 0) return null;
  const pc = x => x / total * 100;
  return {
    home: pc(hWin), draw: pc(drw), away: pc(aWin),
    under15: pc(under15), over15: 100 - pc(under15),
    under25: pc(under25), over25: 100 - pc(under25),
    under35: pc(under35), over35: 100 - pc(under35),
    under45: pc(under45), over45: 100 - pc(under45),
    doubleChance1X: (hWin + drw) / total * 100,
    doubleChanceX2: (drw + aWin) / total * 100,
    doubleChance12: (hWin + aWin) / total * 100,
    btts: pc(btts),
    bestScore: `${bestH} - ${bestA}`,
    rawMass: total, // للتشخيص فقط: كتلة الشبكة قبل التطبيع
  };
}
