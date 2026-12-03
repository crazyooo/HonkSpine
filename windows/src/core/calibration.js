// All landmark coordinates are normalized to the image. Y grows downwards.
export function median(values) {
  const sorted = values.filter(Number.isFinite).sort((a, b) => a - b);
  if (!sorted.length) return null;
  const mid = Math.floor(sorted.length / 2);
  return sorted.length % 2 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2;
}
const fields = [
  'eyeY',
  'faceHeight',
  'ipd',
  'roll',
  'yaw',
  'neckGap',
  'shoulderTilt',
];
export function baseline(frames) {
  const valid = frames.filter(
    (f) => f && Number.isFinite(f.eyeY) && f.faceHeight > 0
  );
  if (valid.length < 3) throw Error('采样不足，请保持面部在画面中再试一次。');
  return Object.fromEntries(
    fields.map((k) => [k, median(valid.map((f) => f[k]))])
  );
}
export function calibrate(upright, slouch) {
  const drop = slouch.eyeY - upright.eyeY;
  if (drop < 0.015) throw Error('两次坐姿太接近，请再示范一次塌腰。');
  return { upright, slouch, drop: drop * 0.5 };
}
export function selectView(views, frame) {
  if (!views.length || !frame) return null;
  return views.reduce((best, view) =>
    Math.abs(frame.yaw - view.upright.yaw) <
    Math.abs(frame.yaw - best.upright.yaw)
      ? view
      : best
  );
}
export function ipdReliable(history) {
  const last = history.slice(-5);
  if (last.length !== 5 || last.some((v) => !Number.isFinite(v) || v <= 0))
    return false;
  return (Math.max(...last) - Math.min(...last)) / median(last) <= 0.2;
}
export function evaluate(view, frame, history = []) {
  if (!view || !frame) return null;
  const ref = view.upright;
  const relative = (now, base) =>
    base > 0 && Number.isFinite(now) ? now / base - 1 : 0;
  const byHeight = relative(frame.faceHeight, ref.faceHeight);
  const useIPD =
    ref.ipd > 0 &&
    Math.abs(frame.yaw) < 15 &&
    Math.abs(frame.yaw - ref.yaw) < 8 &&
    ipdReliable(history);
  let distance = byHeight;
  if (useIPD) {
    const byEyes = relative(median(history.slice(-5)), ref.ipd);
    distance = frame.faceHeight > 0 ? 0.8 * byHeight + 0.2 * byEyes : byEyes;
  }
  const ratios = {
    slouch: (frame.eyeY - ref.eyeY) / view.drop,
    forward: distance / 0.16,
    tilt: Math.abs(frame.roll - ref.roll) / 12,
    neck: -relative(frame.neckGap, ref.neckGap) / 0.25,
    shoulder:
      Number.isFinite(frame.shoulderTilt) && Number.isFinite(ref.shoulderTilt)
        ? Math.abs(frame.shoulderTilt - ref.shoulderTilt) / 9
        : 0,
  };
  const names = {
    slouch: '塌腰',
    forward: '乌龟颈',
    tilt: '歪头',
    neck: '缩脖',
    shoulder: '高低肩',
  };
  const reasons = Object.keys(ratios)
    .filter((k) => ratios[k] >= 1)
    .map((k) => names[k]);
  return {
    bad: reasons.length > 0,
    reasons,
    ratios,
    reflective: history.length >= 5 && !ipdReliable(history),
  };
}
