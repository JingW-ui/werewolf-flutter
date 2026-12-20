import 'package:flutter/material.dart';

import '../theme.dart';
import 'host_page.dart';
import 'player_page.dart';
import 'widgets.dart';

class LandingPage extends StatelessWidget {
  const LandingPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.black,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Column(
            children: [
              Expanded(
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Image.asset('assets/branding/logo_mark.png', width: 132, height: 132, filterQuality: FilterQuality.high),
                      const SizedBox(height: 18),
                      const Text(
                        '狼人杀',
                        style: TextStyle(
                          color: AppColors.white,
                          fontSize: 40,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 6,
                          height: 1.1,
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        '面 杀 版',
                        style: TextStyle(color: AppColors.gray, fontSize: 13, fontWeight: FontWeight.w500, letterSpacing: 4),
                      ),
                      const SizedBox(height: 64),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 320),
                        child: Column(
                          children: [
                            AppButton(
                              label: '我是上帝',
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(builder: (_) => const HostPage()),
                              ),
                            ),
                            const SizedBox(height: 12),
                            AppButton(
                              label: '我是玩家',
                              kind: AppButtonKind.secondary,
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(builder: (_) => const PlayerPage()),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const Padding(
                padding: EdgeInsets.only(bottom: 18),
                child: Text(
                  '每人一部手机 · 上帝掌控全场',
                  style: TextStyle(color: AppColors.dim, fontSize: 12, letterSpacing: 1.2),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}