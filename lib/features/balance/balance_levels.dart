import 'dart:math' as math;

/// 平衡值 −1（全左）到 1（全右）下左右两侧的实际电平（dB），含各自增益。
///
/// 与原生 `EchoChannelBalance.writeBalanceGains` 同一公式：恒定功率走正余弦声像，
/// 否则只衰减另一侧。完全静音的一侧返回负无穷。
({double left, double right}) balanceLevelsDb(
  double balance, {
  required bool constantPower,
  double leftGainDb = 0,
  double rightGainDb = 0,
}) {
  final b = balance.clamp(-1.0, 1.0);
  final double l, r;
  if (constantPower) {
    final pan = (b + 1) * math.pi / 4;
    l = math.min(1, math.cos(pan) * math.sqrt2);
    r = math.min(1, math.sin(pan) * math.sqrt2);
  } else {
    l = b > 0 ? 1 - b : 1;
    r = b < 0 ? 1 + b : 1;
  }
  double db(double x, double gain) =>
      x <= 1e-4 ? double.negativeInfinity : 20 * math.log(x) / math.ln10 + gain;
  return (left: db(l, leftGainDb), right: db(r, rightGainDb));
}

/// 带符号的 dB 读数：`0`、`+1.5`、`−3.0`、`−∞`。
String formatDb(double v, {bool plus = true}) {
  if (v == double.negativeInfinity) return '−∞';
  final s = v.abs().toStringAsFixed(1);
  if (s == '0.0') return '0';
  return v < 0 ? '−$s' : (plus ? '+$s' : s);
}
