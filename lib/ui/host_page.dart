import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../config.dart';
import '../models/game_flow.dart';
import '../models/role.dart';
import '../models/room.dart';
import '../services/api.dart';
import '../services/audio_service.dart';
import '../services/storage.dart';
import '../theme.dart';
import 'landing_style.dart';
import 'player_page.dart';
import 'shuffle_deck.dart';
import 'widgets.dart';

class HostPage extends StatefulWidget {
  const HostPage({super.key});

  @override
  State<HostPage> createState() => _HostPageState();
}

const int kMinimalThreshold = 8;

class _BoardGroup {
  const _BoardGroup(this.label, this.roles);
  final String label;
  final List<String> roles;
}

const List<_BoardGroup> _kBoardGroups = [
  _BoardGroup('狼人阵营', ['werewolf', 'white_wolf_king']),
  _BoardGroup('神职 / 特殊', [
    'seer',
    'witch',
    'guard',
    'hunter',
    'knight',
    'wolf_child',
  ]),
  _BoardGroup('平民', ['villager']),
];

class _CurrentBoard {
  const _CurrentBoard({
    required this.valid,
    this.reason = '',
    this.roles = const [],
    this.counts = const {},
    this.source = '',
  });
  final bool valid;
  final String reason;
  final List<String> roles;
  final Map<String, int> counts;
  final String source;
}

class _HostPageState extends State<HostPage>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  final WwApi _api = const WwApi();
  final AudioService _audio = AudioService();
  final TextEditingController _hostNameController = TextEditingController(
    text: '上帝',
  );
  final TextEditingController _roomCodeController = TextEditingController();
  final FocusNode _roomCodeFocus = FocusNode();

  late final AnimationController _shuffleController;
  bool _shuffling = false;
  bool _shuffleDone = false;
  int _shuffleVariant = 0;
  bool _qrCollapsed = false;
  bool _qrTouched = false;
  int _seenShuffleCheerId = 0;
  int? _lastPlayerCount;

  String _roomId = '';
  String _godToken = '';
  GodRoom? _room;
  int? _version;

  Timer? _pollTimer;
  bool _polling = false;
  int _failCount = 0;
  bool _syncing = false;

  Timer? _syncTimer;
  int _pending = 0;
  int _stepSeq = 0;
  Map<String, dynamic>? _syncPayload;
  int _syncAttempt = 0;
  bool _syncFailToastShown = false;
  bool _flowSending = false; // 同一时间只允许一个 flow 请求在途，避免乱序覆盖

  bool _restoring = false;
  bool _creating = false;
  bool _reopening = false;
  String _createError = '';
  String _netText = '';
  bool _disposed = false;

  bool _narrating = false;
  int _narrToken = 0;
  bool _autoNarrate = false;
  bool _wakeOn = false;
  bool _wakeBroken = false;
  bool _poisonMode = false;
  bool _gameFreshScheduled = false;
  bool _transferringGod = false;

  int get _playerCount => _room?.players.length ?? 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _shuffleController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2800),
    );
    _loadAutoNarrate();
    _restoreSavedHost();
  }

  Future<void> _loadAutoNarrate() async {
    final on = await WwStorage.loadAutoNarrate();
    if (mounted && !_disposed) _setState(() => _autoNarrate = on);
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    _syncTimer?.cancel();
    _narrToken++;
    _hostNameController.dispose();
    _roomCodeController.dispose();
    _roomCodeFocus.dispose();
    _shuffleController.dispose();
    unawaited(_audio.dispose());
    unawaited(_updateWake(false));
    super.dispose();
  }

  Future<void> _updateWake(bool want) async {
    if (_wakeBroken || _wakeOn == want) return;
    _wakeOn = want;
    try {
      if (want) {
        await WakelockPlus.enable();
      } else {
        await WakelockPlus.disable();
      }
    } catch (_) {
      _wakeOn = false;
      _wakeBroken = true;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _roomId.isNotEmpty &&
        _godToken.isNotEmpty) {
      _pollOnce();
    }
  }

  void _setState(VoidCallback fn) {
    if (!mounted || _disposed) return;
    setState(fn);
  }

  Future<void> _restoreSavedHost() async {
    final saved = await WwStorage.loadHost();
    if (saved == null) return;
    _setState(() {
      _restoring = true;
      _roomId = saved.roomId;
      _godToken = saved.godToken;
    });
    var tries = 0;
    while (mounted && !_disposed) {
      final j = await _api.state(saved.roomId, saved.godToken);
      if (j['ok'] == true && j['you'] == 'god' && j['room'] is Map) {
        _setState(() {
          _restoring = false;
          _applyRoom(j, announceCheer: false);
        });
        _enterMain();
        return;
      }
      if (isTransientError(j)) {
        tries++;
        final delay = (1000 * math.pow(1.6, tries.clamp(1, 4))).round().clamp(
          1000,
          6000,
        );
        await Future<void>.delayed(Duration(milliseconds: delay));
        continue;
      }
      await WwStorage.clearHost();
      _setState(() {
        _restoring = false;
        _roomId = '';
        _godToken = '';
        _room = null;
        _version = null;
      });
      return;
    }
  }

  void _applyRoom(Map<String, dynamic> j, {bool announceCheer = true}) {
    final raw = j['room'];
    GodRoom? next;
    if (raw is Map) next = GodRoom.fromJson(Map<String, dynamic>.from(raw));
    if (next != null) _room = next;
    if (_room?.isLobby != true) _shuffleDone = false;
    if (j['version'] is num) _version = asInt(j['version']);
    final cheer = _room?.shuffleCheer;
    if (cheer != null && cheer.id > _seenShuffleCheerId) {
      _seenShuffleCheerId = cheer.id;
      if (announceCheer) scheduleMicrotask(() => _onPlayerCheer(cheer));
    }
    _checkMinimalByCount();
  }

  /// 玩家在等待发牌阶段点「帮上帝洗牌」：上帝端立刻收到提示并自动播放一次洗牌动画
  void _onPlayerCheer(ShuffleCheer c) {
    if (!mounted || _disposed || _room?.isLobby != true) return;
    final who = '${c.seat} 号 ${c.name.isEmpty ? '玩家' : c.name}';
    showAppToast(context, '$who 帮上帝洗了一把牌', ms: 2400);
    if (ModalRoute.of(context)?.isCurrent == true && !_shuffling) {
      unawaited(_playShuffle(variant: shuffleVariantForId(c.id)));
    }
  }

  /// 人数跨过 8 人阈值时自动切换精简模式：< 8 精简，>= 8 完整记牌。
  /// 同一区间内人数变化不覆盖上帝手动开关。
  void _checkMinimalByCount() {
    final r = _room;
    if (r == null) return;
    final n = _playerCount;
    final prev = _lastPlayerCount;
    if (prev == null) {
      _lastPlayerCount = n;
      return;
    }
    if (prev == n) return;
    _lastPlayerCount = n;
    if ((prev < kMinimalThreshold) == (n < kMinimalThreshold)) return;
    final want = n < kMinimalThreshold;
    final cur = r.settings.minimal ?? (prev < kMinimalThreshold);
    if (cur == want) return;
    r.settings.minimal = want;
    final roomId = _roomId;
    final token = _godToken;
    scheduleMicrotask(() async {
      if (!mounted || _disposed || roomId != _roomId) return;
      final j = await _api.action(roomId, token, 'updateSettings', {
        'settings': {'minimal': want},
      });
      if (!mounted || _disposed || roomId != _roomId) return;
      if (j['ok'] == true && j['room'] is Map) {
        _setState(() => _applyRoom(j));
      }
    });
  }

  bool _isMinimal([GodRoom? room]) {
    final r = room ?? _room;
    if (r == null) return false;
    return r.settings.minimal ?? (_playerCount < kMinimalThreshold);
  }

  void _applySavedFlow(GameState g, GodRoom? r) {
    final f = r?.settings.flow;
    if (f == null) return;
    final order = f['order'];
    if (order == 'guard_first' || order == 'wolf_first')
      g.rules.order = order as String;
    if (f['witchSelfSave'] is bool)
      g.rules.witchSelfSave = f['witchSelfSave'] as bool;
    if (f['sameGuardSaveDies'] is bool)
      g.rules.sameGuardSaveDies = f['sameGuardSaveDies'] as bool;
  }

  GameState _initialGameFor(GodRoom? r, Map<String, int> counts) {
    final g = GameState.initial(counts);
    _applySavedFlow(g, r);
    return g;
  }

  List<CueStep> _minimalSteps(GodRoom r) {
    final counts = r.board?.counts ?? const <String, int>{};
    final g = _initialGameFor(r, counts);
    return buildFlowSteps(
      counts,
      g,
      _flowPlayers(),
    ).where((s) => s.action != 'knight').toList();
  }

  // ---------------- 建房 / 房间生命周期 ----------------

  Future<void> _doCreate() async {
    if (_creating || _restoring) return;
    final name = _hostNameController.text.trim().isEmpty
        ? '上帝'
        : _hostNameController.text.trim();
    final code = _roomCodeController.text.trim();
    if (code.isNotEmpty && !RegExp(r'^[1-9][0-9]{3}$').hasMatch(code)) {
      _setState(() => _createError = '房间号需为 4 位数字（首位不能为 0）');
      return;
    }
    _setState(() {
      _creating = true;
      _createError = '';
    });
    final j = await _api.create(name, room: code);
    if (!mounted || _disposed) return;
    if (j['ok'] == true && j['roomId'] != null && j['godToken'] != null) {
      _audio.unlock();
      _roomId = asStr(j['roomId']).toUpperCase();
      _godToken = asStr(j['godToken']);
      _setState(() {
        _creating = false;
        _room = j['room'] is Map
            ? GodRoom.fromJson(Map<String, dynamic>.from(j['room']))
            : null;
        _version = j['version'] is num ? asInt(j['version']) : null;
        _lastPlayerCount = _room?.players.length ?? 0;
        _seenShuffleCheerId = _room?.shuffleCheer?.id ?? 0;
      });
      await WwStorage.saveHost(
        HostSession(roomId: _roomId, godToken: _godToken),
      );
      _enterMain();
    } else {
      _setState(() {
        _creating = false;
        _createError = '创建失败：${errorText(j)}';
      });
    }
  }

  void _enterMain() {
    _setState(() {
      _netText = '';
      _failCount = 0;
    });
    unawaited(_updateWake(true));
    final r = _room;
    if (r != null && r.status == 'playing') {
      _ensureGameFresh();
      if (_audio.currentAmbient.isEmpty) {
        final pos = _currentPos();
        final night = pos.steps[pos.idx].phase == 'night';
        unawaited(
          _audio.ambientStart(
            night ? 'night_ambience' : 'day_ambient',
            night ? kNightVol : kDayVol,
          ),
        );
        _setState(() {});
      }
    }
    _startPolling();
  }

  Future<void> _resetToCreate() async {
    _pollTimer?.cancel();
    _pollTimer = null;
    _cancelStepSync();
    _narrToken++;
    _narrating = false;
    unawaited(_updateWake(false));
    await WwStorage.clearHost();
    await _audio.stopSeq();
    await _audio.ambientStop();
    _shuffleController.stop();
    _setState(() {
      _roomId = '';
      _godToken = '';
      _room = null;
      _version = null;
      _poisonMode = false;
      _failCount = 0;
      _netText = '';
      _polling = false;
      _createError = '';
      _seenShuffleCheerId = 0;
      _lastPlayerCount = null;
      _shuffling = false;
      _shuffleDone = false;
      _qrCollapsed = false;
      _qrTouched = false;
      _roomCodeController.clear();
    });
  }

  // ---------------- 轮询 ----------------

  int _pollDelayFor(int fails) {
    if (fails <= 0) return kPollMs;
    return (kPollMs * (1 << fails.clamp(0, 3))).clamp(kPollMs, 8000);
  }

  void _schedulePoll(int ms) {
    _pollTimer?.cancel();
    _pollTimer = Timer(Duration(milliseconds: ms), () {
      _pollTimer = null;
      _pollOnce();
    });
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _failCount = 0;
    _pollOnce();
  }

  Future<void> _pollOnce() async {
    if (_polling || _roomId.isEmpty || _godToken.isEmpty || _disposed) return;
    _polling = true;
    final useVersion = _failCount > 0 ? null : _version;
    final pollRoomId = _roomId;
    final j = await _api.state(_roomId, _godToken, v: useVersion);
    if (pollRoomId != _roomId) return; // 已切到新房间，丢弃旧房间的延迟响应
    _polling = false;
    if (!mounted || _disposed) return;

    if (j['ok'] == true) {
      _failCount = 0;
      _setState(() {
        _netText = '';
        if (j['room'] is Map && _pending == 0) {
          _applyRoom(j);
        } else if (j['version'] is num) {
          _version = asInt(j['version']);
        }
      });
      if (_pending != 0 && _syncFailToastShown) {
        _syncTimer?.cancel();
        _syncTimer = null;
        unawaited(_flushStepSync(_pending));
      }
      _schedulePoll(_pollDelayFor(0));
      _ensureGameFresh();
    } else if (j['error'] == 'room_not_found' ||
        j['error'] == 'room_expired' ||
        j['error'] == 'invalid_token') {
      if (mounted) showAppToast(context, '房间已失效，请重新创建', ms: 4000);
      await _resetToCreate();
    } else {
      _failCount++;
      _setState(() => _netText = j['error'] == 'timeout' ? '网络较慢' : '重连中');
      _schedulePoll(_pollDelayFor(_failCount));
    }
  }

  Future<void> _refreshState() async {
    if (_syncing || _roomId.isEmpty || _godToken.isEmpty || _disposed) return;
    _syncing = true;
    final j = await _api.state(_roomId, _godToken);
    _syncing = false;
    if (!mounted || _disposed) return;
    if (j['ok'] == true && j['room'] is Map) {
      _setState(() {
        _applyRoom(j);
        _netText = '';
      });
      _ensureGameFresh();
    }
  }

  Future<Map<String, dynamic>> _action(
    String name, [
    Map<String, dynamic> extra = const {},
  ]) async {
    final j = await _api.action(_roomId, _godToken, name, extra);
    if (!mounted || _disposed) return j;
    if (j['ok'] == true) {
      _setState(() => _applyRoom(j));
    } else {
      showAppToast(context, '操作失败：${errorText(j)}');
      unawaited(_refreshState());
    }
    return j;
  }

  // ---------------- 板子 / 提词 ----------------

  _CurrentBoard _currentBoard() {
    final r = _room;
    if (r == null) return const _CurrentBoard(valid: false, reason: '房间还没准备好');
    final n = _playerCount;
    final board = r.board;
    if (board != null && board.counts.isNotEmpty) {
      return _CurrentBoard(
        valid: true,
        roles: board.roles,
        counts: board.counts,
        source: 'dealt',
      );
    }
    final manual = r.settings.manual;
    if (manual != null) {
      var total = 0;
      for (final k in kRoleOrder) {
        total += (manual[k] ?? 0).clamp(0, kMaxPlayers);
      }
      final roles = manualToRoles(manual, n);
      if (roles == null) {
        return _CurrentBoard(
          valid: false,
          reason: '手动板子角色总数（$total）≠ 当前人数 $n',
          counts: countsOf(const []),
        );
      }
      final chk = checkBoard(roles, n);
      if (!chk.ok)
        return _CurrentBoard(
          valid: false,
          reason: chk.reason,
          counts: countsOf(roles),
        );
      return _CurrentBoard(
        valid: true,
        roles: roles,
        counts: chk.counts,
        source: 'manual',
      );
    }
    if (n < kMinPlayers)
      return const _CurrentBoard(valid: false, reason: '至少 2 人入座');
    final ar = autoRoles(n);
    return _CurrentBoard(
      valid: true,
      roles: ar,
      counts: countsOf(ar),
      source: 'auto',
    );
  }

  List<FlowPlayer> _flowPlayers() {
    return (_room?.players ?? const <PlayerRec>[])
        .map((p) => FlowPlayer(seat: p.seat, role: p.role, alive: p.alive))
        .toList();
  }

  List<PlayerRec> _alivePlayersSorted() {
    return (_room?.players ?? const <PlayerRec>[])
        .where((p) => p.alive)
        .toList()
      ..sort((a, b) => a.seat.compareTo(b.seat));
  }

  List<PlayerRec> _allPlayersSorted() {
    return List<PlayerRec>.from(_room?.players ?? const <PlayerRec>[])
      ..sort((a, b) => a.seat.compareTo(b.seat));
  }

  int? _witchSeat() {
    for (final p in _room?.players ?? const <PlayerRec>[]) {
      if (p.alive && p.role == 'witch') return p.seat;
    }
    return null;
  }

  bool _canWitchSave(GameState g) {
    if (!g.antidote || g.cur.wolfTarget == null) return false;
    if (!g.rules.witchSelfSave && _witchSeat() == g.cur.wolfTarget)
      return false;
    return true;
  }

  GameState _ensureGame({bool force = false}) {
    final r = _room;
    final counts = r?.board?.counts ?? const <String, int>{};
    if (r == null) return GameState.initial(counts);
    if (force || r.game == null) {
      final g = _initialGameFor(r, counts);
      if (r.round > 1) g.resetNight(r.round);
      r.game = g;
      return g;
    }
    return r.game!;
  }

  /// 发牌/恢复后如果服务端还没有 game，本地初始化并在当前帧后补同步。
  void _ensureGameFresh() {
    final r = _room;
    if (r == null || r.status != 'playing' || r.game != null) return;
    if (_isMinimal(r)) return;
    _ensureGame();
    if (_gameFreshScheduled) return;
    _gameFreshScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _gameFreshScheduled = false;
      if (!mounted || _disposed) return;
      if (_room?.status == 'playing' && _room?.game != null) _queueFlowSync();
    });
  }

  ({List<CueStep> steps, int idx}) _currentPos() {
    final r = _room;
    final counts = r?.board?.counts ?? const <String, int>{};
    final steps = (r != null && _isMinimal(r))
        ? _minimalSteps(r)
        : buildFlowSteps(counts, _ensureGame(), _flowPlayers());
    final line = (r?.line ?? '').trim();
    var idx = 0;
    for (var i = 0; i < steps.length; i++) {
      if (steps[i].text == line) {
        idx = i;
        break;
      }
    }
    // 旧房间把天亮结果单独存成“昨晚…”一行，兼容映射回合并后的天亮步骤
    if (line.startsWith('昨晚')) {
      for (var i = 0; i < steps.length; i++) {
        if (steps[i].key == 'day_break') {
          idx = i;
          break;
        }
      }
    }
    return (steps: steps, idx: idx);
  }

  /// 统一流程同步：phase/round/line + 完整 game + 可选出局座位，一步原子提交。
  /// 精简模式下不创建/同步 game，也不记录出局，只同步提词行。
  void _queueFlowSync({List<int>? deaths}) {
    final r = _room;
    if (r == null || r.status != 'playing') return;
    final minimal = _isMinimal(r);
    final g = minimal ? null : _ensureGame();
    final pos = _currentPos();
    final st = pos.steps[pos.idx];
    final my = ++_stepSeq;
    _pending = my;
    final payload = <String, dynamic>{
      'phase': st.phase,
      'round': r.round < 1 ? 1 : r.round,
      'line': st.text,
    };
    if (!minimal && g != null) {
      payload['game'] = g.toJson();
      if (deaths != null && deaths.isNotEmpty) payload['deaths'] = deaths;
    }
    _syncPayload = payload;
    _syncAttempt = 0;
    _syncTimer?.cancel();
    _syncTimer = null;
    // 在途期间的新改动只保留最新快照，等当前请求结束后再发，保证服务端顺序。
    if (!_flowSending) unawaited(_flushStepSync(my));
  }

  void _cancelStepSync() {
    _pending = 0;
    _stepSeq++;
    _syncPayload = null;
    _syncAttempt = 0;
    _syncFailToastShown = false;
    _syncTimer?.cancel();
    _syncTimer = null;
  }

  Future<void> _flushStepSync(int my) async {
    if (_flowSending || _pending != my) return;
    final r = _room;
    if (r == null || r.status != 'playing') {
      _pending = 0;
      return;
    }
    final payload = _syncPayload;
    if (payload == null) {
      _pending = 0;
      return;
    }
    _flowSending = true;
    final j = await _api.action(_roomId, _godToken, 'flow', payload);
    _flowSending = false;
    if (!mounted || _disposed) return;
    // 在途期间本地又有更新：丢弃旧响应，立刻把最新状态发出去
    if (_pending != my) {
      if (_room?.status == 'playing') unawaited(_flushStepSync(_pending));
      return;
    }
    if (j['ok'] == true) {
      _pending = 0;
      _syncTimer = null;
      _syncFailToastShown = false;
      _syncAttempt = 0;
      _setState(() {
        _netText = '';
        if (j['room'] is Map && _room?.status == 'playing') _applyRoom(j);
      });
      return;
    }
    final err = j['error'];
    if (err == 'room_not_found' ||
        err == 'room_expired' ||
        err == 'forbidden') {
      _pending = 0;
      if (mounted) showAppToast(context, '房间已失效，请重新创建', ms: 4000);
      await _resetToCreate();
      return;
    }
    if (err == 'not_playing') {
      _pending = 0;
      unawaited(_refreshState());
      return;
    }
    _syncAttempt++;
    _setState(() => _netText = '重连中');
    if (!_syncFailToastShown) {
      _syncFailToastShown = true;
      if (mounted) showAppToast(context, '网络不佳，已先切换；恢复后自动同步', ms: 2600);
    }
    final delay = (800 * math.pow(1.8, _syncAttempt.clamp(1, 5))).round().clamp(
      800,
      6000,
    );
    _syncTimer?.cancel();
    _syncTimer = Timer(Duration(milliseconds: delay), () {
      _syncTimer = null;
      _flushStepSync(my);
    });
  }

  void _vibrate() {
    try {
      HapticFeedback.selectionClick();
    } catch (_) {}
  }

  void _enterStep(CueStep step, int round) {
    final r = _room;
    if (r == null) return;
    if (_isMinimal(r)) {
      _cancelNarration();
      _audio.unlock();
      _setState(() {
        r.phase = step.phase;
        r.line = step.text;
        r.round = round;
        _poisonMode = false;
      });
      if (step.key == 'night_close') {
        unawaited(_audio.ambientStart('night_ambience', kNightVol));
      } else if (step.key == 'day_break') {
        unawaited(_audio.ambientStart('day_ambient', kDayVol));
      }
      _queueFlowSync();
      _scheduleAutoNarrate(step);
      return;
    }
    final g = _ensureGame();
    List<int>? deaths;
    // 进入「天亮了」时自动结算本夜；结算幂等，重复进入不会重复扣药/出局
    if (step.key == 'day_break') {
      final out = resolveDawn(g, _flowPlayers(), round);
      if (out.newlyResolved) {
        deaths = out.deaths;
        for (final seat in deaths) {
          for (final p in r.players) {
            if (p.seat == seat) p.alive = false;
          }
        }
      }
    }
    _cancelNarration();
    _audio.unlock();
    _setState(() {
      r.phase = step.phase;
      r.line = step.text;
      r.round = round;
      _poisonMode = false;
    });
    if (step.key == 'night_close') {
      unawaited(_audio.ambientStart('night_ambience', kNightVol));
    } else if (step.key == 'day_break') {
      unawaited(_audio.ambientStart('day_ambient', kDayVol));
    }
    _queueFlowSync(deaths: deaths);
    _scheduleAutoNarrate(step);
  }

  void _cancelNarration() {
    _narrToken++;
    unawaited(_audio.stopSeq());
    if (_narrating && mounted && !_disposed)
      _setState(() => _narrating = false);
  }

  /// 天亮步骤的连读序列：天亮了 → 平安夜 / 昨晚死亡播报 + 座位号
  List<AudioItem> _stepNarrationItems(
    CueStep st,
    GameState g, {
    bool minimal = false,
  }) {
    if (st.key == 'day_break') {
      final items = <AudioItem>[const AudioItem.narr('day_break')];
      if (minimal) return items;
      items.add(const AudioItem.wait(320));
      final deaths = g.dawn.deaths;
      if (deaths.isEmpty) {
        items.add(const AudioItem.narr('peaceful_night'));
      } else {
        items.add(const AudioItem.narr('night_dead_prefix'));
        for (final seat in deaths) {
          if (seat >= 1 && seat <= 12) items.add(AudioItem.narr('num_$seat'));
        }
      }
      return items;
    }
    if (st.narr.isEmpty) return const [];
    final items = <AudioItem>[AudioItem.narr(st.narr)];
    if (st.actionNarr.isNotEmpty) {
      items.add(const AudioItem.wait(220));
      items.add(AudioItem.narr(st.actionNarr));
    }
    return items;
  }

  Future<void> _startStepNarration(CueStep st) async {
    final r = _room;
    final minimal = r != null && _isMinimal(r);
    final g = minimal
        ? _initialGameFor(r, r.board?.counts ?? const <String, int>{})
        : _ensureGame();
    final items = _stepNarrationItems(st, g, minimal: minimal);
    if (items.isEmpty) return;
    _audio.unlock();
    if (_audio.currentAmbient.isEmpty) {
      if (st.phase == 'night') {
        unawaited(_audio.ambientStart('night_ambience', kNightVol));
      } else {
        unawaited(_audio.ambientStart('day_ambient', kDayVol));
      }
      _setState(() {});
    }
    final my = ++_narrToken;
    _setState(() => _narrating = true);
    unawaited(
      _audio.seq(items).whenComplete(() {
        if (mounted && !_disposed && my == _narrToken)
          _setState(() => _narrating = false);
      }),
    );
  }

  /// 切到新步骤后，若开启自动播报且仍停在这一步，则自动念出当前提示
  void _scheduleAutoNarrate(CueStep st) {
    if (!_autoNarrate) return;
    final gen = _narrToken;
    Future<void>.delayed(const Duration(milliseconds: 240), () {
      if (!mounted || _disposed || !_autoNarrate || gen != _narrToken) return;
      final r = _room;
      if (r == null || r.status != 'playing') return;
      if (r.line != st.text) return;
      final pos = _currentPos();
      final cur = pos.steps[pos.idx];
      if (cur.key != st.key || cur.text != st.text) return;
      if (_narrating) return;
      unawaited(_startStepNarration(cur));
    });
  }

  void _goStep(int dir) {
    final r = _room;
    if (r == null || r.status != 'playing') return;
    final pos = _currentPos();
    final round = r.round < 1 ? 1 : r.round;
    final cur = pos.steps[pos.idx];
    if (_isMinimal(r)) {
      _vibrate();
      if (dir > 0) {
        if (pos.idx + 1 < pos.steps.length) {
          _enterStep(pos.steps[pos.idx + 1], round);
        } else {
          _enterStep(pos.steps[0], round + 1);
        }
      } else if (dir < 0 && pos.idx > 0) {
        _enterStep(pos.steps[pos.idx - 1], round);
      }
      return;
    }
    final g = _ensureGame();
    if (dir > 0) {
      if (!flowStepResolved(g, cur, _flowPlayers())) {
        showAppToast(context, '请先选择目标，或点击空过');
        return;
      }
      flowCompleteStepIfNeeded(g, cur);
      _vibrate();
      if (pos.idx + 1 < pos.steps.length) {
        _enterStep(pos.steps[pos.idx + 1], round);
      } else {
        g.resetNight(round + 1);
        _enterStep(pos.steps[0], round + 1);
      }
    } else if (dir < 0 && pos.idx > 0) {
      if (cur.key == 'day_break' || cur.key == 'dawn_report') {
        showAppToast(context, '天亮已结算，不能回到已结算的夜间步骤');
        return;
      }
      _vibrate();
      _enterStep(pos.steps[pos.idx - 1], round);
    }
  }

  /// 从本夜记录跳回前面某个动作步骤修正，不做空过补记。
  void _jumpToNightStep(int idx) {
    final r = _room;
    if (r == null || r.status != 'playing') return;
    final g = _ensureGame();
    final pos = _currentPos();
    final cur = pos.steps[pos.idx];
    if (cur.phase != 'night' || g.nightLocked) return;
    if (idx <= 0 || idx >= pos.idx || idx >= pos.steps.length) return;
    _vibrate();
    _enterStep(pos.steps[idx], r.round < 1 ? 1 : r.round);
  }

  /// 流程总览/历史回跳限制：只允许回跳更早步骤；天亮后不可回夜间步骤
  bool _overviewJumpAllowed(
    ({List<CueStep> steps, int idx}) pos,
    int idx,
    bool nightLocked,
  ) {
    if (idx < 0 || idx >= pos.idx || idx >= pos.steps.length) return false;
    final cur = pos.steps[pos.idx];
    if (cur.key == 'day_break' || cur.key == 'dawn_report') return false;
    final target = pos.steps[idx];
    if (nightLocked &&
        (target.phase == 'night' ||
            target.key == 'day_break' ||
            target.key == 'dawn_report')) {
      return false;
    }
    return true;
  }

  void _jumpStep(int idx) {
    final r = _room;
    if (r == null || r.status != 'playing') return;
    final g = _ensureGame();
    final pos = _currentPos();
    if (idx == pos.idx) return;
    if (!_overviewJumpAllowed(pos, idx, g.nightLocked)) {
      if (idx < pos.idx) showAppToast(context, '已结算的夜间步骤不可回跳');
      return;
    }
    _vibrate();
    flowCompleteStepIfNeeded(g, pos.steps[pos.idx]);
    _enterStep(pos.steps[idx], r.round < 1 ? 1 : r.round);
  }

  Future<void> _narrateCurrent() async {
    final r = _room;
    if (r == null || r.status != 'playing') return;
    _vibrate();
    if (_narrating) {
      _cancelNarration();
      return;
    }
    final pos = _currentPos();
    final st = pos.steps[pos.idx];
    await _startStepNarration(st);
  }

  Future<void> _doStart() async {
    if (_shuffling) {
      showAppToast(context, '正在洗牌，稍候再发牌');
      return;
    }
    final n = _playerCount;
    final b = _currentBoard();
    if (!b.valid || b.roles.isEmpty) {
      showAppToast(context, b.reason.isEmpty ? '板子还没配好' : b.reason);
      return;
    }
    final chk = checkBoard(b.roles, n);
    if (!chk.ok) {
      showAppToast(context, chk.reason);
      return;
    }
    // 起手式按钮本身就是明确动作，直接发牌，不再弹二次确认。
    _cancelStepSync();
    _narrToken++;
    _narrating = false;
    _audio.unlock();
    final j = await _action('start', {'roles': chk.roles});
    if (j['ok'] == true && mounted) {
      _afterDeal();
      showAppToast(context, '已发牌');
    }
  }

  void _afterDeal() {
    _shuffleDone = false;
    final r = _room;
    final minimal = r != null && _isMinimal(r);
    if (!minimal) {
      _ensureGame(force: true);
      _queueFlowSync();
    }
    // 精简模式不建立记牌 game，只保留发牌结果与提词行。
    unawaited(_audio.ambientStart('night_ambience', kNightVol));
    unawaited(
      _audio
          .seq([
            const AudioItem.sfx('deal', vol: 0.85),
            const AudioItem.wait(500),
            const AudioItem.narr('game_start'),
          ])
          .whenComplete(() {
            if (!mounted ||
                _disposed ||
                !_autoNarrate ||
                _room?.status != 'playing')
              return;
            final pos = _currentPos();
            _scheduleAutoNarrate(pos.steps[pos.idx]);
          }),
    );
  }

  Future<void> _dealAgain(List<String> roles, String toastText) async {
    _cancelStepSync();
    _narrToken++;
    _narrating = false;
    _audio.unlock();
    await _audio.stopSeq();
    await _audio.ambientStop();
    final j = await _action('start', {'roles': List<String>.from(roles)});
    if (j['ok'] == true && mounted) {
      _afterDeal();
      showAppToast(context, toastText);
    }
  }

  Future<void> _promptBoardMismatch(int lastCount) async {
    final n = _playerCount;
    showAppToast(
      context,
      '人数已变化（$lastCount 人 → $n 人），已回到大厅按当前人数匹配板子',
      ms: 2600,
    );
    await _resetRoomNow();
  }

  Future<void> _doRestart() async {
    final roles = _room?.board?.roles;
    if (roles == null || roles.isEmpty) {
      showAppToast(context, '没有上一局的板子');
      return;
    }
    if (roles.length != _playerCount) {
      await _promptBoardMismatch(roles.length);
      return;
    }
    await _dealAgain(roles, '已重新发牌');
  }

  Future<void> _doNextGame() async {
    final roles = _room?.board?.roles;
    if (roles == null || roles.isEmpty) {
      showAppToast(context, '没有上一局的板子');
      return;
    }
    if (roles.length != _playerCount) {
      await _promptBoardMismatch(roles.length);
      return;
    }
    // 下一把直接沿用当前座位与板子发牌，不再弹确认框。
    await _dealAgain(roles, '下一局已开始');
  }

  Future<void> _playShuffle({int? variant}) async {
    if (!mounted || _disposed || _room?.isLobby != true) return;
    _shuffleController.stop();
    _shuffleController.value = 0;
    final picked = variant ?? randomShuffleVariant(null, _shuffleVariant);
    _setState(() {
      _shuffleVariant = picked % kShuffleVariantCount;
      _shuffling = true;
      _shuffleDone = false;
      _qrCollapsed = true;
      _qrTouched = true;
    });
    try {
      await _shuffleController.forward().orCancel;
    } catch (_) {
      if (mounted && !_disposed) {
        _setState(() {
          _shuffling = false;
          _shuffleDone = false;
        });
      }
      return;
    }
    if (!mounted || _disposed) return;
    if (_room?.isLobby != true) {
      _setState(() {
        _shuffling = false;
        _shuffleDone = false;
      });
      return;
    }
    // 洗牌结束后直接停在牌堆画面，二维码默认收起，等待上帝点击「开始发牌」。
    _setState(() {
      _shuffling = false;
      _shuffleDone = true;
      _qrCollapsed = true;
      _qrTouched = true;
    });
  }

  Future<void> _resetRoomNow() async {
    _cancelStepSync();
    _narrToken++;
    _narrating = false;
    await _audio.stopSeq();
    await _audio.ambientStop();
    final j = await _action('reset');
    if (j['ok'] == true && mounted) {
      _setState(() => _narrating = false);
      unawaited(_playShuffle());
    }
  }

  Future<void> _doReset() async {
    await _resetRoomNow();
  }

  /// 新开房间：可自定义 4 位房间号（留空随机吉祥号）；创建成功后再重置旧房间，避免占号失败把旧局清掉
  Future<void> _doReopen() async {
    final old = _room;
    if (old == null || _reopening) return;
    final room = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _ReopenRoomSheet(currentRoomId: _roomId),
    );
    if (room == null || !mounted) return;
    if (room.isNotEmpty && room == _roomId) {
      showAppToast(context, '新房间号不能和当前房间号相同；想沿用房间号请用「回到大厅」', ms: 3200);
      return;
    }
    _reopening = true;
    final oldRoomId = _roomId;
    final oldToken = _godToken;
    // 新房间沿用上次板子规格与流程规则（精简模式按新房间人数重新自动判断）
    final inheritSettings = <String, dynamic>{
      'auto': old.settings.manual == null,
      'manual': old.settings.manual == null
          ? null
          : Map<String, int>.from(old.settings.manual!),
    };
    final oldFlow = old.game?.rules.toJson() ?? old.settings.flow;
    if (oldFlow != null)
      inheritSettings['flow'] = Map<String, dynamic>.from(oldFlow);
    final name = old.hostName.trim().isNotEmpty
        ? old.hostName.trim()
        : (_hostNameController.text.trim().isEmpty
              ? '上帝'
              : _hostNameController.text.trim());
    _pollTimer?.cancel();
    _pollTimer = null;
    _cancelStepSync();
    _narrToken++;
    _narrating = false;
    unawaited(_audio.stopSeq());
    unawaited(_audio.ambientStop());
    showAppToast(context, '正在重开房间…', ms: 4000);
    final j = await _api.create(name, room: room);
    _reopening = false;
    if (!mounted || _disposed) return;
    if (j['ok'] == true && j['roomId'] != null && j['godToken'] != null) {
      _audio.unlock();
      final newRoomId = asStr(j['roomId']).toUpperCase();
      final newToken = asStr(j['godToken']);
      GodRoom? newRoom = j['room'] is Map
          ? GodRoom.fromJson(Map<String, dynamic>.from(j['room']))
          : null;
      var newVersion = j['version'] is num ? asInt(j['version']) : null;
      if (newRoom != null) {
        final u = await _api.action(newRoomId, newToken, 'updateSettings', {
          'settings': inheritSettings,
        });
        if (!mounted || _disposed) return;
        if (u['ok'] == true && u['room'] is Map) {
          newRoom = GodRoom.fromJson(Map<String, dynamic>.from(u['room']));
          if (u['version'] is num) newVersion = asInt(u['version']);
        }
      }
      _roomId = newRoomId;
      _godToken = newToken;
      _setState(() {
        _room = newRoom;
        _version = newVersion;
        _poisonMode = false;
        _failCount = 0;
        _netText = '';
        _polling = false;
        _lastPlayerCount = newRoom?.players.length ?? 0;
        _seenShuffleCheerId = newRoom?.shuffleCheer?.id ?? 0;
        _shuffling = false;
        _shuffleDone = false;
      });
      await WwStorage.saveHost(
        HostSession(roomId: _roomId, godToken: _godToken),
      );
      // 新房间创建成功后再把旧房间标记为已迁移，玩家端会自动跟随新房间
      unawaited(
        _api.action(oldRoomId, oldToken, 'redirect', {'roomId': _roomId}),
      );
      if (!mounted || _disposed) return;
      showAppToast(context, '已重开房间，玩家端会自动进入新房间', ms: 3200);
      _enterMain();
    } else {
      showAppToast(context, '重开失败：${errorText(j)}', ms: 3600);
      if (_room != null) _startPolling();
    }
  }

  Future<void> _doFinish(String winner) async {
    _cancelStepSync();
    _narrToken++;
    _setState(() => _narrating = false);
    _audio.unlock();
    final j = await _action('finish', {'winner': winner});
    if (j['ok'] == true) _playWin(winner);
  }

  void _playWin(String winner) {
    _audio.unlock();
    unawaited(_audio.ambientStop());
    unawaited(
      _audio.seq([
        AudioItem.narr(winner == 'wolf' ? 'wolf_win' : 'good_win'),
        const AudioItem.sfx('victory', vol: 0.8),
      ]),
    );
  }

  void _replayWin() {
    final r = _room;
    if (r == null || r.status != 'finished') return;
    _playWin(r.winner == 'wolf' ? 'wolf' : 'good');
  }

  void _onAmbientTap(String key) {
    _audio.unlock();
    if (key == 'howl') {
      _audio.oneShot('wolf_howl', 0.7);
      return;
    }
    if (key == 'night') {
      if (_audio.currentAmbient == 'night_ambience') {
        unawaited(_audio.ambientStop());
      } else {
        unawaited(_audio.ambientStart('night_ambience', kNightVol));
      }
    } else if (key == 'day') {
      if (_audio.currentAmbient == 'day_ambient') {
        unawaited(_audio.ambientStop());
      } else {
        unawaited(_audio.ambientStart('day_ambient', kDayVol));
      }
    } else if (key == 'mute') {
      unawaited(_audio.toggleMute());
    }
    _setState(() {});
  }

  // ---------------- 流程设置 / 夜间操作 ----------------

  Future<void> _openFlowSettings() async {
    final r = _room;
    if (r == null || r.status != 'playing') return;
    final g = _ensureGame();
    _setState(() => _poisonMode = false);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => _FlowSettingsSheet(
        template: g.template,
        counts: r.board?.counts ?? const <String, int>{},
        initial: GameRules(
          order: g.rules.order,
          witchSelfSave: g.rules.witchSelfSave,
          sameGuardSaveDies: g.rules.sameGuardSaveDies,
        ),
        onChanged: (rules) {
          final cur = _ensureGame();
          cur.rules
            ..order = rules.order
            ..witchSelfSave = rules.witchSelfSave
            ..sameGuardSaveDies = rules.sameGuardSaveDies;
          _room?.settings.flow = rules.toJson();
          _setState(() {});
          _queueFlowSync();
          unawaited(_persistFlowRules(rules.toJson()));
        },
      ),
    );
  }

  void _commitFlow(void Function(GameState g) change, {List<int>? deaths}) {
    final g = _ensureGame();
    change(g);
    _setState(() {});
    _queueFlowSync(deaths: deaths);
  }

  /// 把流程规则写进 room.settings.flow，回到大厅 / 重新发牌 / 新开房间后继续生效。
  Future<void> _persistFlowRules(Map<String, dynamic> flow) async {
    if (_roomId.isEmpty || _godToken.isEmpty) return;
    final roomId = _roomId;
    final j = await _api.action(roomId, _godToken, 'updateSettings', {
      'settings': {'flow': flow},
    });
    if (!mounted || _disposed || roomId != _roomId) return;
    if (j['ok'] == true) {
      if (j['version'] is num) _version = asInt(j['version']);
      _room?.settings.flow = Map<String, dynamic>.from(flow);
    }
  }

  void _doKnightDuel(int seat) {
    final r = _room;
    if (r == null) return;
    final g = _ensureGame();
    final out = knightDuel(g, _flowPlayers(), seat);
    if (out == null) return;
    _setState(() {
      for (final s in out.deaths) {
        for (final p in r.players) {
          if (p.seat == s) p.alive = false;
        }
      }
    });
    _queueFlowSync(deaths: out.deaths);
  }

  // ---------------- 弹层：设置 / 更多 / 全场身份 / 全部卡牌 ----------------

  Future<void> _openSettings() async {
    final r = _room;
    if (r == null) return;
    final appearance = await WwStorage.loadLandingAppearance();
    if (!mounted || _disposed) return;
    final b = _currentBoard();
    final boardSummary = b.valid
        ? '$_playerCount 人 · ${boardText(b.counts)}'
        : (_playerCount < kMinPlayers
              ? '至少 2 人入座后自动匹配板子'
              : (b.reason.isEmpty ? '板子还没配好' : b.reason));
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppColors.surface,
      builder: (ctx) => _SettingsSheet(
        room: r,
        playerCount: _playerCount,
        boardSummary: boardSummary,
        initialStylized: appearance.stylized,
        initialStyle: appearance.style,
        onSave: (settings) async {
          final j = await _api.action(_roomId, _godToken, 'updateSettings', {
            'settings': settings,
          });
          if (j['ok'] == true) {
            if (j['room'] is Map) _setState(() => _applyRoom(j));
            return null;
          }
          return '保存失败：${errorText(j)}';
        },
        onBoard: () => Navigator.of(ctx).pop('board'),
        onReopen: () => Navigator.of(ctx).pop('reopen'),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'saved') {
      showAppToast(context, '已保存');
    } else if (action == 'board') {
      await _openBoardEditor();
    } else if (action == 'reopen') {
      await _doReopen();
    }
  }

  Future<void> _openBoardEditor() async {
    final r = _room;
    if (r == null) return;
    final res = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppColors.surface,
      builder: (ctx) => _BoardSheet(
        room: r,
        playerCount: _playerCount,
        onSave: (payload) async {
          final j = await _api.action(_roomId, _godToken, 'updateSettings', {
            'settings': payload,
          });
          if (j['ok'] == true) {
            if (j['room'] is Map) _setState(() => _applyRoom(j));
            return null;
          }
          return '保存失败：${errorText(j)}';
        },
      ),
    );
    if (!mounted || !_disposed || res == null) return;
    if (res == 'saved') showAppToast(context, '板子已保存');
  }

  Future<void> _openProgress({String initialTab = 'flow'}) async {
    final r = _room;
    if (r == null || r.status != 'playing') return;
    final pos = _currentPos();
    final g = _ensureGame();
    final round = r.round < 1 ? 1 : r.round;
    final night = pos.steps[pos.idx].phase == 'night';
    final nodes = historyNodes(g, _flowPlayers());
    final idx = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppColors.surface,
      builder: (ctx) {
        final height = MediaQuery.of(ctx).size.height * 0.82;
        var tab = initialTab;
        return StatefulBuilder(
          builder: (ctx, setSheet) {
            final rounds = <int>[];
            final grouped = <int, List<HistoryNode>>{};
            for (final n in nodes) {
              if (!grouped.containsKey(n.round)) {
                rounds.add(n.round);
                grouped[n.round] = [];
              }
              grouped[n.round]!.add(n);
            }
            rounds.sort((a, b) => b.compareTo(a));
            return SizedBox(
              height: height,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 2, 20, 12),
                    child: Row(
                      children: [
                        Text(
                          tab == 'flow'
                              ? (night ? '第 $round 夜 · 流程' : '第 $round 天 · 流程')
                              : '历史主要节点',
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const Spacer(),
                        if (tab == 'flow')
                          const Text(
                            '仅可回跳更早步骤',
                            style: TextStyle(
                              color: AppColors.muted,
                              fontSize: 12,
                            ),
                          ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                    child: Container(
                      height: 46,
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: AppColors.surface2,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        children: [
                          _SegButton(
                            label: '流程',
                            active: tab == 'flow',
                            onTap: () => setSheet(() => tab = 'flow'),
                          ),
                          _SegButton(
                            label: '历史节点',
                            active: tab == 'history',
                            onTap: () => setSheet(() => tab = 'history'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Expanded(
                    child: tab == 'flow'
                        ? ListView.builder(
                            padding: const EdgeInsets.fromLTRB(16, 2, 16, 22),
                            itemCount: pos.steps.length,
                            itemBuilder: (_, i) {
                              final step = pos.steps[i];
                              final cur = i == pos.idx;
                              final canJump = _overviewJumpAllowed(
                                pos,
                                i,
                                g.nightLocked,
                              );
                              final fg = cur
                                  ? AppBtn.textStrong
                                  : (canJump ? AppBtn.text : AppBtn.textDim);
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: Material(
                                  color: AppBtn.bg,
                                  borderRadius: BorderRadius.circular(14),
                                  clipBehavior: Clip.antiAlias,
                                  child: InkWell(
                                    onTap: () {
                                      if (cur) return;
                                      if (canJump) {
                                        Navigator.pop(ctx, i);
                                      } else if (i < pos.idx) {
                                        showAppToast(context, '已结算的夜间步骤不可回跳');
                                      }
                                    },
                                    child: Container(
                                      height: 50,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 16,
                                      ),
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(14),
                                        border: Border.all(
                                          color: cur
                                              ? AppBtn.borderStrong
                                              : (canJump
                                                    ? AppBtn.borderWeak
                                                    : AppBtn.borderWeak
                                                          .withValues(
                                                            alpha: 0.08,
                                                          )),
                                        ),
                                      ),
                                      child: Row(
                                        children: [
                                          SizedBox(
                                            width: 26,
                                            child: Text(
                                              '${i + 1}',
                                              style: TextStyle(
                                                color: cur
                                                    ? AppBtn.textWeak
                                                    : AppBtn.textDim,
                                                fontSize: 12,
                                                fontWeight: FontWeight.w700,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures(),
                                                ],
                                              ),
                                            ),
                                          ),
                                          Expanded(
                                            child: Text(
                                              step.text,
                                              style: TextStyle(
                                                color: fg,
                                                fontSize: 16,
                                                fontWeight: cur
                                                    ? FontWeight.w800
                                                    : FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                          if (cur)
                                            const Text(
                                              '当前',
                                              style: TextStyle(
                                                color: AppBtn.textWeak,
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            )
                                          else if (canJump)
                                            const Icon(
                                              Icons.chevron_right_rounded,
                                              color: AppBtn.textWeak,
                                              size: 20,
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          )
                        : (rounds.isEmpty
                              ? const Center(
                                  child: Text(
                                    '还没有可回溯的节点',
                                    style: TextStyle(
                                      color: AppColors.muted,
                                      fontSize: 13,
                                    ),
                                  ),
                                )
                              : ListView.builder(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    2,
                                    16,
                                    22,
                                  ),
                                  itemCount: rounds.length,
                                  itemBuilder: (_, ri) {
                                    final rd = rounds[ri];
                                    final list = grouped[rd]!;
                                    final live =
                                        rd == g.round &&
                                        !(g.dawn.resolved &&
                                            g.dawn.round == g.round);
                                    return Padding(
                                      padding: const EdgeInsets.only(
                                        bottom: 12,
                                      ),
                                      child: Container(
                                        padding: const EdgeInsets.fromLTRB(
                                          14,
                                          12,
                                          14,
                                          12,
                                        ),
                                        decoration: BoxDecoration(
                                          color: AppColors.surface2,
                                          borderRadius: BorderRadius.circular(
                                            16,
                                          ),
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Text(
                                                  '第 $rd 夜',
                                                  style: const TextStyle(
                                                    color: AppColors.white,
                                                    fontSize: 14,
                                                    fontWeight: FontWeight.w800,
                                                  ),
                                                ),
                                                const Spacer(),
                                                Text(
                                                  live ? '进行中' : '已结算',
                                                  style: TextStyle(
                                                    color: live
                                                        ? AppColors.white
                                                        : AppColors.muted,
                                                    fontSize: 11,
                                                    fontWeight: live
                                                        ? FontWeight.w700
                                                        : FontWeight.w500,
                                                  ),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 8),
                                            for (final n in list)
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                  bottom: 6,
                                                ),
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Row(
                                                      crossAxisAlignment:
                                                          CrossAxisAlignment
                                                              .start,
                                                      children: [
                                                        SizedBox(
                                                          width: 52,
                                                          child: Text(
                                                            n.label,
                                                            style:
                                                                const TextStyle(
                                                                  color:
                                                                      AppColors
                                                                          .muted,
                                                                  fontSize: 12,
                                                                  height: 1.45,
                                                                ),
                                                          ),
                                                        ),
                                                        Expanded(
                                                          child: Text(
                                                            n.value.isEmpty
                                                                ? '—'
                                                                : n.value,
                                                            style: TextStyle(
                                                              color: AppColors
                                                                  .white,
                                                              fontSize:
                                                                  n.phase ==
                                                                      'dawn'
                                                                  ? 14
                                                                  : 13,
                                                              fontWeight:
                                                                  n.phase ==
                                                                      'dawn'
                                                                  ? FontWeight
                                                                        .w800
                                                                  : FontWeight
                                                                        .w600,
                                                              height: 1.4,
                                                            ),
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                    if (n.detail.isNotEmpty)
                                                      Padding(
                                                        padding:
                                                            const EdgeInsets.only(
                                                              left: 52,
                                                              top: 2,
                                                            ),
                                                        child: Text(
                                                          n.detail,
                                                          style:
                                                              const TextStyle(
                                                                color: AppColors
                                                                    .muted,
                                                                fontSize: 11,
                                                                height: 1.45,
                                                              ),
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    );
                                  },
                                )),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
    if (!mounted || idx == null) return;
    _jumpStep(idx);
  }

  Future<void> _openMore() async {
    final r = _room;
    if (r == null) return;
    final minimal = _isMinimal(r);
    Widget divider() => Container(
      height: 1,
      margin: const EdgeInsets.symmetric(horizontal: 22, vertical: 6),
      color: AppColors.line,
    );
    final pick = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      builder: (ctx) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(22, 0, 22, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '更多',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              if (!minimal) ...[
                _SheetMenuItem(
                  label: '流程设置',
                  onTap: () => Navigator.pop(ctx, 'flow'),
                ),
                _SheetMenuItem(
                  label: '历史节点',
                  onTap: () => Navigator.pop(ctx, 'history'),
                ),
              ],
              _SheetMenuItem(
                label: '自动播报：${_autoNarrate ? '开' : '关'}',
                onTap: () => Navigator.pop(ctx, 'autonarr'),
              ),
              if (!minimal) ...[
                _SheetMenuItem(
                  label: '播放狼嚎',
                  onTap: () => Navigator.pop(ctx, 'howl'),
                ),
                _SheetMenuItem(
                  label: '全场身份',
                  onTap: () => Navigator.pop(ctx, 'seats'),
                ),
                _SheetMenuItem(
                  label: '全部卡牌',
                  onTap: () => Navigator.pop(ctx, 'gallery'),
                ),
                divider(),
                _SheetMenuItem(
                  label: '重新发牌',
                  onTap: () => Navigator.pop(ctx, 'restart'),
                ),
                _SheetMenuItem(
                  label: '狼人胜利',
                  onTap: () => Navigator.pop(ctx, 'finish_wolf'),
                ),
                _SheetMenuItem(
                  label: '好人胜利',
                  onTap: () => Navigator.pop(ctx, 'finish_good'),
                ),
              ],
              _SheetMenuItem(
                label: '下一把（相同板子）',
                onTap: () => Navigator.pop(ctx, 'next'),
              ),
              divider(),
              _SheetMenuItem(
                label: '重开房间',
                muted: true,
                onTap: () => Navigator.pop(ctx, 'reopen'),
              ),
              _SheetMenuItem(
                label: '回到大厅',
                muted: true,
                onTap: () => Navigator.pop(ctx, 'reset'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || pick == null) return;
    switch (pick) {
      case 'flow':
        await _openFlowSettings();
      case 'history':
        await _openProgress(initialTab: 'history');
      case 'autonarr':
        _toggleAutoNarrate();
      case 'howl':
        _onAmbientTap('howl');
      case 'seats':
        _openSeats();
      case 'gallery':
        _openGallery();
      case 'restart':
        await _doRestart();
      case 'next':
        await _doNextGame();
      case 'finish_wolf':
        await _doFinish('wolf');
      case 'finish_good':
        await _doFinish('good');
      case 'reopen':
        await _doReopen();
      case 'reset':
        await _doReset();
    }
  }

  void _toggleAutoNarrate() {
    final next = !_autoNarrate;
    _vibrate();
    _setState(() => _autoNarrate = next);
    unawaited(WwStorage.saveAutoNarrate(next));
    if (!next) _cancelNarration();
    if (mounted) showAppToast(context, next ? '已开启自动播报' : '已关闭自动播报');
  }

  void _openSeats() {
    final r = _room;
    if (r == null) return;
    final players = List<PlayerRec>.from(r.players)
      ..sort((a, b) => a.seat.compareTo(b.seat));
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        final height = MediaQuery.of(ctx).size.height * 0.86;
        return SizedBox(
          height: height,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 0, 22, 10),
                child: Row(
                  children: [
                    const Text(
                      '全场身份',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '${players.length} 人',
                      style: const TextStyle(
                        color: AppColors.muted,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: players.isEmpty
                    ? const Center(
                        child: Text(
                          '还没有玩家入座',
                          style: TextStyle(color: AppColors.muted),
                        ),
                      )
                    : GridView.builder(
                        padding: const EdgeInsets.fromLTRB(18, 4, 18, 24),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2,
                              crossAxisSpacing: 10,
                              mainAxisSpacing: 10,
                              childAspectRatio: 1.55,
                            ),
                        itemCount: players.length,
                        itemBuilder: (_, i) {
                          final p = players[i];
                          final role = p.role == null ? null : kRoles[p.role];
                          final cardAspect =
                              role?.cardAspect ?? kCardBackAspect;
                          return Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: AppColors.surface2,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Row(
                              children: [
                                SizedBox(
                                  height: 62,
                                  child: AspectRatio(
                                    aspectRatio: cardAspect,
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(8),
                                      child: Image.asset(
                                        role?.card ?? 'assets/cards/back.webp',
                                        fit: BoxFit.cover,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '${p.seat} 号',
                                        style: const TextStyle(
                                          color: AppColors.muted,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        p.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: AppColors.white,
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        role?.name ?? '未发牌',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: AppColors.gray,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _openGallery() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        final height = MediaQuery.of(ctx).size.height * 0.9;
        final entries =
            <({String name, String brief, String card, double aspect})>[
              for (final key in kRoleOrder)
                (
                  name: kRoles[key]!.name,
                  brief: kRoles[key]!.brief,
                  card: kRoles[key]!.card,
                  aspect: kRoles[key]!.cardAspect,
                ),
              (
                name: '卡背',
                brief: '未翻开的身份牌。',
                card: 'assets/cards/back.webp',
                aspect: kCardBackAspect,
              ),
            ];
        return SizedBox(
          height: height,
          child: Column(
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(22, 0, 22, 10),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '全部卡牌',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              Expanded(
                child: GridView.builder(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    crossAxisSpacing: 14,
                    mainAxisSpacing: 18,
                    childAspectRatio: 0.47,
                  ),
                  itemCount: entries.length,
                  itemBuilder: (_, i) {
                    final e = entries[i];
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AspectRatio(
                          aspectRatio: 2 / 3,
                          child: Center(
                            child: AspectRatio(
                              aspectRatio: e.aspect,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(14),
                                child: Image.asset(e.card, fit: BoxFit.cover),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          e.name,
                          style: const TextStyle(
                            color: AppColors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Expanded(
                          child: Text(
                            e.brief,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AppColors.muted,
                              fontSize: 11,
                              height: 1.4,
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _copyLink() async {
    await Clipboard.setData(ClipboardData(text: playerUrlFor(_roomId)));
    if (mounted) showAppToast(context, '邀请链接已复制');
  }

  Future<void> _copyCode() async {
    await Clipboard.setData(ClipboardData(text: _roomId));
    if (mounted) showAppToast(context, '房间号已复制');
  }

  // ---------------- 构建 ----------------

  @override
  Widget build(BuildContext context) {
    final r = _room;
    // 离开房间直接返回首页：房间与上帝凭证已保存在本地，可从首页继续恢复。
    return Scaffold(
      backgroundColor: AppColors.black,
      body: SafeArea(
        bottom: false,
        child: r == null
            ? _buildCreate()
            : (r.isLobby ? _buildLobby(r) : _buildPlay(r)),
      ),
    );
  }

  Widget _buildCreate() {
    final kbOpen = MediaQuery.of(context).viewInsets.bottom > 0;
    return Column(
      children: [
        const TopBar(title: '上帝端'),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              return SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.fromLTRB(28, kbOpen ? 8 : 24, 28, 12),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: (constraints.maxHeight - (kbOpen ? 20 : 36))
                        .clamp(0.0, double.infinity),
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 360),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (!kbOpen) ...[
                            Center(
                              child: Image.asset(
                                'assets/branding/logo_mark.png',
                                width: 88,
                                height: 88,
                                filterQuality: FilterQuality.high,
                              ),
                            ),
                            const SizedBox(height: 22),
                          ],
                          Center(
                            child: Text(
                              '开一间房',
                              style: TextStyle(
                                color: AppColors.white,
                                fontSize: kbOpen ? 22 : 30,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1,
                              ),
                            ),
                          ),
                          if (!kbOpen) ...[
                            const SizedBox(height: 10),
                            const Center(
                              child: Text(
                                '玩家扫码或输入房间号入座',
                                style: TextStyle(
                                  color: AppColors.muted,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ],
                          SizedBox(height: kbOpen ? 18 : 36),
                          const Text(
                            '你的称呼',
                            style: TextStyle(
                              color: AppColors.gray,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _hostNameController,
                            enabled: !_creating && !_restoring,
                            maxLength: 16,
                            textInputAction: TextInputAction.next,
                            style: const TextStyle(
                              color: AppColors.white,
                              fontSize: 16,
                            ),
                            decoration: const InputDecoration(
                              hintText: '上帝',
                              counterText: '',
                            ),
                            onSubmitted: (_) => _roomCodeFocus.requestFocus(),
                          ),
                          const SizedBox(height: 16),
                          const Text(
                            '房间号（可选）',
                            style: TextStyle(
                              color: AppColors.gray,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _roomCodeController,
                            focusNode: _roomCodeFocus,
                            enabled: !_creating && !_restoring,
                            maxLength: 4,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                            textInputAction: TextInputAction.done,
                            style: const TextStyle(
                              color: AppColors.white,
                              fontSize: 16,
                            ),
                            decoration: const InputDecoration(
                              hintText: '留空随机吉祥号',
                              counterText: '',
                            ),
                            onSubmitted: (_) => _doCreate(),
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            '4 位数字，留空随机使用 2026、2027、6666、8888 等吉祥号',
                            style: TextStyle(
                              color: AppColors.muted,
                              fontSize: 11,
                              height: 1.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(28, 6, 28, 14),
            child: Align(
              alignment: Alignment.center,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_createError.isNotEmpty) ...[
                      ErrorBanner(_createError),
                      const SizedBox(height: 12),
                    ],
                    AppButton(
                      label: _restoring ? '正在恢复上次的房间…' : '创建房间',
                      loading: _creating || _restoring,
                      onTap: _creating || _restoring ? null : _doCreate,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _kickPlayer(PlayerRec p) async {
    _vibrate();
    final j = await _action('kick', {'seat': p.seat});
    if (j['ok'] == true && mounted) {
      showAppToast(context, '已移出 ${p.name}');
    }
  }

  Future<void> _addBots(int count) async {
    final r = _room;
    if (r == null || !r.isLobby || count <= 0) return;
    _vibrate();
    final before = _playerCount;
    final j = await _action('addBots', {'count': count});
    if (!mounted || _disposed) return;
    if (j['ok'] == true) {
      final added = _playerCount - before;
      showAppToast(context, '已添加 $added 名人机');
    }
  }

  Future<void> _clearBots() async {
    final r = _room;
    if (r == null || !r.isLobby) return;
    _vibrate();
    final j = await _action('clearBots');
    if (!mounted || _disposed) return;
    if (j['ok'] == true) {
      final removed = asInt(j['removed']);
      showAppToast(context, removed > 0 ? '已清空 $removed 名人机' : '没有可清空的人机');
    }
  }

  Future<void> _openTransferGod() async {
    final r = _room;
    if (r == null || !r.isLobby || _transferringGod) return;
    final targets = r.players.where((p) => !p.isBot).toList()
      ..sort((a, b) => a.seat.compareTo(b.seat));
    if (targets.isEmpty) {
      showAppToast(context, '还没有真人玩家入座，暂时不能转让');
      return;
    }
    final seat = await showModalBottomSheet<int>(
      context: context,
      useSafeArea: true,
      builder: (ctx) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(22, 0, 22, 6),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '转让上帝',
                    style: TextStyle(
                      color: AppColors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(22, 0, 22, 12),
                child: Text(
                  '点击接任上帝的真人玩家即可直接转让：你会变成玩家，坐到对方原来的座位，对方设备会自动切到上帝端。',
                  style: TextStyle(
                    color: AppColors.muted,
                    fontSize: 12,
                    height: 1.5,
                  ),
                ),
              ),
              for (final p in targets)
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
                  child: Material(
                    color: AppBtn.bg,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: const BorderSide(color: AppBtn.border),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => Navigator.of(ctx).pop(p.seat),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 13,
                        ),
                        child: Row(
                          children: [
                            Text(
                              '${p.seat} 号',
                              style: const TextStyle(
                                color: AppBtn.textWeak,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                p.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: AppBtn.text,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const Text(
                              '转让 ›',
                              style: TextStyle(
                                color: AppBtn.textStrong,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || _disposed || seat == null) return;
    PlayerRec? target;
    for (final p in targets) {
      if (p.seat == seat) {
        target = p;
        break;
      }
    }
    if (target == null) return;
    // 底部弹层里点选玩家就是明确选择，直接转让，不再弹二次确认。
    await _transferGod(target);
  }

  Future<void> _transferGod(PlayerRec target) async {
    if (_transferringGod || _roomId.isEmpty || _godToken.isEmpty) return;
    _transferringGod = true;
    _vibrate();
    final roomId = _roomId;
    final j = await _api.action(roomId, _godToken, 'transferGod', {
      'seat': target.seat,
    });
    if (!mounted || _disposed) {
      _transferringGod = false;
      return;
    }
    if (j['ok'] != true || j['playerToken'] == null) {
      _transferringGod = false;
      showAppToast(context, '转让失败：${errorText(j)}');
      unawaited(_refreshState());
      return;
    }
    final session = PlayerSession(
      token: asStr(j['playerToken']),
      name: asStr(j['name'], asStr(_room?.hostName, '上帝')),
      seat: asInt(j['seat'], target.seat),
    );
    _pollTimer?.cancel();
    _pollTimer = null;
    _syncTimer?.cancel();
    _syncTimer = null;
    _narrToken++;
    unawaited(_audio.stopSeq());
    unawaited(_audio.ambientStop());
    unawaited(_updateWake(false));
    await WwStorage.savePlayer(roomId, session);
    await WwStorage.clearHost();
    if (!mounted || _disposed) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(builder: (_) => PlayerPage(initialRoom: roomId)),
    );
  }

  Future<void> _toggleLobbyLock() async {
    final r = _room;
    if (r == null || !r.isLobby) return;
    _vibrate();
    final locked = !r.locked;
    final j = await _api.action(_roomId, _godToken, 'updateSettings', {
      'settings': {'locked': locked},
    });
    if (!mounted || _disposed) return;
    if (j['ok'] == true) {
      _setState(() => _applyRoom(j));
      showAppToast(context, locked ? '已锁定房间' : '已解锁房间');
    } else {
      showAppToast(context, '操作失败：${errorText(j)}');
      unawaited(_refreshState());
    }
  }

  Future<void> _openLobbyManage() async {
    final room = _room;
    if (room == null || !room.isLobby) return;
    _vibrate();
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheet) {
            final r = _room;
            if (r == null || !r.isLobby) return const SizedBox.shrink();
            final players = List<PlayerRec>.from(r.players)
              ..sort((a, b) => a.seat.compareTo(b.seat));
            final n = players.length;
            final botCount = players.where((p) => p.isBot).length;
            final botTarget = 12 < r.maxPlayers ? 12 : r.maxPlayers;
            final fillAdd = botTarget - n > 0 ? botTarget - n : 0;
            final b = _currentBoard();
            final maxP = r.maxPlayers;

            void closeThen(Future<void> Function() fn) {
              Navigator.of(ctx).pop();
              Future<void>.delayed(const Duration(milliseconds: 220), () {
                if (mounted && !_disposed) unawaited(fn());
              });
            }

            return SafeArea(
              top: false,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(context).size.height * 0.82,
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              '名单与管理',
                              style: TextStyle(
                                color: AppColors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.of(ctx).pop(),
                            icon: const Icon(
                              Icons.close_rounded,
                              color: AppColors.white,
                              size: 22,
                            ),
                            tooltip: '关闭',
                          ),
                        ],
                      ),
                      Row(
                        children: [
                          const Text(
                            '入座名单',
                            style: TextStyle(
                              color: AppColors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            '$n / $maxP · 点击座位可移出',
                            style: const TextStyle(
                              color: AppColors.dim,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (players.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Text(
                            '还没有玩家入座',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: AppColors.muted,
                              fontSize: 13,
                            ),
                          ),
                        )
                      else
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final p in players)
                              Material(
                                color: p.isBot
                                    ? AppColors.surface2
                                    : AppColors.surface,
                                shape: p.isBot
                                    ? const StadiumBorder(
                                        side: BorderSide(color: AppColors.line),
                                      )
                                    : const StadiumBorder(),
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  onTap: () async {
                                    await _kickPlayer(p);
                                    if (mounted && !_disposed) setSheet(() {});
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      11,
                                      6,
                                      8,
                                      6,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text.rich(
                                          TextSpan(
                                            children: [
                                              TextSpan(
                                                text: '${p.seat}',
                                                style: const TextStyle(
                                                  color: AppColors.white,
                                                  fontWeight: FontWeight.w800,
                                                  fontSize: 13,
                                                ),
                                              ),
                                              TextSpan(
                                                text: '  ${p.name}',
                                                style: TextStyle(
                                                  color: p.isBot
                                                      ? AppColors.muted
                                                      : AppColors.gray,
                                                  fontSize: 13,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 5),
                                        const Icon(
                                          Icons.close_rounded,
                                          color: AppColors.dim,
                                          size: 14,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      if (botCount > 0) ...[
                        const SizedBox(height: 8),
                        Text(
                          '$botCount 名人机仅用于上帝排练或补位，点击人机座位可移出',
                          style: const TextStyle(
                            color: AppColors.dim,
                            fontSize: 11,
                            height: 1.4,
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      Material(
                        color: AppColors.surface,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(
                            color: b.valid ? AppColors.line : AppColors.white,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => closeThen(_openBoardEditor),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    b.valid
                                        ? '本局板子 · $n 人：${boardText(b.counts)}'
                                        : '板子需要调整：${b.reason.isEmpty ? '板子还没配好' : b.reason}',
                                    style: TextStyle(
                                      color: b.valid
                                          ? AppColors.muted
                                          : AppColors.white,
                                      fontSize: 12,
                                      height: 1.5,
                                      fontWeight: b.valid
                                          ? FontWeight.w400
                                          : FontWeight.w600,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                const Text(
                                  '调整板子 ›',
                                  style: TextStyle(
                                    color: AppBtn.text,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _LobbyMiniButton(
                            label: r.locked ? '已锁定 · 点击解锁' : '锁定房间',
                            onTap: () async {
                              await _toggleLobbyLock();
                              if (mounted && !_disposed) setSheet(() {});
                            },
                          ),
                          _LobbyMiniButton(
                            label: '＋ 添加人机',
                            onTap: n < maxP
                                ? () async {
                                    await _addBots(1);
                                    if (mounted && !_disposed) setSheet(() {});
                                  }
                                : null,
                          ),
                          if (fillAdd > 0)
                            _LobbyMiniButton(
                              label: '补到 $botTarget 人（+$fillAdd）',
                              onTap: () async {
                                await _addBots(fillAdd);
                                if (mounted && !_disposed) setSheet(() {});
                              },
                            ),
                          if (botCount > 0)
                            _LobbyMiniButton(
                              label: '清空人机',
                              onTap: () async {
                                await _clearBots();
                                if (mounted && !_disposed) setSheet(() {});
                              },
                            ),
                          _LobbyMiniButton(
                            label: '转让上帝',
                            onTap: () => closeThen(_openTransferGod),
                          ),
                          _LobbyMiniButton(
                            label: '重新洗牌',
                            onTap: () => closeThen(_playShuffle),
                          ),
                          _LobbyMiniButton(label: '复制邀请链接', onTap: _copyLink),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  /// 洗牌结束后的牌堆待发牌画面：整屏只突出牌堆和「开始发牌」，二维码与其他信息全部收起。
  Widget _buildDeckReady(GodRoom r, String reason, bool canStart, int n) {
    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final stageW = math.min(constraints.maxWidth, 560.0);
          final actionW = math.min(constraints.maxWidth - 40, 320.0);
          return Stack(
            children: [
              Positioned.fill(
                child: Center(
                  child: SizedBox(
                    width: stageW,
                    height: constraints.maxHeight,
                    child: IgnorePointer(
                      child: ShuffleDeck(
                        animation: _shuffleController,
                        variant: _shuffleVariant,
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 6,
                left: 6,
                child: TextButton(
                  onPressed: () => _setState(() => _shuffleDone = false),
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.muted,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    minimumSize: const Size(0, 36),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    textStyle: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  child: const Text('‹ 返回大厅'),
                ),
              ),
              Positioned(
                top: 16,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  child: Center(
                    child: Text(
                      '牌堆已就绪',
                      style: TextStyle(
                        color: AppColors.dim,
                        fontSize: 10,
                        letterSpacing: 3,
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 20,
                right: 20,
                bottom: 18,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (reason.isNotEmpty) ...[
                      Text(
                        reason,
                        style: const TextStyle(
                          color: AppColors.muted,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    Text(
                      '房间 $_roomId  ·  $n / ${r.maxPlayers} 人',
                      style: const TextStyle(
                        color: AppColors.dim,
                        fontSize: 11,
                        letterSpacing: 1.2,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: actionW,
                      child: _LobbyStartButton(
                        label: '开始发牌',
                        onTap: canStart ? _doStart : null,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextButton(
                      onPressed: canStart ? _playShuffle : null,
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.gray,
                        disabledForegroundColor: AppColors.dim,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        minimumSize: const Size(0, 36),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        textStyle: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      child: const Text('重新洗牌'),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildLobby(GodRoom r) {
    final b = _currentBoard();
    final n = _playerCount;
    final reason = _shuffling
        ? '正在洗牌，完成后即可发牌'
        : (n < kMinPlayers ? '至少 2 人入座' : (b.valid ? '' : b.reason));
    final canStart = reason.isEmpty && !_shuffling;

    Widget lobbyLink(String label, VoidCallback onTap) => TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        foregroundColor: AppColors.gray,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        minimumSize: const Size(0, 36),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          letterSpacing: 0.2,
        ),
      ),
      child: Text(label),
    );

    Widget whiteAction(
      String label,
      VoidCallback onTap, {
      double fontSize = 15,
      FontWeight fontWeight = FontWeight.w500,
    }) => TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        foregroundColor: AppColors.white,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        minimumSize: const Size(0, 38),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        backgroundColor: Colors.transparent,
        shape: const RoundedRectangleBorder(),
        textStyle: TextStyle(
          fontSize: fontSize,
          fontWeight: fontWeight,
          letterSpacing: 0.2,
        ),
      ),
      child: Text(label),
    );

    Widget topTextAction(String label, VoidCallback onTap) => TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        foregroundColor: AppColors.white,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        minimumSize: const Size(44, 36),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        backgroundColor: Colors.transparent,
        shape: const RoundedRectangleBorder(),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
      ),
      child: Text(label),
    );

    final topBar = TopBar(
      title: '狼人杀',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          NetBadge(text: _netText),
          if (_netText.isNotEmpty) const SizedBox(width: 4),
          topTextAction('图鉴', _openGallery),
          topTextAction('设置', _openSettings),
        ],
      ),
    );

    // 洗牌时整屏都是牌堆舞台：顶栏和其他控件全部隐藏，仅留角落里的极弱提示。
    if (_shuffling) {
      return SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final stageW = math.min(constraints.maxWidth, 560.0);
            return Stack(
              children: [
                Positioned.fill(
                  child: Center(
                    child: SizedBox(
                      width: stageW,
                      height: constraints.maxHeight,
                      child: ShuffleDeck(
                        animation: _shuffleController,
                        variant: _shuffleVariant,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: 10,
                  left: 0,
                  right: 0,
                  child: IgnorePointer(
                    child: Center(
                      child: Text(
                        '正在洗牌',
                        style: TextStyle(
                          color: AppColors.dim,
                          fontSize: 10,
                          letterSpacing: 3,
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  bottom: 8,
                  left: 0,
                  right: 0,
                  child: IgnorePointer(
                    child: Center(
                      child: Text(
                        '牌堆洗牌中…  ·  房间 $_roomId  ·  已入座 $n / ${r.maxPlayers}',
                        style: const TextStyle(
                          color: AppColors.dim,
                          fontSize: 10,
                          letterSpacing: 0.5,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      );
    }

    // 洗牌结束后停在牌堆待发牌画面。
    if (_shuffleDone) {
      return _buildDeckReady(r, reason, canStart, n);
    }

    return Column(
      children: [
        topBar,
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final contentW = math.min(constraints.maxWidth, 420.0);
              final qrCollapsed = _qrCollapsed || (n >= 10 && !_qrTouched);
              final qrSize = math
                  .min(contentW * 0.54, constraints.maxHeight * 0.42)
                  .clamp(150.0, 230.0);
              return SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: math.max(0, constraints.maxHeight),
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text(
                                '扫码入座',
                                style: TextStyle(
                                  color: AppColors.muted,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                  letterSpacing: 2,
                                ),
                              ),
                              const SizedBox(width: 10),
                              whiteAction(
                                qrCollapsed ? '展开二维码' : '收起二维码',
                                () {
                                  setState(() {
                                    _qrTouched = true;
                                    _qrCollapsed = !qrCollapsed;
                                  });
                                },
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ],
                          ),
                          if (!qrCollapsed) ...[
                            const SizedBox(height: 12),
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: AppColors.white,
                                borderRadius: BorderRadius.circular(24),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x1FFFFFFF),
                                    blurRadius: 40,
                                    spreadRadius: 1,
                                  ),
                                ],
                              ),
                              child: QrImageView(
                                data: playerUrlFor(_roomId),
                                version: QrVersions.auto,
                                size: qrSize,
                                backgroundColor: AppColors.white,
                                eyeStyle: const QrEyeStyle(
                                  eyeShape: QrEyeShape.square,
                                  color: AppColors.black,
                                ),
                                dataModuleStyle: const QrDataModuleStyle(
                                  dataModuleShape: QrDataModuleShape.square,
                                  color: AppColors.black,
                                ),
                                gapless: true,
                                padding: EdgeInsets.zero,
                                semanticsLabel: '玩家入座二维码',
                              ),
                            ),
                          ],
                          SizedBox(height: qrCollapsed ? 26 : 24),
                          Material(
                            color: Colors.transparent,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: _copyCode,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 2,
                                ),
                                child: Text(
                                  _roomId,
                                  style: const TextStyle(
                                    color: AppColors.white,
                                    fontSize: 46,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 6,
                                    height: 1.06,
                                    fontFeatures: [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              whiteAction('复制房间号', _copyCode),
                              const SizedBox(width: 12),
                              whiteAction('复制邀请链接', _copyLink),
                            ],
                          ),
                          const SizedBox(height: 16),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '$n / ${r.maxPlayers}',
                                style: const TextStyle(
                                  color: AppColors.gray,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w600,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                              const SizedBox(width: 16),
                              Material(
                                color: r.locked
                                    ? AppColors.white
                                    : AppColors.surface,
                                shape: StadiumBorder(
                                  side: BorderSide(
                                    color: r.locked
                                        ? AppColors.white
                                        : AppBtn.borderWeak,
                                  ),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  onTap: _toggleLobbyLock,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 18,
                                      vertical: 9,
                                    ),
                                    child: Text(
                                      r.locked ? '已锁定' : '锁定房间',
                                      style: TextStyle(
                                        color: r.locked
                                            ? AppColors.black
                                            : AppColors.white,
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            alignment: WrapAlignment.center,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 2,
                            children: [
                              lobbyLink('转让上帝', _openTransferGod),
                              lobbyLink('重新洗牌', _playShuffle),
                              lobbyLink('名单与管理 ›', _openLobbyManage),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (reason.isNotEmpty) ...[
                  Text(
                    reason,
                    style: const TextStyle(
                      color: AppColors.muted,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                _LobbyStartButton(
                  label: _shuffling ? '洗牌中…' : '开始发牌',
                  onTap: canStart ? _doStart : null,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  String _roleSeatsText(CueStep st, GameState g, List<PlayerRec> players) {
    if (st.phase != 'night' || st.role == null) return '';
    final fps = _flowPlayers();
    bool isWolfNow(PlayerRec p) {
      for (final f in fps) {
        if (f.seat == p.seat) return flowIsWolfNow(g, f);
      }
      return false;
    }

    final wolfStep = st.action == 'wolf';
    final seats = <int>[];
    for (final p in players) {
      if (!p.alive) continue;
      if (wolfStep) {
        if (isWolfNow(p)) seats.add(p.seat);
      } else if (p.role == st.role) {
        seats.add(p.seat);
      }
    }
    if (seats.isEmpty) return '';
    seats.sort();
    final label = wolfStep ? '狼队' : (kRoles[st.role!]?.name ?? st.role!);
    return '$label · ${seats.join(' / ')} 号';
  }

  Widget _buildPlay(GodRoom r) {
    final finished = r.isFinished;
    if (finished) return _buildFinished(r);

    final minimal = _isMinimal(r);
    final g = minimal
        ? _initialGameFor(r, r.board?.counts ?? const <String, int>{})
        : _ensureGame();
    final pos = _currentPos();
    final st = pos.steps[pos.idx];
    final round = r.round < 1 ? 1 : r.round;
    final night = st.phase == 'night';
    final meta =
        '${night ? '第 $round 夜' : '第 $round 天'} · ${pos.idx + 1} / ${pos.steps.length}';
    final roleMeta = minimal ? '' : _roleSeatsText(st, g, r.players);
    const flowLine = '流程设置';
    final canPrev =
        !minimal &&
        pos.idx > 0 &&
        st.key != 'day_break' &&
        st.key != 'dawn_report';
    final canNext = minimal ? true : flowStepResolved(g, st, _flowPlayers());
    final showPanel = !minimal && _panelVisible(st);
    final cueSize = showPanel
        ? (st.text.length <= 6 ? 34.0 : (st.text.length <= 9 ? 30.0 : 26.0))
        : (st.text.length <= 6 ? 40.0 : (st.text.length <= 9 ? 33.0 : 28.0));

    return Column(
      children: [
        TopBar(
          title: '房间 $_roomId',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              NetBadge(text: _netText),
              if (_netText.isNotEmpty) const SizedBox(width: 4),
              _buildMuteIconButton(),
              const SizedBox(width: 2),
              TextAction('下一把', onTap: _doNextGame),
              TextAction('更多', onTap: _openMore),
            ],
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              children: [
                const SizedBox(height: 8),
                if (minimal)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    child: Text(
                      meta,
                      style: const TextStyle(
                        color: AppColors.muted,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 2,
                      ),
                    ),
                  )
                else
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => _openProgress(),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              meta,
                              style: const TextStyle(
                                color: AppColors.muted,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 2,
                              ),
                            ),
                            const SizedBox(width: 2),
                            const Icon(
                              Icons.expand_more_rounded,
                              color: AppColors.muted,
                              size: 16,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (minimal)
                  const Padding(
                    padding: EdgeInsets.only(top: 2, bottom: 2),
                    child: Text(
                      '精简模式 · 只发牌与提词，不记牌',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: AppColors.dim,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.4,
                      ),
                    ),
                  ),
                if (roleMeta.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2, bottom: 2),
                    child: Text(
                      roleMeta,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: AppColors.gray,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ),
                if (!minimal)
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: _openFlowSettings,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        child: Text(
                          flowLine,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: AppColors.gray,
                            fontSize: 11,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ),
                  ),
                Expanded(
                  child: showPanel
                      ? SingleChildScrollView(
                          padding: const EdgeInsets.only(top: 8, bottom: 10),
                          child: Column(
                            children: [
                              AnimatedSwitcher(
                                duration: const Duration(milliseconds: 180),
                                child: Column(
                                  key: ValueKey(
                                    '$round-${pos.idx}-${st.text}-p',
                                  ),
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        st.text,
                                        maxLines: 1,
                                        softWrap: false,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: AppColors.white,
                                          fontSize: cueSize,
                                          fontWeight: FontWeight.w800,
                                          height: 1.25,
                                          letterSpacing: 1.2,
                                        ),
                                      ),
                                    ),
                                    if (st.sub.isNotEmpty) ...[
                                      const SizedBox(height: 6),
                                      Text(
                                        st.sub,
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                          color: AppColors.gray,
                                          fontSize: 15,
                                          fontWeight: FontWeight.w500,
                                          height: 1.45,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(height: 12),
                              TweenAnimationBuilder<double>(
                                key: ValueKey(
                                  'panel-$round-${pos.idx}-${st.key}',
                                ),
                                tween: Tween(begin: 0.55, end: 1.0),
                                duration: const Duration(milliseconds: 160),
                                curve: Curves.easeOut,
                                builder: (_, opacity, child) => Opacity(
                                  opacity: opacity,
                                  child: Transform.translate(
                                    offset: Offset(0, 3 * (1 - opacity)),
                                    child: child,
                                  ),
                                ),
                                child: _buildActionPanel(st, g, r),
                              ),
                            ],
                          ),
                        )
                      : Align(
                          alignment: const Alignment(0, -0.06),
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 200),
                            switchInCurve: Curves.easeOut,
                            switchOutCurve: Curves.easeIn,
                            transitionBuilder: (child, anim) => FadeTransition(
                              opacity: anim,
                              child: SlideTransition(
                                position: Tween<Offset>(
                                  begin: const Offset(0, 0.04),
                                  end: Offset.zero,
                                ).animate(anim),
                                child: child,
                              ),
                            ),
                            child: Column(
                              key: ValueKey('$round-${pos.idx}-${st.text}'),
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    st.text,
                                    maxLines: 1,
                                    softWrap: false,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: AppColors.white,
                                      fontSize: cueSize,
                                      fontWeight: FontWeight.w800,
                                      height: 1.25,
                                      letterSpacing: 1.5,
                                    ),
                                  ),
                                ),
                                if (st.sub.isNotEmpty) ...[
                                  const SizedBox(height: 12),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                    ),
                                    child: Text(
                                      st.sub,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        color: AppColors.gray,
                                        fontSize: 18,
                                        fontWeight: FontWeight.w500,
                                        height: 1.4,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                ),
                Row(
                  children: [
                    if (canPrev) ...[
                      AppButton(
                        label: '上一步',
                        kind: AppButtonKind.ghost,
                        expanded: false,
                        height: 52,
                        fontSize: 14,
                        onTap: () => _goStep(-1),
                      ),
                      const SizedBox(width: 6),
                    ],
                    Expanded(
                      flex: 10,
                      child: AppButton(
                        label: _narrating ? '停止播报' : '播报',
                        kind: AppButtonKind.secondary,
                        height: 52,
                        fontSize: 15,
                        onTap: _narrateCurrent,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 14,
                      child: AppButton(
                        label: '下一步',
                        height: 52,
                        onTap: canNext ? () => _goStep(1) : null,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 40),
              ],
            ),
          ),
        ),
      ],
    );
  }

  bool _panelVisible(CueStep st) {
    if (st.phase == 'night' && st.key != 'night_close') return true;
    return st.key == 'day_break' ||
        st.key == 'dawn_report' ||
        st.action == 'knight';
  }

  Widget _panelShell(List<Widget> children) {
    return SizedBox(
      width: double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }

  /// 本夜记录：固定在行动面板上方，点前面已完成的动作可回去修正（未结算前）。
  Widget _nightSummary(GameState g, CueStep st, List<CueStep> steps, int idx) {
    if (st.phase != 'night' || st.key == 'night_close')
      return const SizedBox.shrink();
    final c = g.cur;
    final seen = <String>{};
    final chips = <Widget>[];
    for (var i = 0; i <= idx && i < steps.length; i++) {
      final s = steps[i];
      final action = s.action;
      if (s.phase != 'night' || action == null || !seen.add(action)) continue;
      var text = '';
      var pending = false;
      if (action == 'guard') {
        if (c.guardDone) {
          text = c.guardTarget != null ? '守 ${c.guardTarget} 号' : '空守';
        } else {
          text = '守卫 未记';
          pending = true;
        }
      } else if (action == 'wolf') {
        if (c.wolfDone) {
          text = c.wolfTarget != null ? '刀 ${c.wolfTarget} 号' : '空刀';
        } else {
          text = '狼队 未记';
          pending = true;
        }
      } else if (action == 'wolf_child') {
        if (g.wolfChildModel != null) {
          text = '榜样 ${g.wolfChildModel} 号';
        } else if (g.wolfChildDecidedRound > 0) {
          text = '未选榜样';
        } else {
          text = '狼孩子 未记';
          pending = true;
        }
      } else if (action == 'seer') {
        if (c.seerDone) {
          text = c.seerTarget != null
              ? '验 ${c.seerTarget} 号 ${c.seerResult == 'wolf' ? '狼' : '好'}'
              : '不验';
        } else {
          text = '预言家 未记';
          pending = true;
        }
      } else if (action == 'witch') {
        if (c.witchDone) {
          if (c.witchSave && c.wolfTarget != null) {
            text = '救 ${c.wolfTarget} 号';
          } else if (c.witchPoison != null) {
            text = '毒 ${c.witchPoison} 号';
          } else {
            text = '不用药';
          }
        } else {
          text = '女巫 未记';
          pending = true;
        }
      } else {
        continue;
      }
      final current = i == idx;
      final disabled = current || g.nightLocked;
      final fg = current
          ? AppBtn.textStrong
          : (pending ? AppBtn.textWeak : AppBtn.text);
      chips.add(
        Material(
          color: AppBtn.bg,
          shape: StadiumBorder(
            side: BorderSide(
              color: current ? AppBtn.borderStrong : AppBtn.borderWeak,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: disabled ? null : () => _jumpToNightStep(i),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              child: Text(
                text,
                style: TextStyle(
                  color: fg,
                  fontSize: 11,
                  fontWeight: current ? FontWeight.w800 : FontWeight.w500,
                  height: 1.2,
                ),
              ),
            ),
          ),
        ),
      );
    }
    if (chips.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Wrap(spacing: 6, runSpacing: 6, children: chips),
      ),
    );
  }

  Widget _miniButton(
    String label, {
    bool active = false,
    bool disabled = false,
    VoidCallback? onTap,
  }) {
    return Material(
      color: AppBtn.bg,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: disabled ? null : onTap,
        child: Container(
          height: 42,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: disabled
                  ? AppBtn.borderWeak
                  : (active ? AppBtn.borderStrong : AppBtn.border),
            ),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: disabled
                  ? AppBtn.textDim
                  : (active ? AppBtn.textStrong : AppBtn.text),
              fontSize: 13,
              fontWeight: active ? FontWeight.w800 : FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }

  Widget _seatPicker(
    List<PlayerRec> players, {
    int? selected,
    String Function(PlayerRec p)? disabledReason,
    void Function(PlayerRec p)? onTap,
  }) {
    if (players.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Text(
          '没有玩家',
          style: TextStyle(color: AppColors.muted, fontSize: 12),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 8.0;
        final cols = constraints.maxWidth < 300 ? 3 : 4;
        final width = (constraints.maxWidth - gap * (cols - 1)) / cols;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final p in players)
              Builder(
                builder: (context) {
                  final dead = !p.alive;
                  final reason = dead ? '' : (disabledReason?.call(p) ?? '');
                  final disabled = dead || reason.isNotEmpty;
                  final active = selected == p.seat;
                  final child = Material(
                    color: AppBtn.bg,
                    borderRadius: BorderRadius.circular(11),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: disabled ? null : () => onTap?.call(p),
                      child: Container(
                        height: 56,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(
                            color: disabled
                                ? AppBtn.borderWeak
                                : (active
                                      ? AppBtn.borderStrong
                                      : AppBtn.border),
                          ),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              '${p.seat} 号',
                              style: TextStyle(
                                color: disabled
                                    ? AppBtn.textDim
                                    : (active
                                          ? AppBtn.textStrong
                                          : AppBtn.text),
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              reason.isNotEmpty
                                  ? '${p.name} · $reason'
                                  : p.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: disabled
                                    ? AppBtn.textDim
                                    : (active
                                          ? AppBtn.textWeak
                                          : AppBtn.textWeak.withValues(
                                              alpha: 0.75,
                                            )),
                                fontSize: 10,
                                height: 1.15,
                              ),
                            ),
                            if (dead) ...[
                              const SizedBox(height: 1),
                              Text(
                                '已出局',
                                style: TextStyle(
                                  color: AppColors.dim.withValues(alpha: 0.85),
                                  fontSize: 9,
                                  height: 1.1,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  );
                  return SizedBox(
                    width: width,
                    child: dead ? Opacity(opacity: 0.55, child: child) : child,
                  );
                },
              ),
          ],
        );
      },
    );
  }

  Widget _buildActionPanel(CueStep st, GameState g, GodRoom r) {
    final c = g.cur;
    final locked = g.nightLocked;
    final isClose = st.key.startsWith('close:');
    final pos = _currentPos();
    final summary = _nightSummary(g, st, pos.steps, pos.idx);
    final players = _allPlayersSorted();

    Widget wide(Widget child) => SizedBox(width: double.infinity, child: child);

    if (st.phase == 'night' && st.key != 'night_close') {
      if (isClose) {
        return _panelShell([summary]);
      }
      if (st.action == 'guard') {
        final lastSeat = g.lastGuardRound == g.round - 1
            ? g.lastGuardSeat
            : null;
        return _panelShell([
          summary,
          _seatPicker(
            players,
            selected: c.guardTarget,
            disabledReason: (p) {
              if (locked) return '已结算';
              return lastSeat == p.seat ? '昨夜已守' : '';
            },
            onTap: (p) {
              _vibrate();
              if (c.guardDone && c.guardTarget == p.seat) {
                _commitFlow((g) {
                  g.cur.guardDone = false;
                  g.cur.guardTarget = null;
                  _poisonMode = false;
                });
                return;
              }
              _commitFlow((g) {
                g.cur.guardDone = true;
                g.cur.guardTarget = p.seat;
                _poisonMode = false;
              });
            },
          ),
          const SizedBox(height: 8),
          wide(
            _miniButton(
              '空过',
              active: c.guardDone && c.guardTarget == null,
              disabled: locked,
              onTap: () {
                _vibrate();
                _commitFlow((g) {
                  g.cur.guardDone = true;
                  g.cur.guardTarget = null;
                  _poisonMode = false;
                });
              },
            ),
          ),
        ]);
      }
      if (st.action == 'wolf') {
        return _panelShell([
          summary,
          _seatPicker(
            players,
            selected: c.wolfTarget,
            disabledReason: (p) => locked ? '已结算' : '',
            onTap: (p) {
              _vibrate();
              if (c.wolfDone && c.wolfTarget == p.seat) {
                _commitFlow((g) {
                  g.cur.wolfDone = false;
                  g.cur.wolfTarget = null;
                  _poisonMode = false;
                });
                return;
              }
              _commitFlow((g) {
                g.cur.wolfDone = true;
                g.cur.wolfTarget = p.seat;
                _poisonMode = false;
              });
            },
          ),
          const SizedBox(height: 8),
          wide(
            _miniButton(
              '空刀',
              active: c.wolfDone && c.wolfTarget == null,
              disabled: locked,
              onTap: () {
                _vibrate();
                _commitFlow((g) {
                  g.cur.wolfDone = true;
                  g.cur.wolfTarget = null;
                  _poisonMode = false;
                });
              },
            ),
          ),
        ]);
      }
      if (st.action == 'wolf_child') {
        if (g.wolfChildModel != null || g.wolfChildDecidedRound > 0) {
          return _panelShell([summary]);
        }
        return _panelShell([
          summary,
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text(
              '榜样出局后入狼队',
              style: TextStyle(color: AppColors.muted, fontSize: 12),
            ),
          ),
          _seatPicker(
            players,
            selected: null,
            disabledReason: (p) {
              if (locked) return '已结算';
              return p.role == 'wolf_child' ? '狼孩子' : '';
            },
            onTap: (p) {
              _vibrate();
              _commitFlow((g) {
                g.wolfChildModel = p.seat;
                g.wolfChildDecidedRound = g.round;
                g.cur.wolfChildDone = true;
                _poisonMode = false;
              });
            },
          ),
          const SizedBox(height: 8),
          wide(
            _miniButton(
              '不选榜样',
              disabled: locked,
              onTap: () {
                _vibrate();
                _commitFlow((g) {
                  g.wolfChildDecidedRound = g.round;
                  g.cur.wolfChildDone = true;
                  _poisonMode = false;
                });
              },
            ),
          ),
        ]);
      }
      if (st.action == 'seer') {
        final hasResult =
            c.seerDone && c.seerTarget != null && c.seerResult != null;
        return _panelShell([
          summary,
          if (hasResult) ...[
            const SizedBox(height: 2),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
              decoration: BoxDecoration(
                color: AppColors.surface2,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '查验 ${c.seerTarget} 号 → ',
                      style: const TextStyle(
                        color: AppColors.gray,
                        fontSize: 15,
                      ),
                    ),
                    TextSpan(
                      text: c.seerResult == 'wolf' ? '狼人' : '好人',
                      style: TextStyle(
                        color: AppColors.white,
                        fontSize: 17,
                        fontWeight: c.seerResult == 'wolf'
                            ? FontWeight.w800
                            : FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: 10),
          ],
          _seatPicker(
            players,
            selected: c.seerTarget,
            disabledReason: (p) => locked ? '已结算' : '',
            onTap: (p) {
              _vibrate();
              if (c.seerDone && c.seerTarget == p.seat) {
                _commitFlow((g) {
                  g.cur.seerDone = false;
                  g.cur.seerTarget = null;
                  g.cur.seerResult = null;
                  g.checks.removeWhere((x) => asInt(x['round']) == g.round);
                  _poisonMode = false;
                });
                return;
              }
              _commitFlow((g) {
                final res = seerResultFor(g, _flowPlayers(), p.seat);
                g.cur.seerDone = true;
                g.cur.seerTarget = p.seat;
                g.cur.seerResult = res;
                g.checks.removeWhere((x) => asInt(x['round']) == g.round);
                g.checks.add({'round': g.round, 'seat': p.seat, 'result': res});
                _poisonMode = false;
              });
            },
          ),
          const SizedBox(height: 8),
          wide(
            _miniButton(
              '本夜不验',
              active: c.seerDone && c.seerTarget == null,
              disabled: locked,
              onTap: () {
                _vibrate();
                _commitFlow((g) {
                  g.cur.seerDone = true;
                  g.cur.seerTarget = null;
                  g.cur.seerResult = null;
                  g.checks.removeWhere((x) => asInt(x['round']) == g.round);
                  _poisonMode = false;
                });
              },
            ),
          ),
        ]);
      }
      if (st.action == 'witch') {
        final wolfT = c.wolfTarget;
        var info = wolfT != null ? '狼人袭击 $wolfT 号' : '本夜空刀';
        if (wolfT != null && !g.rules.witchSelfSave && _witchSeat() == wolfT) {
          info += ' · 不可自救';
        }
        final canSave = _canWitchSave(g);
        final canPoison = g.poison;
        return _panelShell([
          summary,
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    info,
                    style: const TextStyle(
                      color: AppColors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  '解药${g.antidote ? '可用' : '已用'} · 毒药${g.poison ? '可用' : '已用'}',
                  style: const TextStyle(color: AppColors.muted, fontSize: 11),
                ),
              ],
            ),
          ),
          Row(
            children: [
              Expanded(
                child: _miniButton(
                  canSave ? (wolfT != null ? '解药救 $wolfT 号' : '使用解药') : '解药不可用',
                  active: c.witchDone && c.witchSave,
                  disabled: locked || !canSave,
                  onTap: () {
                    _vibrate();
                    _commitFlow((g) {
                      g.cur.witchDone = true;
                      g.cur.witchSave = true;
                      g.cur.witchPoison = null;
                      _poisonMode = false;
                    });
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _miniButton(
                  c.witchDone && !c.witchSave && c.witchPoison != null
                      ? '毒药：${c.witchPoison} 号'
                      : '使用毒药',
                  active: c.witchDone && !c.witchSave && c.witchPoison != null,
                  disabled: locked || !canPoison,
                  onTap: () {
                    _vibrate();
                    _setState(() => _poisonMode = !_poisonMode);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          wide(
            _miniButton(
              '不用药',
              active: c.witchDone && !c.witchSave && c.witchPoison == null,
              disabled: locked,
              onTap: () {
                _vibrate();
                _commitFlow((g) {
                  g.cur.witchDone = true;
                  g.cur.witchSave = false;
                  g.cur.witchPoison = null;
                  _poisonMode = false;
                });
              },
            ),
          ),
          if (_poisonMode && !locked && canPoison) ...[
            const SizedBox(height: 10),
            const Padding(
              padding: EdgeInsets.only(bottom: 6),
              child: Text(
                '选毒药目标',
                style: TextStyle(color: AppColors.muted, fontSize: 12),
              ),
            ),
            _seatPicker(
              players,
              selected: c.witchPoison,
              onTap: (p) {
                _vibrate();
                if (c.witchPoison == p.seat) {
                  // 再次点击已选毒药目标：取消选择并继续留在选毒模式
                  _commitFlow((g) {
                    g.cur.witchDone = false;
                    g.cur.witchSave = false;
                    g.cur.witchPoison = null;
                  });
                  return;
                }
                _commitFlow((g) {
                  g.cur.witchDone = true;
                  g.cur.witchSave = false;
                  g.cur.witchPoison = p.seat;
                  _poisonMode = false;
                });
              },
            ),
          ],
        ]);
      }
    }
    if (st.key == 'day_break' || st.key == 'dawn_report') {
      return _buildDawnPanel(g, st);
    }
    if (st.action == 'knight') {
      return _buildKnightPanel(g, r);
    }
    return const SizedBox.shrink();
  }

  Widget _buildDawnPanel(GameState g, CueStep st) {
    final d = g.dawn;
    if (!(d.resolved && d.round == g.round)) {
      return _panelShell([
        const Center(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text(
              '下一步自动结算本夜',
              style: TextStyle(color: AppColors.muted, fontSize: 13),
            ),
          ),
        ),
      ]);
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(
            d.text,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppColors.white,
              fontSize: 26,
              fontWeight: FontWeight.w800,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 12),
          if (d.notes.isEmpty)
            const Text(
              '本夜无额外事件',
              style: TextStyle(color: AppColors.muted, fontSize: 12),
            )
          else
            for (final n in d.notes)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  n,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: AppColors.white,
                    fontSize: 13,
                    height: 1.5,
                  ),
                ),
              ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.only(top: 10),
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: AppColors.line)),
            ),
            child: Text(
              '剩余药剂：解药 ${g.antidote ? '可用' : '已用'} · 毒药 ${g.poison ? '可用' : '已用'}',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.muted,
                fontSize: 11,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildKnightPanel(GameState g, GodRoom r) {
    if (g.day.round == g.round && g.day.knightDone) {
      final win = g.day.knightResult == 'win';
      return _panelShell([
        Center(
          child: Text(
            '决斗 ${g.day.knightTarget} 号 · ${win ? '对方出局' : '骑士出局'}',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppColors.white,
              fontSize: 20,
              fontWeight: FontWeight.w800,
              height: 1.4,
            ),
          ),
        ),
      ]);
    }
    final alive = _alivePlayersSorted();
    final hasKnight = alive.any((p) => p.role == 'knight');
    if (!hasKnight) return const SizedBox.shrink();
    return _panelShell([
      const Padding(
        padding: EdgeInsets.only(bottom: 8),
        child: Text(
          '选决斗对象 · 失败则骑士出局',
          style: TextStyle(color: AppColors.muted, fontSize: 12),
        ),
      ),
      _seatPicker(
        alive,
        disabledReason: (p) => p.role == 'knight' ? '骑士' : '',
        onTap: (p) {
          _vibrate();
          _doKnightDuel(p.seat);
        },
      ),
      const SizedBox(height: 8),
      SizedBox(
        width: double.infinity,
        child: _miniButton(
          '不发动',
          onTap: () {
            _vibrate();
            _commitFlow((g) {
              if (g.day.round != g.round) g.day = DayState(round: g.round);
              g.day.knightDone = true;
            });
          },
        ),
      ),
    ]);
  }

  Widget _buildMuteIconButton() {
    final muted = _audio.muted;
    return IconButton(
      onPressed: () => _onAmbientTap('mute'),
      tooltip: muted ? '取消静音' : '静音',
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 36, height: 36),
      visualDensity: VisualDensity.compact,
      icon: Icon(
        muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
        size: 22,
        color: muted ? AppColors.muted : AppColors.white,
      ),
    );
  }

  Widget _finishRoster(GodRoom r) {
    final players = List<PlayerRec>.from(r.players)
      ..sort((a, b) => a.seat.compareTo(b.seat));
    if (players.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 8.0;
        final width = (constraints.maxWidth - gap) / 2;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final p in players)
              Container(
                width: width,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.line),
                ),
                child: Opacity(
                  opacity: p.alive ? 1 : 0.45,
                  child: Row(
                    children: [
                      SizedBox(
                        width: 26,
                        child: Text(
                          '${p.seat}',
                          style: const TextStyle(
                            color: AppColors.muted,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          p.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AppColors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${kRoles[p.role]?.name ?? '未发牌'}${p.alive ? '' : ' · 已出局'}',
                        style: const TextStyle(
                          color: AppColors.gray,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildFinished(GodRoom r) {
    final wolf = r.winner == 'wolf';
    return Column(
      children: [
        TopBar(
          title: '房间 $_roomId',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              NetBadge(text: _netText),
              if (_netText.isNotEmpty) const SizedBox(width: 6),
              TextAction('更多', onTap: _openMore),
            ],
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 18, 22, 14),
            child: Column(
              children: [
                const Text(
                  '结 算',
                  style: TextStyle(
                    color: AppColors.muted,
                    fontSize: 13,
                    letterSpacing: 4,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  wolf ? '狼人胜利' : '好人胜利',
                  style: const TextStyle(
                    color: AppColors.white,
                    fontSize: 42,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 2,
                  ),
                ),
                const SizedBox(height: 24),
                _finishRoster(r),
              ],
            ),
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 14),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: AppButton(label: '再来一局', onTap: _doNextGame),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: AppButton(
                        label: '重开房间',
                        kind: AppButtonKind.secondary,
                        onTap: _doReopen,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: AppButton(
                        label: '播报结果',
                        kind: AppButtonKind.secondary,
                        onTap: _replayWin,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: AppButton(
                        label: '回到大厅',
                        kind: AppButtonKind.secondary,
                        onTap: _doReset,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _SheetMenuItem extends StatelessWidget {
  const _SheetMenuItem({
    required this.label,
    required this.onTap,
    this.muted = false,
  });
  final String label;
  final VoidCallback onTap;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 54,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22),
            child: Row(
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: muted ? AppColors.gray : AppColors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                Icon(
                  Icons.chevron_right_rounded,
                  color: AppColors.dim,
                  size: 22,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SegButton extends StatelessWidget {
  const _SegButton({
    required this.label,
    required this.active,
    required this.onTap,
  });
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Material(
        color: AppBtn.bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(
            color: active ? AppBtn.borderStrong : AppBtn.borderWeak,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: 42,
            child: Center(
              child: Text(
                label,
                style: TextStyle(
                  color: active ? AppBtn.textStrong : AppBtn.textWeak,
                  fontSize: 14,
                  fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ReopenRoomSheet extends StatefulWidget {
  const _ReopenRoomSheet({required this.currentRoomId});

  final String currentRoomId;

  @override
  State<_ReopenRoomSheet> createState() => _ReopenRoomSheetState();
}

class _ReopenRoomSheetState extends State<_ReopenRoomSheet> {
  final TextEditingController _code = TextEditingController();
  String _error = '';

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _submit() {
    final code = _code.text.trim();
    if (code.isNotEmpty && !RegExp(r'^[1-9][0-9]{3}$').hasMatch(code)) {
      setState(() => _error = '房间号需为 4 位数字（首位不能为 0）');
      return;
    }
    if (code.isNotEmpty && code == widget.currentRoomId) {
      setState(() => _error = '新房间号不能和当前房间号相同；想沿用房间号请用「回到大厅」');
      return;
    }
    Navigator.of(context).pop(code);
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 4, 22, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '新开房间',
                style: TextStyle(
                  color: AppColors.white,
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                '当前房间作废，将生成新的房间号与二维码；已在线的玩家端会自动跟随到新房间。',
                style: TextStyle(
                  color: AppColors.muted,
                  fontSize: 12,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 18),
              const Text(
                '新房间号（可选）',
                style: TextStyle(
                  color: AppColors.gray,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _code,
                maxLength: 4,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                textInputAction: TextInputAction.done,
                style: const TextStyle(color: AppColors.white, fontSize: 16),
                decoration: const InputDecoration(
                  hintText: '留空随机吉祥号',
                  counterText: '',
                ),
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 6),
              const Text(
                '4 位数字，留空随机使用 2026、2027、6666、8888 等吉祥号；想沿用当前房间号请用「回到大厅」。',
                style: TextStyle(
                  color: AppColors.muted,
                  fontSize: 11,
                  height: 1.5,
                ),
              ),
              if (_error.isNotEmpty) ...[
                const SizedBox(height: 10),
                ErrorBanner(_error),
              ],
              const SizedBox(height: 18),
              AppButton(label: '新开房间', onTap: _submit),
              const SizedBox(height: 8),
              AppButton(
                label: '取消',
                kind: AppButtonKind.ghost,
                height: 44,
                fontSize: 14,
                onTap: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SettingsSheet extends StatefulWidget {
  const _SettingsSheet({
    required this.room,
    required this.playerCount,
    required this.boardSummary,
    required this.initialStylized,
    required this.initialStyle,
    required this.onSave,
    required this.onBoard,
    required this.onReopen,
  });

  final GodRoom room;
  final int playerCount;
  final String boardSummary;
  final bool initialStylized;
  final String initialStyle;
  final Future<String?> Function(Map<String, dynamic> settings) onSave;
  final VoidCallback onBoard;
  final VoidCallback onReopen;

  @override
  State<_SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<_SettingsSheet> {
  late final TextEditingController _hostName;
  late int _maxPlayers;
  late bool _locked;
  late bool _minimal;
  late bool _stylized;
  late String _landingStyle;
  bool _saving = false;
  String _error = '';

  int get _n => widget.playerCount;

  @override
  void initState() {
    super.initState();
    final r = widget.room;
    _hostName = TextEditingController(
      text: r.hostName.isEmpty ? '上帝' : r.hostName,
    );
    _maxPlayers = r.maxPlayers.clamp(kMinPlayers, kMaxPlayers);
    _locked = r.locked;
    _minimal = r.settings.minimal ?? (widget.playerCount < kMinimalThreshold);
    _stylized = widget.initialStylized;
    _landingStyle = landingStyleById(widget.initialStyle).id;
  }

  @override
  void dispose() {
    _hostName.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final hostName = _hostName.text.trim().isEmpty
        ? '上帝'
        : _hostName.text.trim();
    if (_maxPlayers < kMinPlayers || _maxPlayers > kMaxPlayers) {
      setState(() => _error = '房间人数上限需在 $kMinPlayers–$kMaxPlayers 之间');
      return;
    }
    if (_maxPlayers < _n) {
      setState(() => _error = '人数上限不能小于已入座人数（$_n）');
      return;
    }

    final payload = <String, dynamic>{
      'minimal': _minimal,
      'hostName': hostName,
      'maxPlayers': _maxPlayers,
      'locked': _locked,
    };
    setState(() {
      _saving = true;
      _error = '';
    });
    final err = await widget.onSave(payload);
    if (!mounted) return;
    if (err != null) {
      setState(() {
        _saving = false;
        _error = err;
      });
      return;
    }
    await WwStorage.saveLandingAppearance(
      stylized: _stylized,
      style: _landingStyle,
    );
    if (!mounted) return;
    Navigator.of(context).pop('saved');
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final screenH = MediaQuery.of(context).size.height;
    final maxHeight = ((screenH - bottomInset) * 0.9)
        .clamp(280.0, screenH)
        .toDouble();

    Widget label(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 8, top: 18),
      child: Text(
        text,
        style: const TextStyle(
          color: AppColors.gray,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );

    Widget styleCard(LandingStyle style) {
      final selected = _landingStyle == style.id;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _landingStyle = style.id),
        child: Column(
          children: [
            SizedBox(
              height: 96,
              width: double.infinity,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: selected ? AppColors.white : const Color(0x33FFFFFF),
                    width: selected ? 2 : 1,
                  ),
                  boxShadow: selected
                      ? const [
                          BoxShadow(
                            color: Color(0x33FFFFFF),
                            blurRadius: 14,
                            spreadRadius: 1,
                          ),
                        ]
                      : null,
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Image.asset(
                      style.asset,
                      fit: BoxFit.cover,
                      alignment: Alignment.center,
                      cacheWidth: 260,
                      filterQuality: FilterQuality.medium,
                    ),
                    if (selected)
                      Positioned(
                        top: 5,
                        right: 5,
                        child: Container(
                          padding: const EdgeInsets.all(2),
                          decoration: const BoxDecoration(
                            color: AppColors.white,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.check_rounded,
                            size: 12,
                            color: AppColors.black,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              style.name,
              style: TextStyle(
                color: selected ? AppColors.white : AppColors.gray,
                fontSize: 11.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(22, 0, 22, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '房间设置',
                        style: TextStyle(
                          color: AppColors.white,
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
                        decoration: BoxDecoration(
                          color: AppColors.surface2,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    '本局板子',
                                    style: TextStyle(
                                      color: AppColors.white,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    widget.boardSummary,
                                    style: const TextStyle(
                                      color: AppColors.muted,
                                      fontSize: 12,
                                      height: 1.45,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Material(
                              color: AppBtn.bg,
                              shape: StadiumBorder(
                                side: BorderSide(color: AppBtn.border),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap: widget.onBoard,
                                child: const Padding(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 7,
                                  ),
                                  child: Text(
                                    '调整板子 ›',
                                    style: TextStyle(
                                      color: AppBtn.text,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      label('上帝称呼'),
                      TextField(
                        controller: _hostName,
                        maxLength: 16,
                        textInputAction: TextInputAction.done,
                        style: const TextStyle(
                          color: AppColors.white,
                          fontSize: 15,
                        ),
                        decoration: const InputDecoration(
                          counterText: '',
                          filled: true,
                          fillColor: AppColors.surface2,
                        ),
                      ),
                      const SizedBox(height: 4),
                      StepperRow(
                        label: '人数上限',
                        value: _maxPlayers,
                        min: kMinPlayers,
                        max: kMaxPlayers,
                        onMinus: () => setState(() => _maxPlayers--),
                        onPlus: () => setState(() => _maxPlayers++),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(
                          children: [
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '锁定房间',
                                    style: TextStyle(
                                      color: AppColors.white,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  SizedBox(height: 2),
                                  Text(
                                    '锁定后新玩家不能加入',
                                    style: TextStyle(
                                      color: AppColors.muted,
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Switch(
                              value: _locked,
                              onChanged: (v) => setState(() => _locked = v),
                            ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(
                          children: [
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '精简模式',
                                    style: TextStyle(
                                      color: AppColors.white,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  SizedBox(height: 2),
                                  Text(
                                    '上帝只发牌、夜晚提词和快速下一把，不记牌、不留历史；小于 8 人默认开启，8 人及以上自动关闭，也可手动切换',
                                    style: TextStyle(
                                      color: AppColors.muted,
                                      fontSize: 11,
                                      height: 1.4,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Switch(
                              value: _minimal,
                              onChanged: (v) => setState(() => _minimal = v),
                            ),
                          ],
                        ),
                      ),
                      label('主页外观'),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '风格化',
                                    style: TextStyle(
                                      color: AppColors.white,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  SizedBox(height: 2),
                                  Text(
                                    '开启后主页使用整屏沉浸风格；关闭恢复黑白简洁主页（仅本机生效）',
                                    style: TextStyle(
                                      color: AppColors.muted,
                                      fontSize: 11,
                                      height: 1.4,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Switch(
                              value: _stylized,
                              onChanged: (v) => setState(() => _stylized = v),
                            ),
                          ],
                        ),
                      ),
                      if (_stylized) ...[
                        const SizedBox(height: 4),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (var i = 0; i < kLandingStyles.length; i++) ...[
                              if (i > 0) const SizedBox(width: 10),
                              Expanded(child: styleCard(kLandingStyles[i])),
                            ],
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${landingStyleById(_landingStyle).name} · ${landingStyleById(_landingStyle).desc}',
                          style: const TextStyle(
                            color: AppColors.muted,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_error.isNotEmpty) ...[
                      ErrorBanner(_error),
                      const SizedBox(height: 10),
                    ],
                    AppButton(
                      label: '保存',
                      loading: _saving,
                      onTap: _saving ? null : _save,
                    ),
                    const SizedBox(height: 10),
                    AppButton(
                      label: '新开房间',
                      kind: AppButtonKind.secondary,
                      height: 44,
                      fontSize: 13,
                      onTap: _saving ? null : widget.onReopen,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BoardSheet extends StatefulWidget {
  const _BoardSheet({
    required this.room,
    required this.playerCount,
    required this.onSave,
  });

  final GodRoom room;
  final int playerCount;
  final Future<String?> Function(Map<String, dynamic> payload) onSave;

  @override
  State<_BoardSheet> createState() => _BoardSheetState();
}

class _BoardSheetState extends State<_BoardSheet> {
  late bool _manualMode;
  late Map<String, int> _manual;
  bool _showZero = false;
  final Set<String> _openInfo = <String>{};
  String _notice = '';
  bool _noticeBad = false;
  bool _saving = false;

  int get _n => widget.playerCount;
  int get _nn => _n < 2 ? 2 : _n;
  Widget _winRuleRow(String label, String rule) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 56,
          child: Text(
            label,
            style: const TextStyle(
              color: AppColors.white,
              fontSize: 12,
              fontWeight: FontWeight.w700,
              height: 1.45,
            ),
          ),
        ),
        Expanded(
          child: Text(
            rule,
            style: const TextStyle(
              color: AppColors.gray,
              fontSize: 12,
              height: 1.45,
            ),
          ),
        ),
      ],
    );
  }

  int get _total {
    var total = 0;
    for (final k in kRoleOrder) {
      total += _manual[k] ?? 0;
    }
    return total;
  }

  @override
  void initState() {
    super.initState();
    final saved = widget.room.settings.manual;
    _manualMode = saved != null;
    _manual = Map<String, int>.from(autoCounts(_nn));
    if (saved != null) {
      for (final k in kRoleOrder) {
        _manual[k] = (saved[k] ?? 0).clamp(0, kMaxPlayers);
      }
    }
  }

  String _campText(Map<String, int> m) {
    var wolf = 0, villager = 0, total = 0;
    for (final k in kRoleOrder) {
      final v = m[k] ?? 0;
      total += v;
      if (kRoles[k]?.team == 'wolf') wolf += v;
      if (k == 'villager') villager += v;
    }
    return '狼 $wolf · 神职/特殊 ${total - wolf - villager} · 民 $villager';
  }

  void _setNotice(String msg, {bool bad = false}) {
    if (!mounted) return;
    setState(() {
      _notice = msg;
      _noticeBad = bad;
    });
  }

  void _resetFromAuto() {
    setState(() {
      _manualMode = true;
      _manual = Map<String, int>.from(autoCounts(_nn));
      _showZero = false;
      _notice = '已按当前 $_nn 人自动板子填充，可直接微调';
      _noticeBad = false;
    });
  }

  void _step(String k, int delta) {
    final role = kRoles[k];
    if (role == null) return;
    if (delta > 0) {
      if ((_manual[k] ?? 0) >= kMaxPlayers) {
        _setNotice('单个角色最多 $kMaxPlayers 人', bad: true);
        return;
      }
      if (_n >= 2 && _total >= _n) {
        if (k != 'villager' && (_manual['villager'] ?? 0) > 0) {
          setState(() {
            _manual['villager'] = (_manual['villager'] ?? 0) - 1;
            _manual[k] = (_manual[k] ?? 0) + 1;
            _notice = '已用 1 名平民替换为「${role.name}」';
            _noticeBad = false;
          });
        } else {
          _setNotice('已配置满 $_n 人，请先减少其他角色', bad: true);
        }
        return;
      }
      setState(() {
        _manual[k] = (_manual[k] ?? 0) + 1;
        _notice = '';
      });
    } else {
      if ((_manual[k] ?? 0) <= 0) return;
      setState(() {
        _manual[k] = (_manual[k] ?? 0) - 1;
        _notice = '';
      });
    }
  }

  void _fillVillager() {
    if (_n < 2) return;
    final diff = _n - _total;
    if (diff <= 0) return;
    setState(() {
      _manual['villager'] = (_manual['villager'] ?? 0) + diff;
      _notice = '已用 $diff 名平民补齐';
      _noticeBad = false;
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_manualMode && _n >= 2) {
      final total = _total;
      if (total != _n) {
        _setNotice('手动板子的角色总数（$total）必须等于当前玩家数（$_n）', bad: true);
        return;
      }
      final roles = manualToRoles(_manual, _n);
      final chk = checkBoard(roles ?? const [], _n);
      if (!chk.ok) {
        _setNotice(chk.reason, bad: true);
        return;
      }
    }
    Map<String, dynamic> payload;
    if (_manualMode) {
      final m = <String, int>{};
      for (final k in kRoleOrder) {
        final v = _manual[k] ?? 0;
        if (v > 0) m[k] = v;
      }
      payload = {'auto': false, 'manual': m};
    } else {
      payload = {'auto': true, 'manual': null};
    }
    setState(() {
      _saving = true;
      _notice = '';
    });
    final err = await widget.onSave(payload);
    if (!mounted) return;
    if (err != null) {
      setState(() {
        _saving = false;
        _notice = err;
        _noticeBad = true;
      });
      return;
    }
    Navigator.of(context).pop('saved');
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final screenH = MediaQuery.of(context).size.height;
    final maxHeight = (screenH * 0.9).clamp(300.0, screenH).toDouble();
    final autoMap = autoCounts(_nn);
    final isManual = _manualMode;
    final total = isManual ? _total : _nn;

    final String quota;
    final String sub;
    if (!isManual) {
      quota = _n < 2 ? '自动板子' : '$_nn / $_nn 人';
      sub = _n < 2 ? '至少 2 人入座' : '自动板子 · 已配齐';
    } else if (_n < 2) {
      quota = '共 $total 张';
      sub = '至少 2 人入座后才能开局（当前 $_n 人）';
    } else {
      quota = '$total / $_n 人';
      sub = total < _n
          ? '还差 ${_n - total} 张'
          : (total > _n ? '多出 ${total - _n} 张' : '已配齐');
    }
    final progress = (!isManual && _n >= 2)
        ? 1.0
        : (isManual && _n >= 2 ? (total / _n).clamp(0.0, 1.0).toDouble() : 0.0);

    String summary;
    Color summaryColor = AppColors.muted;
    if (!isManual) {
      if (_n < 2) {
        summary = '至少 2 人入座后按人数自动匹配板子（当前预览 2 人：${boardText(autoMap)}）';
      } else {
        summary = '${_campText(autoMap)} · 共 $_nn 张';
      }
    } else if (_n < 2) {
      summary = '至少 2 人入座后才能开局（当前 $_n 人）。当前配置：${boardText(_manual)}';
    } else if (total != _n) {
      summary = '角色总数 $total ≠ 玩家数 $_n';
      summaryColor = AppColors.white;
    } else {
      final roles = manualToRoles(_manual, _n);
      final chk = checkBoard(roles ?? const [], _n);
      if (!chk.ok) {
        summary = chk.reason;
        summaryColor = AppColors.white;
      } else {
        summary = '${_campText(_manual)} · 共 $total 张';
      }
    }

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 2, 12, 4),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        '板子配置',
                        style: TextStyle(
                          color: AppColors.white,
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: _saving
                          ? null
                          : () => Navigator.of(context).pop(),
                      icon: const Icon(
                        Icons.close_rounded,
                        color: AppColors.gray,
                        size: 22,
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 4, 22, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Wrap(
                            crossAxisAlignment: WrapCrossAlignment.end,
                            spacing: 6,
                            runSpacing: 2,
                            children: [
                              Text(
                                quota,
                                style: const TextStyle(
                                  color: AppColors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                              Text(
                                sub,
                                style: const TextStyle(
                                  color: AppColors.muted,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (isManual && _n >= 2 && total < _n)
                          _BoardPillButton(
                            label: '用平民补齐（+${_n - total}）',
                            onTap: _saving ? null : _fillVillager,
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: SizedBox(
                        height: 5,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Container(color: AppColors.surface2),
                            FractionallySizedBox(
                              widthFactor: progress,
                              alignment: Alignment.centerLeft,
                              child: Container(color: AppColors.white),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      summary,
                      style: TextStyle(
                        color: summaryColor,
                        fontSize: 12,
                        height: 1.45,
                        fontWeight: summaryColor == AppColors.white
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.only(top: 10),
                      decoration: const BoxDecoration(
                        border: Border(top: BorderSide(color: AppColors.line)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _winRuleRow(
                            '好人获胜',
                            goodWinRule(isManual ? _manual : autoMap),
                          ),
                          const SizedBox(height: 4),
                          _winRuleRow(
                            '狼人获胜',
                            wolfWinRule(isManual ? _manual : autoMap),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: AppColors.line),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(22, 12, 22, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: AppColors.surface2,
                          borderRadius: BorderRadius.circular(15),
                        ),
                        child: Row(
                          children: [
                            _SegButton(
                              label: '自动板子',
                              active: !_manualMode,
                              onTap: () => setState(() {
                                _manualMode = false;
                                _notice = '';
                              }),
                            ),
                            _SegButton(
                              label: '手动板子',
                              active: _manualMode,
                              onTap: () => setState(() {
                                if (!_manualMode && _total == 0) {
                                  _manual = Map<String, int>.from(
                                    autoCounts(_nn),
                                  );
                                }
                                _manualMode = true;
                                _notice = '';
                              }),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (!_manualMode)
                        ..._buildAuto(autoMap)
                      else
                        ..._buildManual(),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_notice.isNotEmpty) ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.surface2,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppColors.line),
                        ),
                        child: Text(
                          _notice,
                          style: TextStyle(
                            color: _noticeBad
                                ? AppColors.white
                                : AppColors.gray,
                            fontSize: 12,
                            height: 1.4,
                            fontWeight: _noticeBad
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    AppButton(
                      label: '保存板子',
                      loading: _saving,
                      onTap: _saving ? null : _save,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildAuto(Map<String, int> autoMap) {
    return [
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final k in kRoleOrder)
            if ((autoMap[k] ?? 0) > 0)
              _BoardChip(label: kRoles[k]!.name, count: autoMap[k]!),
        ],
      ),
      const SizedBox(height: 12),
      Center(
        child: _BoardLinkButton(
          label: '转为手动微调',
          onTap: _saving ? null : _resetFromAuto,
        ),
      ),
    ];
  }

  List<Widget> _buildManual() {
    final positive = kRoleOrder.where((k) => (_manual[k] ?? 0) > 0).toList();
    final zero = kRoleOrder.where((k) => (_manual[k] ?? 0) <= 0).toList();
    final visible = _showZero ? kRoleOrder : positive;
    final children = <Widget>[];

    if (visible.isEmpty) {
      children.add(
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 14),
          child: Center(
            child: Text(
              '还没有选择角色，点击下方「添加其他角色」开始配置。',
              style: TextStyle(
                color: AppColors.muted,
                fontSize: 12,
                height: 1.5,
              ),
            ),
          ),
        ),
      );
    } else {
      var firstGroup = true;
      for (final g in _kBoardGroups) {
        final roles = g.roles.where(visible.contains).toList();
        if (roles.isEmpty) continue;
        children.add(
          Padding(
            padding: EdgeInsets.only(top: firstGroup ? 0 : 14, bottom: 6),
            child: Row(
              children: [
                Text(
                  g.label,
                  style: const TextStyle(
                    color: AppColors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                Text(
                  '${roles.length} 个角色',
                  style: const TextStyle(color: AppColors.muted, fontSize: 11),
                ),
              ],
            ),
          ),
        );
        firstGroup = false;
        children.add(
          LayoutBuilder(
            builder: (context, constraints) {
              final w = (constraints.maxWidth - 10) / 2;
              return Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  for (final k in roles)
                    SizedBox(width: w, child: _buildRoleCard(k)),
                ],
              );
            },
          ),
        );
      }
    }

    children.add(const SizedBox(height: 12));
    children.add(
      Center(
        child: Wrap(
          spacing: 8,
          runSpacing: 4,
          alignment: WrapAlignment.center,
          children: [
            _BoardLinkButton(
              label: '恢复默认板子',
              onTap: _saving ? null : _resetFromAuto,
            ),
            if (zero.isNotEmpty)
              _BoardLinkButton(
                label: _showZero ? '收起未选角色' : '添加其他角色（${zero.length}）',
                onTap: _saving
                    ? null
                    : () => setState(() {
                        _showZero = !_showZero;
                        _notice = '';
                      }),
              ),
          ],
        ),
      ),
    );
    return children;
  }

  Widget _buildRoleCard(String k) {
    final role = kRoles[k]!;
    final v = _manual[k] ?? 0;
    final open = _openInfo.contains(k);
    return Opacity(
      opacity: v <= 0 ? 0.62 : 1,
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
        decoration: BoxDecoration(
          color: AppColors.surface2,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: v > 0 ? AppColors.dim : AppColors.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    role.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppColors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      height: 1.2,
                    ),
                  ),
                ),
                Semantics(
                  button: true,
                  label: '查看${role.name}说明',
                  child: Material(
                    color: AppBtn.bg,
                    shape: CircleBorder(
                      side: BorderSide(
                        color: open ? AppBtn.borderStrong : AppBtn.borderWeak,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => setState(() {
                        if (open) {
                          _openInfo.remove(k);
                        } else {
                          _openInfo.add(k);
                        }
                      }),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Icon(
                          open ? Icons.info : Icons.info_outline_rounded,
                          color: open ? AppBtn.text : AppBtn.textWeak,
                          size: 14,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _MiniStepButton(
                  icon: Icons.remove_rounded,
                  onTap: (v > 0 && !_saving) ? () => _step(k, -1) : null,
                ),
                Text(
                  '$v',
                  style: const TextStyle(
                    color: AppColors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                _MiniStepButton(
                  icon: Icons.add_rounded,
                  onTap: _saving ? null : () => _step(k, 1),
                ),
              ],
            ),
            if (open) ...[
              const SizedBox(height: 6),
              Text(
                role.brief,
                style: const TextStyle(
                  color: AppColors.muted,
                  fontSize: 10.5,
                  height: 1.45,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MiniStepButton extends StatelessWidget {
  const _MiniStepButton({required this.icon, this.onTap});
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppBtn.bg,
      shape: CircleBorder(
        side: BorderSide(
          color: onTap == null ? AppBtn.borderWeak : AppBtn.border,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          width: 26,
          height: 26,
          child: Icon(
            icon,
            size: 15,
            color: onTap == null ? AppBtn.textDim : AppBtn.text,
          ),
        ),
      ),
    );
  }
}

class _LobbyStartButton extends StatelessWidget {
  const _LobbyStartButton({required this.label, this.onTap});
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        boxShadow: enabled
            ? const [
                BoxShadow(
                  color: Color(0x26FFFFFF),
                  blurRadius: 26,
                  offset: Offset(0, 8),
                ),
              ]
            : const [],
      ),
      child: Material(
        color: enabled ? AppColors.black : AppColors.surface2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
            color: enabled ? const Color(0x80FFFFFF) : AppBtn.borderWeak,
            width: 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: 56,
            child: Center(
              child: Text(
                label,
                style: TextStyle(
                  color: enabled ? AppColors.white : AppColors.muted,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.5,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LobbyMiniButton extends StatelessWidget {
  const _LobbyMiniButton({required this.label, this.onTap});
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppBtn.bg,
      shape: StadiumBorder(
        side: BorderSide(
          color: onTap == null ? AppBtn.borderWeak : AppBtn.border,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
          child: Text(
            label,
            style: TextStyle(
              color: onTap == null ? AppBtn.textDim : AppBtn.text,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

class _BoardPillButton extends StatelessWidget {
  const _BoardPillButton({required this.label, this.onTap});
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppBtn.bg,
      shape: StadiumBorder(
        side: BorderSide(
          color: onTap == null ? AppBtn.borderWeak : AppBtn.borderStrong,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Text(
            label,
            style: TextStyle(
              color: onTap == null ? AppBtn.textDim : AppBtn.textStrong,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}

class _BoardLinkButton extends StatelessWidget {
  const _BoardLinkButton({required this.label, this.onTap});
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppBtn.bg,
      shape: StadiumBorder(
        side: BorderSide(
          color: onTap == null ? AppBtn.borderWeak : AppBtn.borderWeak,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Text(
            label,
            style: TextStyle(
              color: onTap == null ? AppBtn.textDim : AppBtn.textWeak,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

class _FlowSettingsSheet extends StatefulWidget {
  const _FlowSettingsSheet({
    required this.template,
    required this.counts,
    required this.initial,
    required this.onChanged,
  });

  final String template;
  final Map<String, int> counts;
  final GameRules initial;
  final ValueChanged<GameRules> onChanged;

  @override
  State<_FlowSettingsSheet> createState() => _FlowSettingsSheetState();
}

class _FlowSettingsSheetState extends State<_FlowSettingsSheet> {
  late String _order;
  late bool _selfSave;
  late bool _sameDies;

  @override
  void initState() {
    super.initState();
    _order = widget.initial.order;
    _selfSave = widget.initial.witchSelfSave;
    _sameDies = widget.initial.sameGuardSaveDies;
  }

  void _emit() {
    widget.onChanged(
      GameRules(
        order: _order,
        witchSelfSave: _selfSave,
        sameGuardSaveDies: _sameDies,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasGuard = (widget.counts['guard'] ?? 0) > 0;
    final rules = GameRules(
      order: _order,
      witchSelfSave: _selfSave,
      sameGuardSaveDies: _sameDies,
    );
    final orderText = flowOrderText(widget.counts, rules);
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.78,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '流程设置',
                style: TextStyle(
                  color: AppColors.white,
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                '板型：${widget.template} · 夜晚顺序：$orderText',
                style: const TextStyle(
                  color: AppColors.white,
                  fontSize: 14,
                  height: 1.5,
                ),
              ),
              if (hasGuard) ...[
                const SizedBox(height: 18),
                const Text(
                  '夜晚顺序',
                  style: TextStyle(
                    color: AppColors.gray,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: AppColors.surface2,
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: Row(
                    children: [
                      _SegButton(
                        label: '守卫先',
                        active: _order == 'guard_first',
                        onTap: () {
                          if (_order == 'guard_first') return;
                          setState(() => _order = 'guard_first');
                          _emit();
                        },
                      ),
                      _SegButton(
                        label: '狼人先',
                        active: _order == 'wolf_first',
                        onTap: () {
                          if (_order == 'wolf_first') return;
                          setState(() => _order = 'wolf_first');
                          _emit();
                        },
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              _FlowSwitchRow(
                label: '女巫可自救',
                sublabel: '关闭后，女巫被狼人袭击的当夜不能使用解药救自己',
                value: _selfSave,
                onChanged: (v) {
                  setState(() => _selfSave = v);
                  _emit();
                },
              ),
              _FlowSwitchRow(
                label: '同守同救死亡',
                sublabel: '守卫与女巫解药同时作用于狼队刀口时，默认存活；打开后按死亡结算',
                value: _sameDies,
                onChanged: (v) {
                  setState(() => _sameDies = v);
                  _emit();
                },
              ),
              const SizedBox(height: 10),
              Text(
                '女巫${_selfSave ? '可自救' : '不可自救'} · 同守同救${_sameDies ? '死亡' : '存活'} · 修改即时生效',
                style: const TextStyle(
                  color: AppColors.muted,
                  fontSize: 12,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 18),
              AppButton(label: '完成', onTap: () => Navigator.of(context).pop()),
            ],
          ),
        ),
      ),
    );
  }
}

class _FlowSwitchRow extends StatelessWidget {
  const _FlowSwitchRow({
    required this.label,
    required this.sublabel,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final String sublabel;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    color: AppColors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  sublabel,
                  style: const TextStyle(
                    color: AppColors.muted,
                    fontSize: 11,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _BoardChip extends StatelessWidget {
  const _BoardChip({required this.label, required this.count});
  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: AppColors.surface2,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: label,
              style: const TextStyle(color: AppColors.gray, fontSize: 13),
            ),
            TextSpan(
              text: ' ×$count',
              style: const TextStyle(
                color: AppColors.white,
                fontSize: 13,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
