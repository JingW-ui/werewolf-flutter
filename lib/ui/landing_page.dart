import 'package:flutter/material.dart';

import '../services/storage.dart';
import '../theme.dart';
import 'host_page.dart';
import 'landing_style.dart';
import 'player_page.dart';
import 'widgets.dart';

class LandingPage extends StatefulWidget {
  const LandingPage({super.key});

  @override
  State<LandingPage> createState() => _LandingPageState();
}

class _LandingPageState extends State<LandingPage> with WidgetsBindingObserver {
  bool _loaded = false;
  bool _stylized = true;
  String _styleId = 'slate';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadAppearance();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _loadAppearance();
  }

  Future<void> _loadAppearance() async {
    final a = await WwStorage.loadLandingAppearance();
    if (!mounted) return;
    if (!_loaded || a.stylized != _stylized || a.style != _styleId) {
      setState(() {
        _loaded = true;
        _stylized = a.stylized;
        _styleId = a.style;
      });
    }
  }

  Future<void> _openHost() async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const HostPage()));
    await _loadAppearance();
  }

  Future<void> _openPlayer() async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const PlayerPage()));
    await _loadAppearance();
  }

  @override
  Widget build(BuildContext context) {
    final style = landingStyleById(_styleId);
    return Scaffold(
      backgroundColor: AppColors.black,
      body: !_loaded
          ? const SizedBox.expand()
          : (_stylized ? _buildStylized(style) : _buildSimple()),
    );
  }

  Widget _buildStylized(LandingStyle style) {
    return SizedBox.expand(
      child: ClipRect(
        child: FittedBox(
          fit: BoxFit.cover,
          alignment: Alignment.center,
          child: SizedBox(
            width: kLandingArtWidth,
            height: kLandingArtHeight,
            child: Stack(
              children: [
                Positioned.fill(
                  child: Image.asset(
                    style.asset,
                    key: ValueKey('landing_bg_${style.id}'),
                    fit: BoxFit.fill,
                    filterQuality: FilterQuality.high,
                  ),
                ),
                _positionedHotspot(
                  style.hostRect,
                  const Key('landing_host_button'),
                  '我是上帝',
                  _openHost,
                ),
                _positionedHotspot(
                  style.playerRect,
                  const Key('landing_player_button'),
                  '我是玩家',
                  _openPlayer,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _positionedHotspot(
    Rect rect,
    Key key,
    String label,
    VoidCallback onTap,
  ) {
    return Positioned(
      left: rect.left,
      top: rect.top,
      width: rect.width,
      height: rect.height,
      child: _Hotspot(key: key, label: label, onTap: onTap),
    );
  }

  /// 关闭风格化后的旧版黑白简洁主页。
  Widget _buildSimple() {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Image.asset(
                      'assets/branding/logo_mark.png',
                      width: 132,
                      height: 132,
                      filterQuality: FilterQuality.high,
                    ),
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
                      style: TextStyle(
                        color: AppColors.gray,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        letterSpacing: 4,
                      ),
                    ),
                    const SizedBox(height: 64),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 320),
                      child: Column(
                        children: [
                          AppButton(
                            key: const Key('landing_host_button'),
                            label: '我是上帝',
                            onTap: _openHost,
                          ),
                          const SizedBox(height: 12),
                          AppButton(
                            key: const Key('landing_player_button'),
                            label: '我是玩家',
                            onTap: _openPlayer,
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
                style: TextStyle(
                  color: AppColors.dim,
                  fontSize: 12,
                  letterSpacing: 1.2,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Hotspot extends StatelessWidget {
  const _Hotspot({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap),
    );
  }
}
