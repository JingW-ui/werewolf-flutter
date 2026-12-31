import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

import 'package:werewolf_flutter/ui/shuffle_deck.dart';

void main() {
  test('洗牌编舞至少 6 套，关键帧数值有效', () {
    expect(kShuffleVariantCount, greaterThanOrEqualTo(6));
    const w = 390.0, h = 780.0, cw = 180.0, ch = 270.0;
    for (var v = 0; v < kShuffleVariantCount; v++) {
      for (final p in [
        0.0,
        0.05,
        0.10,
        0.22,
        0.44,
        0.60,
        0.74,
        0.86,
        0.945,
        1.0,
      ]) {
        for (var i = 0; i < 10; i++) {
          final pose = shufflePoseAt(i, p, w, h, cw, ch, v);
          expect(
            pose.x.isFinite && pose.y.isFinite && pose.rotZ.isFinite,
            isTrue,
            reason: 'variant=$v p=$p i=$i',
          );
          expect(
            pose.rotY.isFinite && pose.rotX.isFinite,
            isTrue,
            reason: 'variant=$v p=$p i=$i',
          );
          expect(
            pose.scale.isFinite && pose.scale > 0,
            isTrue,
            reason: 'variant=$v p=$p i=$i',
          );
          expect(
            pose.depth.isFinite && pose.glow.isFinite,
            isTrue,
            reason: 'variant=$v p=$p i=$i',
          );
        }
      }
    }
  });

  test('随机编舞不连续重复且两端按 cheer id 映射一致', () {
    final rng = math.Random(42);
    var last = 0;
    for (var k = 0; k < 50; k++) {
      last = randomShuffleVariant(rng, last);
      expect(last, inInclusiveRange(0, kShuffleVariantCount - 1));
    }
    expect(randomShuffleVariant(rng, 5), isNot(5));
    expect(
      shuffleVariantForId(12345),
      inInclusiveRange(0, kShuffleVariantCount - 1),
    );
    expect(shuffleVariantForId(12345), shuffleVariantForId(12345));
  });
}
