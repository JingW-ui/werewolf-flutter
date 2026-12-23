import 'dart:async';

import 'package:audioplayers/audioplayers.dart';

/// 旁白 / 音效 / 环境音播放（本地打包的克隆音色与音效）。
/// 行为对齐网页版 js/audio.js：旁白响起时环境音压低，狼嚎可叠加且不打断旁白。
class AudioService {
  static const List<String> narrNames = [
    'game_start', 'night_close', 'wolf_open', 'wolf_close', 'wolf_king_open',
    'seer_open', 'seer_close', 'witch_open', 'witch_close', 'guard_open', 'guard_close',
    'wolf_child_open', 'wolf_child_close', 'knight_duel',
    'day_break', 'peaceful_night', 'night_dead_prefix', 'vote_out_prefix', 'speak', 'vote',
    'wolf_win', 'good_win', 'reveal',
    'num_1', 'num_2', 'num_3', 'num_4', 'num_5', 'num_6', 'num_7', 'num_8', 'num_9', 'num_10', 'num_11', 'num_12',
  ];

  static const List<String> sfxNames = [
    'wolf_howl', 'night_ambience', 'day_ambient', 'death', 'victory', 'flip', 'deal', 'gavel',
  ];

  static const double _duck = 0.3;

  bool _muted = false;
  int _seqToken = 0;
  final List<_ActiveItem> _active = [];
  final List<AudioPlayer> _loose = [];
  AudioPlayer? _ambient;
  String _ambientName = '';
  double _ambientVol = 0.3;
  int _narrActive = 0;
  bool _disposed = false;

  bool get muted => _muted;
  String get currentAmbient => _ambientName;

  double get _effectiveAmbientVol {
    final v = _ambientVol * (_narrActive > 0 ? _duck : 1.0);
    return v.clamp(0.0, 1.0);
  }

  Future<void> _applyAmbientVol() async {
    final a = _ambient;
    if (a == null) return;
    try {
      await a.setVolume(_effectiveAmbientVol);
    } catch (_) {}
  }

  /// Android 不需要用户手势解锁，保留该方法方便调用方对齐流程。
  void unlock() {}

  Future<void> _playItem({String? narr, String? sfx, double? vol, int? wait}) async {
    if (wait != null) {
      await Future<void>.delayed(Duration(milliseconds: wait));
      return;
    }
    if (_muted || _disposed) return;
    final isNarr = narr != null;
    final name = narr ?? sfx;
    if (name == null) return;

    final player = AudioPlayer();
    final done = Completer<void>();
    final item = _ActiveItem(player, done);
    _active.add(item);
    if (isNarr) {
      _narrActive++;
      unawaited(_applyAmbientVol());
    }

    void finish() {
      if (!done.isCompleted) done.complete();
    }

    late StreamSubscription<void> sub;
    sub = player.onPlayerComplete.listen((_) => finish());
    try {
      await player.play(
        AssetSource('audio/${isNarr ? 'narrator' : 'sfx'}/$name.mp3'),
        volume: (vol ?? (isNarr ? 1.0 : 0.85)).clamp(0.0, 1.0),
      );
      await done.future.timeout(const Duration(seconds: 30), onTimeout: () {});
    } catch (_) {
      finish();
    } finally {
      await sub.cancel();
      _active.remove(item);
      if (isNarr) {
        _narrActive = _narrActive > 0 ? _narrActive - 1 : 0;
        unawaited(_applyAmbientVol());
      }
      try {
        await player.dispose();
      } catch (_) {}
    }
  }

  Future<void> stopSeq() async {
    _seqToken++;
    final items = List<_ActiveItem>.from(_active);
    _active.clear();
    for (final item in items) {
      if (!item.done.isCompleted) item.done.complete();
      try {
        await item.player.stop();
      } catch (_) {}
    }
    _narrActive = 0;
    await _applyAmbientVol();
  }

  /// 按顺序播放一组片段：`_Item.narr('game_start')` / `_Item.sfx('deal', vol: 0.85)` / `_Item.wait(500)`
  Future<void> seq(List<AudioItem> items, {void Function(AudioItem item)? onStep}) async {
    await stopSeq();
    final my = _seqToken;
    for (final it in items) {
      if (my != _seqToken || _disposed) return;
      onStep?.call(it);
      await _playItem(narr: it.narr, sfx: it.sfx, vol: it.vol, wait: it.wait);
    }
  }

  Future<void> narr(String name, [double vol = 1.0]) {
    return seq([AudioItem.narr(name, vol: vol)]);
  }

  Future<void> sfx(String name, [double vol = 0.85]) {
    return seq([AudioItem.sfx(name, vol: vol)]);
  }

  /// 独立叠加播放一次性音效（狼嚎等），不打断旁白和环境音。
  void oneShot(String name, [double vol = 0.85]) {
    if (_muted || _disposed) return;
    try {
      final player = AudioPlayer();
      _loose.add(player);
      player.onPlayerComplete.first.then((_) => _dropLoose(player)).catchError((_) => _dropLoose(player));
      player.play(AssetSource('audio/sfx/$name.mp3'), volume: vol.clamp(0.0, 1.0)).catchError((_) {
        _dropLoose(player);
      });
    } catch (_) {}
  }

  void _dropLoose(AudioPlayer player) {
    if (!_loose.remove(player)) return;
    player.dispose().catchError((_) {});
  }

  Future<void> ambientStart(String name, [double vol = 0.3]) async {
    _ambientVol = vol;
    if (_ambient != null && _ambientName == name) {
      await _applyAmbientVol();
      if (!_muted && !_disposed) {
        try {
          await _ambient!.resume();
        } catch (_) {}
      }
      return;
    }
    await ambientStop();
    _ambientName = name;
    final player = AudioPlayer();
    _ambient = player;
    try {
      await player.setReleaseMode(ReleaseMode.loop);
      await _applyAmbientVol();
      if (!_muted && !_disposed) {
        await player.play(AssetSource('audio/sfx/$name.mp3'), volume: _effectiveAmbientVol);
      }
    } catch (_) {}
  }

  Future<void> ambientStop() async {
    final a = _ambient;
    _ambient = null;
    _ambientName = '';
    if (a != null) {
      try {
        await a.stop();
        await a.dispose();
      } catch (_) {}
    }
  }

  Future<void> setMuted(bool value) async {
    _muted = value;
    if (_muted) {
      final items = List<_ActiveItem>.from(_active);
      for (final item in items) {
        try {
          await item.player.pause();
        } catch (_) {}
      }
      for (final p in List<AudioPlayer>.from(_loose)) {
        try {
          await p.pause();
        } catch (_) {}
      }
      if (_ambient != null) {
        try {
          await _ambient!.pause();
        } catch (_) {}
      }
    } else if (_ambient != null) {
      try {
        await _ambient!.resume();
      } catch (_) {}
    }
  }

  Future<bool> toggleMute() async {
    await setMuted(!_muted);
    return _muted;
  }

  Future<void> dispose() async {
    _disposed = true;
    await stopSeq();
    await ambientStop();
    for (final p in List<AudioPlayer>.from(_loose)) {
      try {
        await p.dispose();
      } catch (_) {}
    }
    _loose.clear();
  }
}

class _ActiveItem {
  _ActiveItem(this.player, this.done);
  final AudioPlayer player;
  final Completer<void> done;
}

class AudioItem {
  const AudioItem.narr(this.narr, {this.vol}) : sfx = null, wait = null;
  const AudioItem.sfx(this.sfx, {this.vol}) : narr = null, wait = null;
  const AudioItem.wait(this.wait) : narr = null, sfx = null, vol = null;

  final String? narr;
  final String? sfx;
  final double? vol;
  final int? wait;
}

