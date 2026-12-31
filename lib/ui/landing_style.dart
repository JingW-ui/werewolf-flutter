import 'package:flutter/material.dart';

/// 整屏风格化主页的一种视觉方案。
/// 所有坐标都以 1030 × 2289 的整屏原图坐标系为基准，点击热区直接覆盖在图上。
class LandingStyle {
  const LandingStyle({
    required this.id,
    required this.name,
    required this.desc,
    required this.asset,
    required this.hostRect,
    required this.playerRect,
  });

  final String id;
  final String name;
  final String desc;
  final String asset;
  final Rect hostRect;
  final Rect playerRect;
}

const double kLandingArtWidth = 1030;
const double kLandingArtHeight = 2289;

const List<LandingStyle> kLandingStyles = [
  LandingStyle(
    id: 'slate',
    name: '浮雕石板',
    desc: '暗色石板浮雕 · 默认',
    asset: 'assets/branding/bg_landing_full.png',
    hostRect: Rect.fromLTWH(154, 1384, 730, 158),
    playerRect: Rect.fromLTWH(154, 1596, 730, 156),
  ),
  LandingStyle(
    id: 'paper',
    name: '压凹黑纸',
    desc: '黑纸压凹 · 粗粝爪痕',
    asset: 'assets/branding/bg_landing_paper.png',
    hostRect: Rect.fromLTWH(108, 1404, 814, 160),
    playerRect: Rect.fromLTWH(108, 1606, 814, 154),
  ),
  LandingStyle(
    id: 'leather',
    name: '皮面压纹',
    desc: '暗色皮纹 · 压印按钮',
    asset: 'assets/branding/bg_landing_leather.png',
    hostRect: Rect.fromLTWH(126, 1428, 778, 150),
    playerRect: Rect.fromLTWH(126, 1610, 778, 152),
  ),
];

LandingStyle landingStyleById(String? id) {
  for (final s in kLandingStyles) {
    if (s.id == id) return s;
  }
  return kLandingStyles.first;
}
