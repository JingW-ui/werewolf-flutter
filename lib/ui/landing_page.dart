import 'package:flutter/material.dart';

import '../theme.dart';
import 'host_page.dart';
import 'player_page.dart';

class LandingPage extends StatelessWidget {
  const LandingPage({super.key});

  static const double _artWidth = 1030;
  static const double _artHeight = 2289;

  @override
  Widget build(BuildContext context) {
    void openHost() {
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const HostPage()),
      );
    }

    void openPlayer() {
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const PlayerPage()),
      );
    }

    return Scaffold(
      backgroundColor: AppColors.black,
      body: SizedBox.expand(
        child: ClipRect(
          child: FittedBox(
            fit: BoxFit.cover,
            alignment: Alignment.center,
            child: SizedBox(
              width: _artWidth,
              height: _artHeight,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: Image.asset(
                      'assets/branding/bg_landing_full.png',
                      fit: BoxFit.fill,
                      filterQuality: FilterQuality.high,
                    ),
                  ),
                  Positioned(
                    left: 154,
                    top: 1384,
                    width: 730,
                    height: 158,
                    child: _Hotspot(
                      key: const Key('landing_host_button'),
                      label: '我是上帝',
                      onTap: openHost,
                    ),
                  ),
                  Positioned(
                    left: 154,
                    top: 1596,
                    width: 730,
                    height: 156,
                    child: _Hotspot(
                      key: const Key('landing_player_button'),
                      label: '我是玩家',
                      onTap: openPlayer,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Hotspot extends StatelessWidget {
  const _Hotspot({
    super.key,
    required this.label,
    required this.onTap,
  });

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
      ),
    );
  }
}
