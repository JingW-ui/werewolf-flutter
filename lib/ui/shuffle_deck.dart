import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/role.dart';

/// 玩家端与上帝端共用的洗牌动画。
/// 共 6 套编舞：
/// 0 交叉瀑布+螺旋漩涡，1 交错瀑布+扇面翻花，2 星环漫游+双环对流，
/// 3 螺旋龙卷+放射星爆，4 双塔对切+横波翻花，5 摩天轮翻转+脉冲星环。
const int kShuffleVariantCount = 6;

int _mix32(int x) {
  x &= 0xFFFFFFFF;
  x = ((x ^ (x >> 16)) * 0x45d9f3b) & 0xFFFFFFFF;
  x = ((x ^ (x >> 16)) * 0x45d9f3b) & 0xFFFFFFFF;
  return (x ^ (x >> 16)) & 0xFFFFFFFF;
}

/// 用玩家「帮上帝洗牌」的事件 id 生成确定性随机编舞；
/// 玩家端与上帝端拿到同一个 cheer id，因此两端播放的是同一套动画。
int shuffleVariantForId(int id) {
  if (id <= 0) return 0;
  return _mix32(id) % kShuffleVariantCount;
}

int randomShuffleVariant([math.Random? rng, int? avoid]) {
  final r = rng ?? math.Random();
  if (kShuffleVariantCount <= 1) return 0;
  if (avoid == null) return r.nextInt(kShuffleVariantCount);
  final a = avoid % kShuffleVariantCount;
  final v = r.nextInt(kShuffleVariantCount - 1);
  return v >= a ? v + 1 : v;
}

class ShufflePose {
  const ShufflePose({
    required this.x,
    required this.y,
    required this.rotZ,
    required this.rotY,
    required this.rotX,
    required this.scale,
    required this.depth,
    required this.glow,
  });

  final double x;
  final double y;
  final double rotZ;
  final double rotY;
  final double rotX;
  final double scale;
  final double depth;
  final double glow;
}

double _clamp01(double v) => v < 0 ? 0 : (v > 1 ? 1 : v);
double _lerp(double a, double b, double t) => a + (b - a) * t;
double _easeInOut(double t) => Curves.easeInOutCubic.transform(_clamp01(t));
double _easeOut(double t) => Curves.easeOutCubic.transform(_clamp01(t));

ShufflePose _lerpPose(ShufflePose a, ShufflePose b, double t) => ShufflePose(
  x: _lerp(a.x, b.x, t),
  y: _lerp(a.y, b.y, t),
  rotZ: _lerp(a.rotZ, b.rotZ, t),
  rotY: _lerp(a.rotY, b.rotY, t),
  rotX: _lerp(a.rotX, b.rotX, t),
  scale: _lerp(a.scale, b.scale, t),
  depth: _lerp(a.depth, b.depth, t),
  glow: _lerp(a.glow, b.glow, t),
);

ShufflePose _fanPose(
  int i,
  double w,
  double h,
  double cw, {
  required double sx,
  required double sy,
  required double tilt,
  bool mirrored = false,
  double scale = 1,
}) {
  final side = i < 5 ? -1.0 : 1.0;
  final lane = (i % 5) - 2.0;
  final split = mirrored ? -side : side;
  return ShufflePose(
    x: split * w * 0.175 * sx + lane * cw * 0.02,
    y: lane * h * 0.1175 * sy,
    rotZ: (lane * 0.05 + split * 0.05) * tilt,
    rotY: 0,
    rotX: 0,
    scale: scale,
    depth: i * 0.02,
    glow: 0,
  );
}

ShufflePose _settlePose(int i, double p, double cw, double ch) {
  final settle = _easeOut((p - 0.945) / 0.055);
  return ShufflePose(
    x: (i - 4.5) * cw * 0.012,
    y: (i - 4.5) * ch * 0.006,
    rotZ: (i - 4.5) * 0.022,
    rotY: 0,
    rotX: 0,
    scale: 1.02 - 0.02 * settle,
    depth: i * 0.02,
    glow: (1 - settle) * 0.8,
  );
}

ShufflePose _collapsePose(
  int i,
  double d,
  ShufflePose start,
  double w,
  double h,
  double cw,
  double ch,
) {
  final de = _easeInOut(d);
  final deckX = (i - 4.5) * cw * 0.012;
  final deckY = (i - 4.5) * ch * 0.006;
  final deckRot = (i - 4.5) * 0.022;
  const twoPi = math.pi * 2;
  final startRot =
      start.rotZ - ((start.rotZ - deckRot) / twoPi).roundToDouble() * twoPi;
  final arc = math.sin(math.pi * d);
  return ShufflePose(
    x: _lerp(start.x, deckX, de),
    y: _lerp(start.y, deckY, de) + arc * math.sin(start.rotZ) * h * 0.02,
    rotZ: _lerp(startRot, deckRot, de),
    rotY: start.rotY * (1 - de),
    rotX: start.rotX * (1 - de),
    scale: _lerp(start.scale, 1.02, de) + 0.06 * arc,
    depth: _lerp(start.depth, i * 0.02, de),
    glow: (1 - de) * start.glow + arc * 0.8 + de * 0.8,
  );
}

// ---------------- 编舞 0：交叉瀑布 + 螺旋漩涡 ----------------

double _ringAngle(int i, double u) =>
    -math.pi / 2 + i * math.pi * 0.2 + u * math.pi * 2 * 1.35;

ShufflePose _ringPose(int i, double u, double w, double h) {
  final angle = _ringAngle(i, u);
  final rp = 1 + 0.075 * math.sin(u * math.pi * 3 + i * 0.7);
  final x = math.cos(angle) * w * 0.285 * rp;
  final y = math.sin(angle) * h * 0.270 * rp;
  final rotZ = angle + math.pi / 2 + math.sin(u * math.pi * 4 + i * 0.5) * 0.16;
  final rotY = math.sin(u * math.pi * 4 + i * 0.6) * 0.62;
  final rotX = math.sin(u * math.pi * 2 + i * 0.4) * 0.12;
  final scale = 0.93 + 0.08 * math.sin(u * math.pi * 4 + i * 0.8);
  final depth = 0.5 + 0.5 * math.sin(angle);
  final glow = 0.4 + 0.6 * (0.5 + 0.5 * math.sin(u * math.pi * 2 + i * 0.3));
  return ShufflePose(
    x: x,
    y: y,
    rotZ: rotZ,
    rotY: rotY,
    rotX: rotX,
    scale: scale,
    depth: depth,
    glow: glow,
  );
}

ShufflePose _vortexPoseAt(
  int i,
  double p,
  double w,
  double h,
  double cw,
  double ch,
) {
  final side = i < 5 ? -1.0 : 1.0;
  final lane = (i % 5) - 2.0;

  // ① 蓄势展开：两叠牌向四周撑开。
  if (p < 0.11) {
    final a = _easeOut(p / 0.11);
    return _fanPose(
      i,
      w,
      h,
      cw,
      sx: 1 + 0.12 * a,
      sy: 1 + 0.07 * a,
      tilt: 1 + 0.35 * a,
    );
  }

  // ② 交叉瀑布：左右两叠交替飞越中心，带 3D 翻转与弧线。
  if (p < 0.455) {
    final step = i < 5 ? i * 2 : (i - 5) * 2 + 1;
    final b0 = 0.11 + step * 0.011;
    final q = _clamp01((p - b0) / 0.245);
    final from = _fanPose(i, w, h, cw, sx: 1.12, sy: 1.07, tilt: 1.35);
    final to = _fanPose(
      i,
      w,
      h,
      cw,
      sx: 1.07,
      sy: 1.04,
      tilt: 1.20,
      mirrored: true,
    );
    if (q <= 0) return from;
    final qe = _easeInOut(q);
    final arc = math.sin(math.pi * q);
    return ShufflePose(
      x: _lerp(from.x, to.x, qe),
      y:
          _lerp(from.y, to.y, qe) -
          side * arc * h * 0.095 +
          arc * lane * h * 0.006,
      rotZ: _lerp(from.rotZ, to.rotZ, qe) + side * arc * 0.55,
      rotY: side * q * math.pi * 2,
      rotX: arc * 0.18,
      scale: 1 + 0.10 * arc,
      depth: arc * 1.2 + i * 0.01,
      glow: arc,
    );
  }

  // ③ 螺旋漩涡：10 张牌排成椭圆花环，绕中心旋转约 1.35 圈并上下翻飞。
  if (p < 0.78) {
    final u = _clamp01((p - 0.455) / 0.325);
    final target = _fanPose(
      i,
      w,
      h,
      cw,
      sx: 1.07,
      sy: 1.04,
      tilt: 1.20,
      mirrored: true,
    );
    final ring = _ringPose(i, u, w, h);
    final blend = _easeInOut(_clamp01(u / 0.22));
    return ShufflePose(
      x: _lerp(target.x, ring.x, blend),
      y: _lerp(target.y, ring.y, blend),
      rotZ: _lerp(target.rotZ, ring.rotZ, blend),
      rotY: _lerp(side * math.pi * 2, ring.rotY, blend),
      rotX: ring.rotX * blend,
      scale: _lerp(1.0, ring.scale, blend),
      depth: _lerp(i * 0.01, ring.depth, blend),
      glow: ring.glow * blend,
    );
  }

  // ④ 收拢成牌摞：漩涡向中心坍缩，层层叠起并有一瞬间的放大回弹。
  if (p < 0.945) {
    final d = _clamp01((p - 0.78) / 0.165);
    final de = _easeInOut(d);
    final ring = _ringPose(i, 1, w, h);
    final deckX = (i - 4.5) * cw * 0.012;
    final deckY = (i - 4.5) * ch * 0.006;
    final deckRot = (i - 4.5) * 0.022;
    const twoPi = math.pi * 2;
    final startRot =
        ring.rotZ - ((ring.rotZ - deckRot) / twoPi).roundToDouble() * twoPi;
    final arc = math.sin(math.pi * d);
    return ShufflePose(
      x: _lerp(ring.x, deckX, de),
      y: _lerp(ring.y, deckY, de) + arc * math.sin(_ringAngle(i, 1)) * h * 0.02,
      rotZ: _lerp(startRot, deckRot, de),
      rotY: ring.rotY * (1 - de),
      rotX: ring.rotX * (1 - de),
      scale: _lerp(ring.scale, 1.02, de) + 0.06 * arc,
      depth: _lerp(ring.depth, i * 0.02, de),
      glow: (1 - de) * ring.glow + arc * 0.8,
    );
  }

  // ⑤ 定格：牌摞轻微回落。
  return _settlePose(i, p, cw, ch);
}

// ---------------- 编舞 1：交错瀑布 + 扇面翻花 ----------------

ShufflePose _crossPose(int i, double w, double h, double cw) {
  final side = i < 5 ? -1.0 : 1.0;
  final lane = (i % 5) - 2.0;
  return ShufflePose(
    x: -side * w * 0.085 + lane * cw * 0.030,
    y: side * h * 0.035 + lane * h * 0.075,
    rotZ: -side * 0.36 + lane * 0.075,
    rotY: 0,
    rotX: side * 0.08,
    scale: 1.0 + 0.02 * (2 - lane.abs()),
    depth: 0.40 + lane * 0.10 + (side > 0 ? 0.35 : 0) + i * 0.01,
    glow: 0.25,
  );
}

ShufflePose _wideWavePose(
  int i,
  double u,
  double w,
  double h,
  double cw,
  double ch,
) {
  final lane = i - 4.5;
  final env = math.sin(math.pi * u);
  return ShufflePose(
    x:
        lane * cw * 0.145 +
        math.sin(math.pi * 3 * u + i * 0.5) * cw * 0.05 * env,
    y:
        lane * ch * 0.026 +
        math.sin(math.pi * 2 * u + i * 0.6) * h * 0.065 * env,
    rotZ: lane * 0.048 + math.sin(math.pi * 4 * u + i * 0.7) * 0.20 * env,
    rotY: math.sin(math.pi * 3 * u + i * 0.45) * 0.85 * env,
    rotX: math.cos(math.pi * 2 * u + i * 0.35) * 0.22 * env,
    scale: 1 + 0.07 * env * math.sin(math.pi * 2 * u + i * 0.8),
    depth: 0.50 + 0.45 * math.sin(math.pi * u + i * 0.42),
    glow: 0.35 + 0.55 * (0.5 + 0.5 * math.sin(math.pi * 4 * u + i * 0.3)) * env,
  );
}

ShufflePose _rifflePoseAt(
  int i,
  double p,
  double w,
  double h,
  double cw,
  double ch,
) {
  final side = i < 5 ? -1.0 : 1.0;
  final lane = (i % 5) - 2.0;

  // ① 两叠牌蓄势展开。
  if (p < 0.12) {
    final a = _easeOut(p / 0.12);
    return _fanPose(
      i,
      w,
      h,
      cw,
      sx: 1 + 0.12 * a,
      sy: 1 + 0.07 * a,
      tilt: 1 + 0.35 * a,
    );
  }

  // ② 交错瀑布：左右两组牌依次飞越中心，交换位置并自转一圈。
  if (p < 0.50) {
    final step = i < 5 ? i * 2 : (i - 5) * 2 + 1;
    final b0 = 0.12 + step * 0.009;
    final q = _clamp01((p - b0) / 0.255);
    final from = _fanPose(i, w, h, cw, sx: 1.12, sy: 1.07, tilt: 1.35);
    final to = _crossPose(i, w, h, cw);
    if (q <= 0) return from;
    final qe = _easeInOut(q);
    final arc = math.sin(math.pi * q);
    return ShufflePose(
      x: _lerp(from.x, to.x, qe),
      y:
          _lerp(from.y, to.y, qe) -
          side * arc * h * 0.082 +
          arc * lane * h * 0.006,
      rotZ: _lerp(from.rotZ, to.rotZ, qe) + side * arc * 0.48,
      rotY: side * q * math.pi * 2,
      rotX: arc * 0.22,
      scale: _lerp(1, to.scale, qe) + 0.09 * arc,
      depth: arc * 1.15 + i * 0.01,
      glow: arc,
    );
  }

  // ③ 扇面翻花：交叉后的牌列横向铺开成宽扇，波浪式翻转。
  if (p < 0.78) {
    final u = _clamp01((p - 0.50) / 0.28);
    final cross = _crossPose(i, w, h, cw);
    final wave = _wideWavePose(i, u, w, h, cw, ch);
    final blend = _easeInOut(_clamp01(u / 0.30));
    return _lerpPose(cross, wave, blend);
  }

  // ④ 宽扇收拢成牌摞。
  if (p < 0.945) {
    final d = _clamp01((p - 0.78) / 0.165);
    final start = _wideWavePose(i, 1, w, h, cw, ch);
    return _collapsePose(i, d, start, w, h, cw, ch);
  }

  // ⑤ 定格。
  return _settlePose(i, p, cw, ch);
}

// ---------------- 编舞 2：星环漫游 + 双环对流 ----------------

double _rosetteAngle(int i, double u) {
  final side = i < 5 ? -1.0 : 1.0;
  final lane = (i % 5) - 2.0;
  final start = side < 0 ? math.pi : 0.0;
  return start + lane * 0.22 + u * math.pi * 2 * 0.62;
}

ShufflePose _rosettePose(int i, double u, double w, double h) {
  final angle = _rosetteAngle(i, u);
  final rp = 1 + 0.07 * math.sin(u * math.pi * 3 + i * 0.7);
  final rx = w * 0.29 * rp;
  final ry = h * 0.275 * rp;
  final depth =
      (0.55 +
              0.45 * math.sin(angle) +
              0.12 * math.sin(u * math.pi * 3 + i * 0.4))
          .clamp(0.0, 1.3)
          .toDouble();
  return ShufflePose(
    x: math.cos(angle) * rx,
    y: math.sin(angle) * ry,
    rotZ: angle + math.pi / 2 + math.sin(u * math.pi * 4 + i * 0.5) * 0.22,
    rotY: math.sin(u * math.pi * 3 + i * 0.6) * 0.85,
    rotX: math.cos(angle) * 0.28 + math.sin(u * math.pi * 2 + i * 0.4) * 0.12,
    scale: 0.92 + 0.09 * math.sin(u * math.pi * 4 + i * 0.8),
    depth: depth,
    glow: 0.45 + 0.55 * (0.5 + 0.5 * math.sin(u * math.pi * 4 + i * 0.3)),
  );
}

ShufflePose _helixPose(int i, double v, double w, double h) {
  final side = i < 5 ? -1.0 : 1.0;
  final lane = (i % 5) - 2.0;
  final startAngle = _rosetteAngle(i, 0.60);
  final angle = startAngle + side * v * math.pi * 2 * 1.10;
  final rx = w * 0.265 * (1 + 0.06 * math.sin(v * math.pi * 4 + i * 0.5));
  final ry = h * 0.25 * (1 + 0.06 * math.cos(v * math.pi * 3 + i * 0.3));
  final depth =
      (0.55 + 0.45 * math.sin(angle) + side * 0.08 * math.sin(v * math.pi * 2))
          .clamp(0.0, 1.3)
          .toDouble();
  return ShufflePose(
    x: math.cos(angle) * rx + lane * 0.0,
    y: math.sin(angle) * ry + side * math.sin(v * math.pi) * h * 0.025,
    rotZ:
        angle + math.pi / 2 + side * math.sin(v * math.pi * 3 + i * 0.4) * 0.22,
    rotY: math.sin(angle + v * math.pi * 2 * 0.8) * 0.9,
    rotX: side * math.cos(v * math.pi * 2.5 + i * 0.4) * 0.30,
    scale: 0.90 + 0.12 * math.cos(v * math.pi * 4 + i * 0.7),
    depth: depth,
    glow: 0.4 + 0.6 * (0.5 + 0.5 * math.sin(v * math.pi * 5 + i * 0.35)),
  );
}

ShufflePose _rosetteVortexPoseAt(
  int i,
  double p,
  double w,
  double h,
  double cw,
  double ch,
) {
  // ① 两叠牌蓄势展开。
  if (p < 0.10) {
    final a = _easeOut(p / 0.10);
    return _fanPose(
      i,
      w,
      h,
      cw,
      sx: 1 + 0.12 * a,
      sy: 1 + 0.07 * a,
      tilt: 1 + 0.35 * a,
    );
  }

  // ② 星环漫游：牌从两侧飞向椭圆外环，绕中心滑行约 0.6 圈。
  if (p < 0.44) {
    final u = _clamp01((p - 0.10) / 0.34);
    final from = _fanPose(i, w, h, cw, sx: 1.12, sy: 1.07, tilt: 1.35);
    final ring = _rosettePose(i, u * 0.60, w, h);
    final blend = _easeInOut(_clamp01(u / 0.30));
    return _lerpPose(from, ring, blend);
  }

  // ③ 双环对流：左右两组沿相反方向各公转 1.1 圈，翻面穿过彼此。
  if (p < 0.74) {
    final v = _clamp01((p - 0.44) / 0.30);
    final start = _rosettePose(i, 0.60, w, h);
    final helix = _helixPose(i, v, w, h);
    final blend = _easeInOut(_clamp01(v / 0.28));
    return _lerpPose(start, helix, blend);
  }

  // ④ 双环向中心收拢成牌摞。
  if (p < 0.945) {
    final d = _clamp01((p - 0.74) / 0.205);
    final start = _helixPose(i, 1, w, h);
    return _collapsePose(i, d, start, w, h, cw, ch);
  }

  // ⑤ 定格。
  return _settlePose(i, p, cw, ch);
}

// ---------------- 编舞 3：螺旋龙卷 + 放射星爆 ----------------

/// 10 张牌沿纵向排成龙卷风柱，一边收紧一边绕轴旋转。
ShufflePose _tornadoPose(int i, double u, double w, double h) {
  final lane = (i - 4.5) / 4.5;
  final angle = lane * 1.9 + u * math.pi * 2 * 1.35 + i * 0.18;
  final waist = 0.52 + 0.48 * math.sin(math.pi * (0.12 + 0.88 * u));
  final spread = waist * (0.45 + 0.55 * (0.5 + 0.5 * lane));
  final rx = w * 0.25 * spread;
  return ShufflePose(
    x: math.cos(angle) * rx,
    y: lane * h * 0.24 + math.sin(angle) * h * 0.028,
    rotZ: angle + math.pi / 2 + lane * 0.16,
    rotY: math.sin(angle) * 0.95,
    rotX: math.cos(angle * 0.7 + i * 0.4) * 0.28,
    scale: 0.82 + 0.20 * (0.5 + 0.5 * math.sin(angle + 0.7)),
    depth: 0.50 + 0.45 * math.sin(angle),
    glow: 0.35 + 0.55 * (0.5 + 0.5 * math.sin(u * math.pi * 4 + i * 0.35)),
  );
}

/// 从中心向四周炸开的星爆扇形，每张牌沿自身角度翻飞。
ShufflePose _starburstPose(int i, double u, double w, double h) {
  final base = -math.pi / 2 + i * math.pi * 2 / 10;
  final angle = base + 0.35 * math.sin(u * math.pi * 2 + i * 0.5);
  final burst = math.sin(math.pi * _clamp01(u * 0.82 + 0.09));
  final r = 0.28 + 0.72 * burst;
  final rx = w * 0.29 * r;
  final ry = h * 0.275 * r;
  final flip = math.sin(math.pi * 2 * u + i * 0.6);
  return ShufflePose(
    x: math.cos(angle) * rx,
    y: math.sin(angle) * ry,
    rotZ: angle + math.pi / 2 + flip * 0.28,
    rotY: flip * 1.15,
    rotX: math.sin(math.pi * 2 * u + i * 0.4) * 0.30,
    scale: 0.88 + 0.14 * (0.5 + 0.5 * math.sin(math.pi * 3 * u + i * 0.7)),
    depth: 0.50 + 0.45 * math.sin(angle + u * math.pi),
    glow: 0.40 + 0.60 * (0.5 + 0.5 * math.sin(math.pi * 4 * u + i * 0.3)),
  );
}

ShufflePose _tornadoBurstPoseAt(
  int i,
  double p,
  double w,
  double h,
  double cw,
  double ch,
) {
  // ① 两叠牌蓄势展开。
  if (p < 0.10) {
    final a = _easeOut(p / 0.10);
    return _fanPose(
      i,
      w,
      h,
      cw,
      sx: 1 + 0.12 * a,
      sy: 1 + 0.07 * a,
      tilt: 1 + 0.35 * a,
    );
  }

  // ② 螺旋龙卷：牌沿纵向盘旋收紧，绕中心旋转约 1.35 圈。
  if (p < 0.44) {
    final u = _clamp01((p - 0.10) / 0.34);
    final from = _fanPose(i, w, h, cw, sx: 1.12, sy: 1.07, tilt: 1.35);
    final tornado = _tornadoPose(i, u, w, h);
    final blend = _easeInOut(_clamp01(u / 0.22));
    return _lerpPose(from, tornado, blend);
  }

  // ③ 放射星爆：龙卷风柱从中心炸开成星爆，翻面飞散。
  if (p < 0.74) {
    final u = _clamp01((p - 0.44) / 0.30);
    final start = _tornadoPose(i, 1, w, h);
    final burst = _starburstPose(i, u, w, h);
    final blend = _easeInOut(_clamp01(u / 0.22));
    return _lerpPose(start, burst, blend);
  }

  // ④ 星爆向中心收拢成牌摞。
  if (p < 0.945) {
    final d = _clamp01((p - 0.74) / 0.205);
    final start = _starburstPose(i, 1, w, h);
    return _collapsePose(i, d, start, w, h, cw, ch);
  }

  // ⑤ 定格。
  return _settlePose(i, p, cw, ch);
}

// ---------------- 编舞 4：双塔对切 + 横波翻花 ----------------

/// 左右两列牌像两座牌塔，沿相反方向上下对切交错。
ShufflePose _towerCutPose(
  int i,
  double u,
  double w,
  double h,
  double cw,
  double ch,
) {
  final side = i < 5 ? -1.0 : 1.0;
  final lane = (i % 5) - 2.0;
  final travel = side * (u * 2 - 1);
  final swing = math.sin(math.pi * u);
  return ShufflePose(
    x: side * w * 0.205 * (1 - 0.08 * swing) + lane * cw * 0.048,
    y: travel * h * 0.235 + lane * ch * 0.095,
    rotZ: side * 0.10 + lane * 0.045 + side * swing * 0.16,
    rotY: math.sin(math.pi * 2 * u + i * 0.55) * 0.72,
    rotX: side * swing * 0.24 + lane * 0.04,
    scale: 0.90 + 0.09 * (0.5 + 0.5 * math.sin(math.pi * 2 * u + i * 0.6)),
    depth: 0.45 + 0.35 * math.sin(math.pi * u + i * 0.35),
    glow:
        0.30 + 0.55 * swing * (0.5 + 0.5 * math.sin(math.pi * 3 * u + i * 0.4)),
  );
}

/// 横向铺开的牌带上下起伏，像被风吹过的波浪。
ShufflePose _ribbonWavePose(
  int i,
  double u,
  double w,
  double h,
  double cw,
  double ch,
) {
  final lane = i - 4.5;
  final env = math.sin(math.pi * u);
  return ShufflePose(
    x:
        lane * cw * 0.142 +
        math.sin(u * math.pi * 3 + i * 0.5) * cw * 0.035 * env,
    y: math.sin(u * math.pi * 2 + lane * 0.62) * h * 0.105 + lane * ch * 0.012,
    rotZ: math.cos(u * math.pi * 2 + lane * 0.5) * 0.30 + lane * 0.035,
    rotY:
        math.sin(u * math.pi * 2.5 + i * 0.55) * 0.95 * env +
        math.sin(u * math.pi) * 0.35,
    rotX: math.cos(u * math.pi * 2 + i * 0.45) * 0.28 * env,
    scale: 0.94 + 0.10 * math.sin(u * math.pi * 2 + lane * 0.4),
    depth: 0.50 + 0.40 * math.cos(u * math.pi * 2 + lane * 0.5),
    glow: 0.35 + 0.55 * (0.5 + 0.5 * math.sin(u * math.pi * 4 + i * 0.35)),
  );
}

ShufflePose _towerRibbonPoseAt(
  int i,
  double p,
  double w,
  double h,
  double cw,
  double ch,
) {
  // ① 两叠牌蓄势展开。
  if (p < 0.10) {
    final a = _easeOut(p / 0.10);
    return _fanPose(
      i,
      w,
      h,
      cw,
      sx: 1 + 0.12 * a,
      sy: 1 + 0.07 * a,
      tilt: 1 + 0.35 * a,
    );
  }

  // ② 双塔对切：左右两列牌向相反方向滑动，从彼此身侧交错穿过。
  if (p < 0.44) {
    final u = _clamp01((p - 0.10) / 0.34);
    final from = _fanPose(i, w, h, cw, sx: 1.12, sy: 1.07, tilt: 1.35);
    final tower = _towerCutPose(i, u, w, h, cw, ch);
    final blend = _easeInOut(_clamp01(u / 0.22));
    return _lerpPose(from, tower, blend);
  }

  // ③ 横波翻花：双塔摊开成一条横带，波浪式翻滚。
  if (p < 0.74) {
    final u = _clamp01((p - 0.44) / 0.30);
    final start = _towerCutPose(i, 1, w, h, cw, ch);
    final ribbon = _ribbonWavePose(i, u, w, h, cw, ch);
    final blend = _easeInOut(_clamp01(u / 0.22));
    return _lerpPose(start, ribbon, blend);
  }

  // ④ 横带收拢成牌摞。
  if (p < 0.945) {
    final d = _clamp01((p - 0.74) / 0.205);
    final start = _ribbonWavePose(i, 1, w, h, cw, ch);
    return _collapsePose(i, d, start, w, h, cw, ch);
  }

  // ⑤ 定格。
  return _settlePose(i, p, cw, ch);
}

// ---------------- 编舞 5：摩天轮翻转 + 脉冲星环 ----------------

/// 10 张牌像摩天轮一样绕大环缓慢转动，经过顶点时正反翻转。
ShufflePose _ferrisWheelPose(int i, double u, double w, double h) {
  final base = -math.pi / 2 + i * math.pi * 0.2;
  final angle = base + u * math.pi * 2 * 0.85;
  final rp = 1 + 0.05 * math.sin(math.pi * 3 * u + i * 0.5);
  return ShufflePose(
    x: math.cos(angle) * w * 0.275 * rp,
    y: math.sin(angle) * h * 0.260 * rp,
    rotZ: angle + math.pi / 2 + math.sin(angle * 1.5) * 0.12,
    rotY: math.sin(angle + i * 0.3) * 0.9,
    rotX: math.cos(angle) * 0.24,
    scale: 0.90 + 0.09 * math.cos(angle),
    depth: 0.50 + 0.45 * math.sin(angle),
    glow: 0.35 + 0.55 * (0.5 + 0.5 * math.sin(u * math.pi * 4 + i * 0.3)),
  );
}

/// 牌围成一圈并像心跳一样向外扩张、向内收缩，同时反向旋转。
ShufflePose _pulseRingPose(int i, double u, double w, double h) {
  final angle = math.pi / 2 + i * math.pi * 2 / 10 - u * math.pi * 2 * 1.2;
  final pulse = 0.72 + 0.34 * math.sin(math.pi * 3 * u);
  final rp = 1 + 0.04 * math.sin(u * math.pi * 5 + i * 0.6);
  return ShufflePose(
    x: math.cos(angle) * w * 0.285 * pulse * rp,
    y: math.sin(angle) * h * 0.265 * pulse * rp,
    rotZ: angle + math.pi / 2 + math.sin(u * math.pi * 4 + i * 0.5) * 0.30,
    rotY: math.sin(u * math.pi * 5 + i * 0.55) * 1.15,
    rotX: math.cos(u * math.pi * 3 + i * 0.4) * 0.30,
    scale: 0.86 + 0.16 * (0.5 + 0.5 * math.sin(u * math.pi * 6 + i * 0.4)),
    depth: 0.50 + 0.45 * math.sin(angle + u * math.pi * 2),
    glow: 0.35 + 0.60 * (0.5 + 0.5 * math.sin(u * math.pi * 6 + i * 0.3)),
  );
}

ShufflePose _ferrisPulsePoseAt(
  int i,
  double p,
  double w,
  double h,
  double cw,
  double ch,
) {
  // ① 两叠牌蓄势展开。
  if (p < 0.10) {
    final a = _easeOut(p / 0.10);
    return _fanPose(
      i,
      w,
      h,
      cw,
      sx: 1 + 0.12 * a,
      sy: 1 + 0.07 * a,
      tilt: 1 + 0.35 * a,
    );
  }

  // ② 摩天轮翻转：牌绕外环缓慢转动约 0.85 圈，向心侧翻。
  if (p < 0.44) {
    final u = _clamp01((p - 0.10) / 0.34);
    final from = _fanPose(i, w, h, cw, sx: 1.12, sy: 1.07, tilt: 1.35);
    final wheel = _ferrisWheelPose(i, u, w, h);
    final blend = _easeInOut(_clamp01(u / 0.22));
    return _lerpPose(from, wheel, blend);
  }

  // ③ 脉冲星环：反向旋转的圆环做三次心跳式扩张/收缩。
  if (p < 0.74) {
    final u = _clamp01((p - 0.44) / 0.30);
    final start = _ferrisWheelPose(i, 1, w, h);
    final ring = _pulseRingPose(i, u, w, h);
    final blend = _easeInOut(_clamp01(u / 0.22));
    return _lerpPose(start, ring, blend);
  }

  // ④ 星环向中心收拢成牌摞。
  if (p < 0.945) {
    final d = _clamp01((p - 0.74) / 0.205);
    final start = _pulseRingPose(i, 1, w, h);
    return _collapsePose(i, d, start, w, h, cw, ch);
  }

  // ⑤ 定格。
  return _settlePose(i, p, cw, ch);
}

ShufflePose shufflePoseAt(
  int i,
  double p,
  double w,
  double h,
  double cw,
  double ch,
  int variant,
) {
  switch (variant % kShuffleVariantCount) {
    case 1:
      return _rifflePoseAt(i, p, w, h, cw, ch);
    case 2:
      return _rosetteVortexPoseAt(i, p, w, h, cw, ch);
    case 3:
      return _tornadoBurstPoseAt(i, p, w, h, cw, ch);
    case 4:
      return _towerRibbonPoseAt(i, p, w, h, cw, ch);
    case 5:
      return _ferrisPulsePoseAt(i, p, w, h, cw, ch);
    case 0:
    default:
      return _vortexPoseAt(i, p, w, h, cw, ch);
  }
}

class _ShuffleAuraPainter extends CustomPainter {
  const _ShuffleAuraPainter({required this.p, required this.variant});

  final double p;
  final int variant;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final center = Offset(w / 2, h / 2);
    final enter = _easeOut((p - 0.06) / 0.20);
    final exit = 1 - Curves.easeInCubic.transform(_clamp01((p - 0.94) / 0.06));
    final aura = enter * exit;
    if (aura <= 0.001) return;

    final pulse = 0.5 + 0.5 * math.sin(p * math.pi * 4 - math.pi / 2);
    final collapseT = _clamp01((p - 0.78) / 0.22);
    final collapse =
        math.sin(math.pi * collapseT) * math.sin(math.pi * collapseT);
    final radius = math.min(w, h) * (0.50 + 0.10 * pulse);
    final glowPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          Color.fromRGBO(
            255,
            255,
            255,
            ((0.10 + 0.06 * pulse + 0.16 * collapse) * aura).clamp(0.0, 1.0),
          ),
          const Color.fromRGBO(255, 255, 255, 0),
        ],
      ).createShader(Rect.fromCircle(center: center, radius: radius));
    canvas.drawCircle(center, radius, glowPaint);

    canvas.save();
    canvas.translate(center.dx, center.dy);

    final dir = (variant == 2 || variant == 5) ? -1.0 : 1.0;
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..color = Colors.white.withValues(alpha: (0.16 * aura).clamp(0.0, 1.0));
    final rect1 = Rect.fromCenter(
      center: Offset.zero,
      width: w * 0.66,
      height: h * 0.60,
    );
    canvas.save();
    canvas.rotate(dir * p * math.pi * 2 * 0.9);
    canvas.drawArc(rect1, 0.1, math.pi * 1.15, false, ringPaint);
    canvas.drawArc(rect1, math.pi + 0.1, math.pi * 0.55, false, ringPaint);
    canvas.restore();

    final ringPaint2 = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = Colors.white.withValues(alpha: (0.10 * aura).clamp(0.0, 1.0));
    final rect2 = Rect.fromCenter(
      center: Offset.zero,
      width: w * 0.52,
      height: h * 0.74,
    );
    canvas.save();
    canvas.rotate(-dir * p * math.pi * 2 * 1.3);
    canvas.drawArc(rect2, 0.6, math.pi * 0.8, false, ringPaint2);
    canvas.drawArc(rect2, math.pi + 0.6, math.pi * 0.5, false, ringPaint2);
    canvas.restore();

    final dotPaint = Paint();
    for (var k = 0; k < 10; k++) {
      final a =
          dir * p * math.pi * 2 * 1.4 + k * math.pi * 2 / 10 + variant * 0.4;
      final sp = Offset(math.cos(a) * w * 0.36, math.sin(a) * h * 0.33);
      final twinkle = 0.5 + 0.5 * math.sin(p * math.pi * 8 + k * 1.7 + variant);
      dotPaint.color = Colors.white.withValues(
        alpha: ((0.10 + 0.22 * twinkle) * aura).clamp(0.0, 1.0),
      );
      canvas.drawCircle(sp, 1.2 + 1.6 * twinkle, dotPaint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ShuffleAuraPainter oldDelegate) =>
      oldDelegate.p != p || oldDelegate.variant != variant;
}

/// 10 张牌背的洗牌舞台。上帝端大厅与玩家端等待页共用，保证动画一致。
class ShuffleDeck extends StatelessWidget {
  const ShuffleDeck({
    super.key,
    required this.animation,
    this.variant = 0,
    this.onTap,
  });

  final Animation<double> animation;
  final int variant;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animation,
      builder: (context, _) {
        final t = animation.value.clamp(0.0, 1.0).toDouble();
        return LayoutBuilder(
          builder: (context, constraints) {
            final w = constraints.maxWidth;
            final h = constraints.maxHeight;
            final cardW = math
                .min(math.min(w * 0.48, h * 0.30), 230.0)
                .clamp(100.0, 230.0)
                .toDouble();
            final cardH = cardW / kCardBackAspect;
            final poses = [
              for (var i = 0; i < 10; i++)
                shufflePoseAt(i, t, w, h, cardW, cardH, variant),
            ];
            final order = List<int>.generate(10, (i) => i)
              ..sort((a, b) => poses[a].depth.compareTo(poses[b].depth));
            return Stack(
              alignment: Alignment.center,
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _ShuffleAuraPainter(p: t, variant: variant),
                    ),
                  ),
                ),
                for (final idx in order)
                  Builder(
                    builder: (_) {
                      final pose = poses[idx];
                      final matrix = Matrix4.identity()
                        ..setEntry(3, 2, 0.0012)
                        ..rotateZ(pose.rotZ)
                        ..rotateY(pose.rotY)
                        ..rotateX(pose.rotX)
                        ..multiply(
                          Matrix4.diagonal3Values(pose.scale, pose.scale, 1.0),
                        );
                      return Transform.translate(
                        offset: Offset(pose.x, pose.y),
                        child: Transform(
                          alignment: Alignment.center,
                          transform: matrix,
                          child: GestureDetector(
                            onTap: onTap,
                            behavior: HitTestBehavior.opaque,
                            child: Container(
                              width: cardW,
                              height: cardH,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: const Color(0x40FFFFFF),
                                  width: 0.9,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: Color.fromRGBO(
                                      255,
                                      255,
                                      255,
                                      (0.12 * pose.glow).clamp(0.0, 1.0),
                                    ),
                                    blurRadius: 34,
                                    spreadRadius: 2,
                                  ),
                                  const BoxShadow(
                                    color: Color(0x99000000),
                                    blurRadius: 22,
                                    offset: Offset(0, 10),
                                  ),
                                ],
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(13),
                                child: Image.asset(
                                  'assets/cards/back.webp',
                                  fit: BoxFit.cover,
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
              ],
            );
          },
        );
      },
    );
  }
}
