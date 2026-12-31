import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../config.dart';
import '../data/nicknames.dart';
import '../models/role.dart';
import '../models/room.dart';
import '../services/api.dart';
import '../services/audio_service.dart';
import '../services/storage.dart';
import '../theme.dart';
import 'host_page.dart';
import 'shuffle_deck.dart';
import 'widgets.dart';

const ColorFilter _kGrayscale = ColorFilter.matrix(<double>[
  0.2126, 0.7152, 0.0722, 0, 0,
  0.2126, 0.7152, 0.0722, 0, 0,
  0.2126, 0.7152, 0.0722, 0, 0,
  0, 0, 0, 1, 0,
]);

const Map<String, String> _joinErrors = {
  'name_required': '请先填一个昵称',
  'bad_room': '房间号是 4 位数字',
  'room_not_found': '房间不存在，检查一下房间号',
  'room_expired': '房间不存在或已过期',
  'room_locked': '房间已锁定，暂时不能加入了',
  'room_started': '游戏已经开始了，无法中途加入',
  'room_full': '房间已满员',
  'name_taken': '昵称已被占用，换一个吧',
  'room_moved': '房间已更换，正在进入新房间…',
  'network': '网络不通，请检查网络后重试',
  'timeout': '请求超时，请再点一次',
};

class PlayerPage extends StatefulWidget {
  const PlayerPage({super.key, this.initialRoom});

  final String? initialRoom;

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> with TickerProviderStateMixin, WidgetsBindingObserver {
  final WwApi _api = const WwApi();
  final AudioService _audio = AudioService();
  final TextEditingController _roomController = TextEditingController();
  final TextEditingController _nameController = TextEditingController();
  final FocusNode _roomFocus = FocusNode();
  final FocusNode _nameFocus = FocusNode();
  final math.Random _random = math.Random.secure();
  final ValueNotifier<_WaitRosterData> _rosterNotifier = ValueNotifier(const _WaitRosterData(players: [], seat: 0, count: 0, maxPlayers: 20));

  late final AnimationController _flipController;
  late final AnimationController _shuffleController;
  bool _helpShuffleBusy = false;
  int _shuffleVariant = 0;

  String _roomId = '';
  String _token = '';
  String _name = '';
  int _seat = 0;
  PlayerRoom? _state;
  int? _version;

  Timer? _pollTimer;
  bool _polling = false;
  int _failCount = 0;
  String _netText = '';

  bool _restoring = false;
  bool _entered = false;
  bool _roomLocked = false;
  bool _joining = false;
  bool _roomSwitching = false;
  int _roomEpoch = 0;
  String _joinError = '';
  bool _autoNick = true;
  int _joinTries = 0;
  int _movedJoinTries = 0;
  bool _followingMove = false;

  String _lastRoleKey = '';
  String _lastStatus = '';
  int _lastRound = 0;
  int? _lastPlayedAt;
  bool _lastDead = false;

  bool _flipped = false;
  Timer? _autoTimer;

  bool _wakeOn = false;
  bool _wakeBroken = false;
  bool _disposed = false;
  bool _becomingGod = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _flipController = AnimationController(vsync: this, duration: const Duration(milliseconds: 260));
    _shuffleController = AnimationController(vsync: this, duration: const Duration(milliseconds: 2800));
    unawaited(_init());
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    _autoTimer?.cancel();
    _flipController.dispose();
    _shuffleController.dispose();
    _roomController.dispose();
    _nameController.dispose();
    _roomFocus.dispose();
    _nameFocus.dispose();
    _rosterNotifier.dispose();
    unawaited(_audio.dispose());
    unawaited(_updateWake(false));
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _roomId.isNotEmpty && _token.isNotEmpty) {
      _pollOnce();
    }
  }

  void _setState(VoidCallback fn) {
    if (!mounted || _disposed) return;
    setState(fn);
    _rosterNotifier.value = _rosterSnapshot();
  }

  _WaitRosterData _rosterSnapshot() {
    final st = _state;
    final players = List<PublicPlayer>.from(st?.players ?? const <PublicPlayer>[])
      ..sort((a, b) => a.seat.compareTo(b.seat));
    return _WaitRosterData(
      players: players,
      seat: st?.seat ?? _seat,
      count: st?.playerCount ?? players.length,
      maxPlayers: st?.maxPlayers ?? 20,
    );
  }

  Future<void> _init() async {
    var room = normRoom(widget.initialRoom ?? '');
    if (room.isEmpty) room = normRoom(await WwStorage.loadLastPlayerRoom() ?? '');
    if (!mounted) return;
    if (room.isNotEmpty) {
      _roomId = room;
      _roomController.text = room;
      _roomLocked = true;
      final saved = await WwStorage.loadPlayer(room);
      if (!mounted) return;
      if (saved != null && saved.token.isNotEmpty) {
        _token = saved.token;
        _name = saved.name;
        _seat = saved.seat;
        _nameController.text = saved.name;
        _setState(() => _restoring = true);
        await _tryRejoin();
        return;
      }
    }
    _fillRandomNick();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _disposed) return;
      if (_roomLocked) {
        _nameFocus.requestFocus();
      } else {
        _roomFocus.requestFocus();
      }
    });
  }

  Future<void> _tryRejoin() async {
    final j = await _api.join(_roomId, _name, token: _token);
    if (!mounted || _disposed) return;
    // 上帝重开房间后旧房间返回 room_moved：冷启动重连也要自动跟到最新房间
    if (j['error'] == 'room_moved' && j['roomId'] != null) {
      final moved = normRoom(asStr(j['roomId']));
      if (moved.length == 4 && moved != _roomId) {
        await _followMovedRoom(moved);
        return;
      }
    }
    if (j['ok'] == true && (j['you'] == 'god' || j['god'] == true)) {
      if (j['playerToken'] != null) _token = asStr(j['playerToken']);
      _restoring = false;
      _entered = true;
      await _becomeGod();
      return;
    }
    if (j['ok'] == true && j['playerToken'] != null) {
      _token = asStr(j['playerToken']);
      _seat = asInt(j['seat'], _seat);
      _setState(() {
        _restoring = false;
        _entered = true;
      });
      await WwStorage.savePlayer(_roomId, PlayerSession(token: _token, name: _name, seat: _seat));
      _enterRoom();
    } else if (isTransientError(j)) {
      _setState(() {
        _restoring = false;
        _entered = true;
      });
      _enterRoom();
    } else {
      await WwStorage.clearPlayer(_roomId);
      _setState(() {
        _restoring = false;
        _entered = false;
        _token = '';
        _seat = 0;
        _state = null;
        _joinError = j['error'] == 'room_not_found' || j['error'] == 'room_expired'
            ? '房间不存在或已过期'
            : _joinErr(j);
      });
      _fillRandomNick();
    }
  }

  String _joinErr(Map<String, dynamic> j) {
    final code = '${j['error'] ?? ''}';
    return _joinErrors[code] ?? '加入失败：${code.isEmpty ? '未知错误' : code}';
  }

  void _fillRandomNick({String? exclude, bool keepAuto = false}) {
    if (!keepAuto) _autoNick = true;
    final cur = exclude ?? _nameController.text.trim();
    final taken = <String>{};
    final st = _state;
    if (st != null) taken.addAll(st.players.map((p) => p.name));
    String pick = '';
    for (var i = 0; i < 8; i++) {
      pick = kNicknames[_random.nextInt(kNicknames.length)];
      if (pick != cur && !taken.contains(pick)) break;
    }
    if (pick.isEmpty || pick == cur) {
      pick = kNicknames[_random.nextInt(kNicknames.length)];
    }
    _nameController.text = pick;
    if (mounted) setState(() {});
  }

  Future<void> _doJoin() async {
    final room = normRoom(_roomController.text);
    final name = _nameController.text.trim();
    if (room.length != 4) {
      _setState(() => _joinError = '房间号是 4 位数字');
      return;
    }
    if (name.isEmpty) {
      _setState(() => _joinError = '请先填昵称');
      return;
    }
    if (_joining) return;
    _setState(() {
      _joining = true;
      _joinError = '';
      _roomId = room;
    });
    final j = await _api.join(room, name);
    if (!mounted || _disposed) return;
    if (j['ok'] == true && j['playerToken'] != null) {
      _token = asStr(j['playerToken']);
      _seat = asInt(j['seat']);
      _name = name;
      _joinTries = 0;
      _movedJoinTries = 0;
      _lastRoleKey = '';
      _lastStatus = '';
      _lastRound = 0;
      _lastPlayedAt = null;
      _lastDead = false;
      _flipped = false;
      _flipController.value = 0;
      _shuffleController.stop();
      _shuffleController.value = 0;
      _setState(() {
        _joining = false;
        _entered = true;
        _restoring = false;
      });
      await WwStorage.savePlayer(room, PlayerSession(token: _token, name: name, seat: _seat));
      _enterRoom();
      return;
    }
    if (j['error'] == 'room_moved' && j['roomId'] != null && _movedJoinTries < 3) {
      final moved = normRoom(asStr(j['roomId']));
      if (moved.length == 4 && moved != room) {
        _movedJoinTries++;
        _setState(() {
          _joining = false;
          _roomController.text = moved;
          _roomId = moved;
          _joinError = '';
        });
        await _doJoin();
        return;
      }
    }
    if (j['error'] == 'name_taken' && _autoNick && _joinTries < 5) {
      _joinTries++;
      _fillRandomNick(exclude: name, keepAuto: true);
      _setState(() => _joining = false);
      return _doJoin();
    }
    _setState(() {
      _joining = false;
      _joinTries = 0;
      _joinError = _joinErr(j);
    });
  }

  void _enterRoom() {
    _setState(() {
      _netText = '';
      _failCount = 0;
    });
    _startPolling();
  }

  /// 上帝把身份转让给当前玩家：原 playerToken 已升级为 godToken，存好上帝凭证并切到上帝端。
  Future<void> _becomeGod() async {
    if (_becomingGod || _roomId.isEmpty || _token.isEmpty) return;
    _becomingGod = true;
    _pollTimer?.cancel();
    _pollTimer = null;
    _autoTimer?.cancel();
    _autoTimer = null;
    _roomEpoch++;
    await WwStorage.saveHost(HostSession(roomId: _roomId, godToken: _token));
    await WwStorage.clearPlayer(_roomId);
    if (!mounted || _disposed) return;
    showAppToast(context, '上帝已转让给你，正在进入上帝端', ms: 2600);
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(builder: (_) => const HostPage()),
    );
  }

  /// 上帝重开房间后，旧房间会返回 room_moved；用原昵称自动入座新房间并继续轮询。
  Future<void> _followMovedRoom(String newRoom) async {
    if (newRoom.length != 4 || _followingMove || newRoom == _roomId) return;
    _followingMove = true;
    _roomEpoch++;
    final oldRoom = _roomId;
    var effectiveName = _name.isNotEmpty ? _name : _nameController.text.trim();
    await WwStorage.clearPlayer(oldRoom);
    if (!mounted || _disposed) {
      _followingMove = false;
      return;
    }
    _pollTimer?.cancel();
    _pollTimer = null;
    _autoTimer?.cancel();
    _autoTimer = null;
    _flipController.value = 0;
    _shuffleController.stop();
    _shuffleController.value = 0;
    _setState(() {
      _roomId = newRoom;
      _roomController.text = newRoom;
      _nameController.text = effectiveName;
      _token = '';
      _seat = 0;
      _version = null;
      _state = null;
      _entered = true;
      _restoring = false;
      _netText = '';
      _failCount = 0;
      _lastRoleKey = '';
      _lastStatus = '';
      _lastRound = 0;
      _lastPlayedAt = null;
      _lastDead = false;
      _flipped = false;
      _joinError = '';
    });
    var j = await _api.join(newRoom, effectiveName);
    if (!mounted || _disposed) {
      _followingMove = false;
      return;
    }
    if (j['error'] == 'name_taken') {
      _fillRandomNick(exclude: effectiveName, keepAuto: true);
      effectiveName = _nameController.text.trim();
      j = await _api.join(newRoom, effectiveName);
      if (!mounted || _disposed) {
        _followingMove = false;
        return;
      }
    }
    if (j['ok'] == true && j['playerToken'] != null) {
      _token = asStr(j['playerToken']);
      _seat = asInt(j['seat']);
      _name = effectiveName;
      _joinTries = 0;
      _movedJoinTries = 0;
      _followingMove = false;
      await WwStorage.savePlayer(newRoom, PlayerSession(token: _token, name: _name, seat: _seat));
      if (!mounted || _disposed) return;
      _setState(() {
        _entered = true;
        _joinError = '';
        _restoring = false;
      });
      showAppToast(context, '房间已更换，已自动进入 $newRoom 房间', ms: 3200);
      _enterRoom();
      return;
    }
    if (j['error'] == 'room_moved' && j['roomId'] != null) {
      final next = normRoom(asStr(j['roomId']));
      _followingMove = false;
      if (next.length == 4 && next != newRoom) {
        await _followMovedRoom(next);
        return;
      }
    }
    _followingMove = false;
    await WwStorage.clearPlayer(newRoom);
    if (!mounted || _disposed) return;
    _setState(() {
      _token = '';
      _seat = 0;
      _state = null;
      _version = null;
      _entered = false;
      _restoring = false;
      _roomController.text = newRoom;
      _roomId = newRoom;
      _nameController.text = effectiveName;
      _joinError = j['error'] == 'name_taken' ? '新房间昵称冲突，请确认昵称后重新入座' : _joinErr(j);
    });
    _updateWake(false);
  }

  /// 在等待页直接修改房间号：输入 4 位新房间号，保留昵称并自动入座。
  Future<void> _editRoom() async {
    if (_roomSwitching) return;
    final ctrl = TextEditingController(text: _roomId);
    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final kb = MediaQuery.of(ctx).viewInsets.bottom;
            final room = normRoom(ctrl.text);
            final valid = room.length == 4 && room != _roomId;
            void submit() {
              if (!valid) return;
              Navigator.of(ctx).pop(room);
            }
            return Container(
              padding: EdgeInsets.fromLTRB(20, 10, 20, 16 + kb),
              decoration: const BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
                border: Border.fromBorderSide(BorderSide(color: AppColors.line)),
              ),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(color: AppColors.line, borderRadius: BorderRadius.circular(999)),
                      ),
                    ),
                    const SizedBox(height: 14),
                    const Text('修改房间号', style: TextStyle(color: AppColors.white, fontSize: 19, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    const Text('输入上帝屏幕上的 4 位房间号，当前昵称会保留', style: TextStyle(color: AppColors.muted, fontSize: 12, height: 1.5)),
                    const SizedBox(height: 14),
                    TextField(
                      controller: ctrl,
                      autofocus: true,
                      textAlign: TextAlign.center,
                      keyboardType: TextInputType.number,
                      textInputAction: TextInputAction.done,
                      maxLength: 4,
                      autocorrect: false,
                      enableSuggestions: false,
                      inputFormatters: [
                        TextInputFormatter.withFunction((oldValue, newValue) {
                          final raw = newValue.text.replaceAll(RegExp(r'[^0-9]'), '');
                          final norm = raw.length > 4 ? raw.substring(0, 4) : raw;
                          return newValue.copyWith(text: norm, selection: TextSelection.collapsed(offset: norm.length));
                        }),
                      ],
                      style: const TextStyle(
                        color: AppColors.white,
                        fontSize: 30,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 8,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                      decoration: const InputDecoration(hintText: '4 位房间号', counterText: ''),
                      onChanged: (_) => setSheetState(() {}),
                      onSubmitted: (_) => submit(),
                    ),
                    const SizedBox(height: 12),
                    AppButton(
                      label: room == _roomId && room.length == 4 ? '已是当前房间' : '进入房间',
                      onTap: valid ? submit : null,
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
    Future<void>.delayed(const Duration(milliseconds: 400), ctrl.dispose);
    if (result != null && mounted && !_disposed) await _switchRoom(result);
  }

  Future<void> _switchRoom(String newRoom) async {
    if (newRoom.length != 4 || newRoom == _roomId || _roomSwitching) return;
    final oldRoom = _roomId;
    HapticFeedback.selectionClick();
    var name = _name.isNotEmpty ? _name : _nameController.text.trim();
    if (name.isEmpty) {
      _fillRandomNick();
      name = _nameController.text.trim();
    }
    _setState(() => _roomSwitching = true);
    var j = await _api.join(newRoom, name);
    var tries = 0;
    while (j['error'] == 'name_taken' && tries < 3) {
      tries++;
      final alt = kNicknames[_random.nextInt(kNicknames.length)];
      j = await _api.join(newRoom, alt);
      if (j['ok'] == true) name = alt;
    }
    if (!mounted || _disposed) return;
    if (j['ok'] != true || j['playerToken'] == null) {
      final moved = j['error'] == 'room_moved' && j['roomId'] != null ? normRoom(asStr(j['roomId'])) : '';
      _setState(() => _roomSwitching = false);
      showAppToast(
        context,
        moved.length == 4 ? '房间已更换为 $moved，请重新输入' : _joinErr(j),
        ms: 2800,
      );
      return;
    }
    _roomEpoch++;
    _pollTimer?.cancel();
    _pollTimer = null;
    _autoTimer?.cancel();
    _autoTimer = null;
    await WwStorage.clearPlayer(oldRoom);
    if (!mounted || _disposed) return;
    _token = asStr(j['playerToken']);
    _seat = asInt(j['seat']);
    _name = name;
    _joinTries = 0;
    _movedJoinTries = 0;
    _lastRoleKey = '';
    _lastStatus = '';
    _lastRound = 0;
    _lastPlayedAt = null;
    _lastDead = false;
    _flipped = false;
    _flipController.value = 0;
    _shuffleController.stop();
    _shuffleController.value = 0;
    _setState(() {
      _roomSwitching = false;
      _roomId = newRoom;
      _roomController.text = newRoom;
      _nameController.text = name;
      _roomLocked = true;
      _version = null;
      _state = null;
      _entered = true;
      _restoring = false;
      _netText = '';
      _failCount = 0;
      _joinError = '';
    });
    await WwStorage.savePlayer(newRoom, PlayerSession(token: _token, name: name, seat: _seat));
    if (!mounted || _disposed) return;
    showAppToast(context, '已进入房间 $newRoom', ms: 2200);
    _enterRoom();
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
    if (_polling || _roomId.isEmpty || _token.isEmpty || _disposed) return;
    _polling = true;
    final epoch = _roomEpoch;
    final useVersion = _failCount > 0 ? null : _version;
    final j = await _api.state(_roomId, _token, v: useVersion);
    _polling = false;
    if (epoch != _roomEpoch) return;
    if (!mounted || _disposed) return;

    if (j['ok'] == true) {
      if (j['you'] == 'god') {
        await _becomeGod();
        return;
      }
      _failCount = 0;
      _setState(() => _netText = '');
      if (j['version'] is num) _version = asInt(j['version']);
      if (j['room'] is Map) {
        final s = PlayerRoom.fromJson(Map<String, dynamic>.from(j['room']));
        _applyPlayerState(s);
      }
      _schedulePoll(_pollDelayFor(0));
    } else if (j['error'] == 'invalid_token') {
      _pollTimer?.cancel();
      await WwStorage.clearPlayer(_roomId);
      _setState(() {
        _token = '';
        _state = null;
        _version = null;
        _entered = false;
        _restoring = false;
        _lastRoleKey = '';
          _netText = '';
        _joinError = '座位已失效，请重新入座';
      });
      _updateWake(false);
    } else if (j['error'] == 'room_moved' && j['roomId'] != null) {
      _pollTimer?.cancel();
      await _followMovedRoom(normRoom(asStr(j['roomId'])));
    } else if (j['error'] == 'room_not_found' || j['error'] == 'room_expired') {
      _pollTimer?.cancel();
      _setState(() {
        _entered = false;
        _state = null;
        _netText = '';
        _joinError = '房间不存在或已过期';
      });
      _updateWake(false);
    } else {
      _failCount++;
      _setState(() => _netText = j['error'] == 'timeout' ? '网络较慢…' : '连接中断 · 重试中');
      _schedulePoll(_pollDelayFor(_failCount));
    }
  }

  void _applyPlayerState(PlayerRoom s) {
    var flash = false;
    var deadVibrate = false;

    if (s.status == 'lobby') {
      _lastRoleKey = '';
      _lastStatus = 'lobby';
      _lastRound = 0;
      _lastPlayedAt = null;
      _autoTimer?.cancel();
      _autoTimer = null;
      _flipped = false;
      _lastDead = false;
      _flipController.value = 0;
    } else {
      if (s.status == 'playing') {
        final roundNow = s.round < 1 ? 1 : s.round;
        final playedAt = s.playedAt;
        final newDeal = _lastStatus == 'finished' ||
            (_lastPlayedAt != null && playedAt != null && playedAt != _lastPlayedAt) ||
            (_lastRound > 1 && roundNow == 1);
        if (newDeal) {
          _lastRoleKey = '';
              _autoTimer?.cancel();
          _autoTimer = null;
          _flipped = false;
          _flipController.value = 0;
        }
        _lastRound = roundNow;
        if (playedAt != null) _lastPlayedAt = playedAt;
      }
      _lastStatus = s.status;
      final roleKey = s.myRole;
      if (s.status == 'playing' && roleKey != null && roleKey != _lastRoleKey) {
        _lastRoleKey = roleKey;
          flash = true;
      }
      final dead = s.alive == false;
      if (dead != _lastDead) {
        _lastDead = dead;
        if (dead) deadVibrate = true;
      }
    }

    _setState(() {
      _state = s;
      if (s.seat > 0) _seat = s.seat;
      if (s.name.isNotEmpty) _name = s.name;
    });

    if (flash) {
      _flashFront();
    } else if (deadVibrate) {
      HapticFeedback.heavyImpact();
    }
    final wantWake = s.status == 'lobby' || s.myRole != null;
    unawaited(_updateWake(wantWake));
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

  // ---------------- 翻牌 ----------------

  void _setFlipped(bool front, {bool withSound = false}) {
    _flipped = front;
    _setState(() {});
    _flipController.animateTo(front ? 1 : 0, duration: const Duration(milliseconds: 260), curve: Curves.easeInOutCubic);
    if (withSound) _audio.oneShot('flip', 0.45);
  }

  void _flashFront() {
    HapticFeedback.mediumImpact();
    _setFlipped(true);
    _autoTimer?.cancel();
    _autoTimer = Timer(const Duration(milliseconds: kCardFrontMs), () {
      _autoTimer = null;
      if (mounted && !_disposed) _setFlipped(false);
    });
  }

  void _tapCard() {
    final st = _state;
    if (st == null || st.myRole == null) return;
    _audio.unlock();
    if (_flipped && _autoTimer != null) {
      // 自动亮牌期间第一次点击 = 多看一会儿：取消倒计时并保持翻开，再点一次才盖回。
      _autoTimer?.cancel();
      _autoTimer = null;
      HapticFeedback.selectionClick();
      return;
    }
    _autoTimer?.cancel();
    _autoTimer = null;
    HapticFeedback.selectionClick();
    _setFlipped(!_flipped, withSound: true);
  }

  // ---------------- 构建 ----------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.black,
      body: SafeArea(
        bottom: false,
        child: _buildBody(),
      ),
    );
  }

  Widget _buildBody() {
    if (_restoring) {
      return const Center(child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.gray)));
    }
    final st = _state;
    if (st == null) {
      if (_entered) return _buildWait(null);
      return _buildJoin();
    }
    if (st.status == 'lobby') return _buildWait(st);
    if (st.myRole == null || kRoles[st.myRole] == null) return _buildWait(st);
    return _buildCard(st);
  }

  Widget _buildJoin() {
    final kbOpen = MediaQuery.of(context).viewInsets.bottom > 0;

    final form = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!kbOpen) ...[
          Center(
            child: Image.asset('assets/branding/logo_mark.png', width: 78, height: 78, filterQuality: FilterQuality.high),
          ),
          const SizedBox(height: 20),
        ],
        Center(
          child: Text(
            '加入房间',
            style: TextStyle(color: AppColors.white, fontSize: kbOpen ? 22 : 28, fontWeight: FontWeight.w800, letterSpacing: 1),
          ),
        ),
        if (!kbOpen) ...[
          const SizedBox(height: 8),
          Center(
            child: Text(
              _roomLocked ? '房间号已带入，确认昵称即可' : '输入上帝屏幕上的 4 位数字房间号',
              style: const TextStyle(color: AppColors.muted, fontSize: 13),
            ),
          ),
        ],
        SizedBox(height: kbOpen ? 18 : 32),
        if (_roomLocked)
          Container(
            height: 58,
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppColors.line),
            ),
            child: Row(
              children: [
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    normRoom(_roomController.text),
                    style: const TextStyle(
                      color: AppColors.white,
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 6,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                TextAction('更换', onTap: () {
                  setState(() => _roomLocked = false);
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!mounted || _disposed) return;
                    _roomFocus.requestFocus();
                    _roomController.selection = TextSelection(
                      baseOffset: 0,
                      extentOffset: _roomController.text.length,
                    );
                  });
                }),
                const SizedBox(width: 10),
              ],
            ),
          )
        else
          TextField(
            controller: _roomController,
            focusNode: _roomFocus,
            textAlign: TextAlign.center,
            keyboardType: TextInputType.number,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.next,
            maxLength: 4,
            inputFormatters: [
              TextInputFormatter.withFunction((oldValue, newValue) {
                final raw = newValue.text.replaceAll(RegExp(r'[^0-9]'), '');
                final norm = raw.length > 4 ? raw.substring(0, 4) : raw;
                return newValue.copyWith(text: norm, selection: TextSelection.collapsed(offset: norm.length));
              }),
            ],
            style: const TextStyle(
              color: AppColors.white,
              fontSize: 30,
              fontWeight: FontWeight.w800,
              letterSpacing: 10,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
            decoration: const InputDecoration(hintText: '房间号', counterText: ''),
            onChanged: (_) {
              _joinTries = 0;
              if (_joinError.isNotEmpty) _setState(() => _joinError = '');
            },
            onSubmitted: (_) => FocusScope.of(context).nextFocus(),
          ),
        const SizedBox(height: 18),
        const Text('昵称', style: TextStyle(color: AppColors.gray, fontSize: 12, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _nameController,
                focusNode: _nameFocus,
                maxLength: 18,
                textInputAction: TextInputAction.go,
                style: const TextStyle(color: AppColors.white, fontSize: 16, fontWeight: FontWeight.w600),
                decoration: const InputDecoration(hintText: '你的昵称', counterText: ''),
                onChanged: (_) {
                  _autoNick = false;
                  _joinTries = 0;
                  if (_joinError.isNotEmpty) _setState(() => _joinError = '');
                },
                onSubmitted: (_) => _doJoin(),
              ),
            ),
            const SizedBox(width: 10),
            AppButton(
              label: '换一个',
              kind: AppButtonKind.secondary,
              expanded: false,
              height: 54,
              fontSize: 14,
              onTap: () {
                _joinTries = 0;
                _fillRandomNick(exclude: _nameController.text.trim());
                HapticFeedback.selectionClick();
              },
            ),
          ],
        ),
      ],
    );

    return Column(
      children: [
        const TopBar(title: '玩家入座'),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              return SingleChildScrollView(
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.fromLTRB(28, kbOpen ? 8 : 20, 28, 12),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: (constraints.maxHeight - (kbOpen ? 20 : 32)).clamp(0.0, double.infinity),
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 360),
                      child: form,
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
                    if (_joinError.isNotEmpty) ...[
                      ErrorBanner(_joinError),
                      const SizedBox(height: 12),
                    ],
                    AppButton(label: '入座', loading: _joining, onTap: _joining ? null : _doJoin),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _waitCardBack({double opacity = 1, double width = 54, double height = 81}) {
    final radius = math.max(8.0, width * 0.09);
    return Opacity(
      opacity: opacity,
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: AppColors.line),
          boxShadow: [BoxShadow(color: const Color(0x99000000), blurRadius: width * 0.26, offset: Offset(0, width * 0.09))],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius - 1),
          child: Image.asset('assets/cards/back.webp', fit: BoxFit.cover),
        ),
      ),
    );
  }

  Widget _waitRoomHeader() {
    return SizedBox(
      height: 56,
      child: Row(
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: IconButton(
              onPressed: () => Navigator.of(context).maybePop(),
              icon: const Icon(Icons.arrow_back_rounded, color: AppColors.white, size: 24),
              tooltip: '返回',
            ),
          ),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _editRoom,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('房间', style: TextStyle(color: AppColors.muted, fontSize: 13, fontWeight: FontWeight.w600)),
                  const SizedBox(width: 6),
                  Text(
                    _roomId.isEmpty ? '----' : _roomId,
                    style: const TextStyle(
                      color: AppColors.white,
                      fontSize: 25,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 2,
                      height: 1.1,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.edit_rounded, size: 11, color: AppBtn.textWeak),
                        SizedBox(width: 3),
                        Text('换房', style: TextStyle(color: AppBtn.textWeak, fontSize: 11, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_netText.isNotEmpty) ...[
            NetBadge(text: _netText),
            const SizedBox(width: 8),
          ],
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: Semantics(
              button: true,
              label: '查看入座名单',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _openRoster,
                child: SizedBox(
                  height: 36,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.people_alt_outlined, size: 16, color: AppBtn.text),
                        SizedBox(width: 5),
                        Text('名单', style: TextStyle(color: AppBtn.text, fontSize: 13, fontWeight: FontWeight.w700)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _openRoster() {
    _rosterNotifier.value = _rosterSnapshot();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _WaitRosterPage(notifier: _rosterNotifier, roomId: _roomId),
      ),
    );
  }

  Future<void> _helpShuffle() async {
    if (_helpShuffleBusy || _roomId.isEmpty || _token.isEmpty) return;
    final st = _state;
    if (st != null && st.status != 'lobby') return;
    _setState(() => _helpShuffleBusy = true);
    HapticFeedback.mediumImpact();
    final epoch = _roomEpoch;
    final roomId = _roomId;
    final token = _token;
    final j = await _api.action(roomId, token, 'cheerShuffle');
    if (!mounted || _disposed) return;
    if (epoch != _roomEpoch) {
      _setState(() => _helpShuffleBusy = false);
      return;
    }
    if (j['ok'] != true) {
      _setState(() => _helpShuffleBusy = false);
      if (j['error'] == 'not_lobby') {
        showAppToast(context, '上帝已经发牌啦', ms: 1800);
      }
      return;
    }
    final cheerRaw = j['shuffleCheer'];
    final cheerId = cheerRaw is Map ? asInt(cheerRaw['id']) : 0;
    final variant = cheerId > 0 ? shuffleVariantForId(cheerId) : randomShuffleVariant(_random);
    showAppToast(
      context,
      j['throttled'] == true ? '洗得飞快！上帝正在手忙脚乱' : '帮上帝洗了一把牌，手气 +1',
      ms: 2400,
    );
    _shuffleController.stop();
    _shuffleController.value = 0;
    _setState(() => _shuffleVariant = variant % kShuffleVariantCount);
    try {
      await _shuffleController.forward(from: 0).orCancel;
    } catch (_) {
      if (mounted && !_disposed) _setState(() => _helpShuffleBusy = false);
      return;
    }
    if (!mounted || _disposed) return;
    _setState(() => _helpShuffleBusy = false);
  }

  Widget _waitDeck(double cardW, int count) {
    final n = count < 1 ? 1 : count;
    final cardH = cardW * 1.5;
    final spread = n <= 1 ? 0.0 : math.min(0.34, 0.05 + 0.026 * (n - 1));
    return AnimatedBuilder(
      animation: _shuffleController,
      builder: (context, _) {
        final p = _shuffleController.value;
        final active = p > 0 && p < 1;
        final arc = active ? math.sin(p * math.pi) : 0.0;
        final cards = <MapEntry<double, Widget>>[];
        for (var i = 0; i < n; i++) {
          final t = n == 1 ? 0.0 : (i / (n - 1)) * 2 - 1;
          final wave = math.sin(p * math.pi * 4 + i * 0.85);
          final swing = math.sin(p * math.pi * 2 + i * 0.55);
          final angle = t * spread + (active ? wave * arc * 0.26 : 0);
          final dx = t * cardW * 0.10 + (active ? swing * arc * cardW * 0.075 : 0);
          final dy = t * t * cardH * 0.05 - (active ? arc * cardH * (0.03 + 0.055 * ((i % 3) / 2)) : 0);
          final scale = active ? 1 + 0.05 * wave * arc : 1.0;
          final opacity = 0.78 + 0.22 * (1 - t.abs());
          final card = Transform.translate(
            offset: Offset(dx, dy),
            child: Transform.scale(
              scale: scale,
              child: Transform.rotate(
                angle: angle,
                child: _waitCardBack(opacity: opacity, width: cardW, height: cardH),
              ),
            ),
          );
          cards.add(MapEntry(t.abs(), card));
        }
        cards.sort((a, b) => b.key.compareTo(a.key));
        return SizedBox(
          width: cardW,
          height: cardH,
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [for (final card in cards) card.value],
          ),
        );
      },
    );
  }

  Widget _buildWait(PlayerRoom? st) {
    final seat = st?.seat ?? _seat;
    final name = (st?.name ?? _name).isEmpty ? _nameController.text.trim() : (st?.name ?? _name);
    final count = st?.playerCount ?? 0;
    final maxPlayers = st?.maxPlayers ?? 20;
    final syncing = st != null && st.status != 'lobby';
    final progress = maxPlayers > 0 ? (count / maxPlayers).clamp(0.0, 1.0).toDouble() : 0.0;

    final page = Column(
      children: [
        _waitRoomHeader(),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: LayoutBuilder(
              builder: (context, box) {
                final cardW = math.min(box.maxWidth * 0.86, box.maxHeight * 0.88 / 1.5);
                return Center(child: _waitDeck(math.max(150.0, cardW), count));
              },
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (st == null || st.status == 'lobby') ...[
                Center(
                  child: Semantics(
                    button: true,
                    label: '帮上帝洗牌',
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _helpShuffleBusy ? null : _helpShuffle,
                      child: AnimatedOpacity(
                        duration: const Duration(milliseconds: 180),
                        opacity: _helpShuffleBusy ? 0.55 : 1,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          decoration: BoxDecoration(
                            color: AppColors.surface2,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: AppColors.line),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.shuffle_rounded, size: 15, color: AppColors.white),
                              SizedBox(width: 6),
                              Text(
                                '帮上帝洗牌',
                                style: TextStyle(
                                  color: AppColors.white,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.3,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                    decoration: BoxDecoration(
                      color: AppBtn.bg,
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: AppBtn.borderStrong),
                    ),
                    child: Text(
                      seat > 0 ? '$seat 号' : '— 号',
                      style: const TextStyle(
                        color: AppBtn.textStrong,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      name.isEmpty ? '玩家' : name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppBtn.textStrong,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    syncing ? '同步身份牌…' : '已入座',
                    style: const TextStyle(color: AppColors.muted, fontSize: 11, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    '$count',
                    style: const TextStyle(
                      color: AppColors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                  Text(
                    ' / $maxPlayers',
                    style: const TextStyle(
                      color: AppColors.muted,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: SizedBox(
                  height: 3,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Container(color: AppColors.surface3),
                      FractionallySizedBox(
                        widthFactor: progress,
                        alignment: Alignment.centerLeft,
                        child: Container(color: AppColors.white),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );

    // 帮上帝洗牌时整屏切换为与上帝端相同的 10 张牌洗牌舞台。
    final content = AnimatedBuilder(
      animation: _shuffleController,
      child: page,
      builder: (context, child) {
        final p = _shuffleController.value;
        final active = _helpShuffleBusy && p > 0 && p < 1;
        if (!active) return child!;
        return Stack(
          fit: StackFit.expand,
          children: [
            child!,
            ColoredBox(
              color: AppColors.black,
              child: SafeArea(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Center(
                        child: ShuffleDeck(animation: _shuffleController, variant: _shuffleVariant),
                      ),
                    ),
                    Positioned(
                      top: 10,
                      left: 0,
                      right: 0,
                      child: IgnorePointer(
                        child: Center(
                          child: Text(
                            '正在帮上帝洗牌',
                            style: TextStyle(color: AppColors.dim, fontSize: 10, letterSpacing: 3),
                          ),
                        ),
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

    if (!_roomSwitching) return content;
    return Stack(
      fit: StackFit.expand,
      children: [
        content,
        ColoredBox(
          color: const Color(0xB3000000),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: const [
                SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.white)),
                SizedBox(height: 12),
                Text('正在进入新房间…', style: TextStyle(color: AppColors.white, fontSize: 13, fontWeight: FontWeight.w600)),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCard(PlayerRoom s) {
    final role = kRoles[s.myRole]!;
    final dead = !s.alive;
    final winner = s.status == 'finished' ? (s.winner == 'wolf' ? '狼人胜利' : '好人胜利') : null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth * 0.9;
        final maxH = math.max(120.0, constraints.maxHeight - 60);
        final boxAspect = role.cardAspect;
        var cardH = maxH;
        var cardW = cardH * boxAspect;
        if (cardW > maxW) {
          cardW = maxW;
          cardH = cardW / boxAspect;
        }

        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
              child: Row(
                children: [
                  Text('房间 ${s.roomId}', style: const TextStyle(color: AppColors.muted, fontSize: 13, fontWeight: FontWeight.w600, letterSpacing: 1)),
                  const Spacer(),
                  NetBadge(text: _netText),
                  if (_netText.isNotEmpty) const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                    decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(999)),
                    child: Text('${s.seat} 号', style: const TextStyle(color: AppColors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: Center(
                child: GestureDetector(
                  onTap: _tapCard,
                  behavior: HitTestBehavior.opaque,
                  child: _buildFlipCard(role, cardW, cardH, dead, winner),
                ),
              ),
            ),
            const SizedBox(height: 14),
          ],
        );
      },
    );
  }

  Widget _buildFlipCard(Role role, double w, double h, bool dead, String? winner) {
    return AnimatedBuilder(
      animation: _flipController,
      builder: (context, _) {
        final t = _flipController.value;
        final angle = t * math.pi;
        final showFront = t > 0.5;
        Widget face = Image.asset(
          showFront ? role.card : 'assets/cards/back.webp',
          width: w,
          height: h,
          fit: showFront ? BoxFit.contain : BoxFit.cover,
          filterQuality: FilterQuality.medium,
        );
        if (dead) face = ColorFiltered(colorFilter: _kGrayscale, child: face);
        Widget content = face;
        if (showFront) {
          content = Transform(
            alignment: Alignment.center,
            transform: Matrix4.identity()..rotateY(math.pi),
            child: face,
          );
        }
        return Transform(
          alignment: Alignment.center,
          transform: Matrix4.identity()
            ..setEntry(3, 2, 0.0012)
            ..rotateY(angle),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: SizedBox(
              width: w,
              height: h,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  content,
                  if (dead)
                    Center(
                      child: Transform.rotate(
                        angle: -0.18,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
                          decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(10)),
                          child: const Text(
                            '已出局',
                            style: TextStyle(color: AppColors.black, fontSize: 24, fontWeight: FontWeight.w900, letterSpacing: 4),
                          ),
                        ),
                      ),
                    ),
                  if (winner != null)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 16,
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
                          decoration: BoxDecoration(
                            color: const Color(0xCC000000),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            winner,
                            style: const TextStyle(color: AppColors.white, fontSize: 14, fontWeight: FontWeight.w700, letterSpacing: 2),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _WaitRosterData {
  const _WaitRosterData({
    required this.players,
    required this.seat,
    required this.count,
    required this.maxPlayers,
  });

  final List<PublicPlayer> players;
  final int seat;
  final int count;
  final int maxPlayers;
}

class _WaitRosterPage extends StatelessWidget {
  const _WaitRosterPage({required this.notifier, required this.roomId});

  final ValueNotifier<_WaitRosterData> notifier;
  final String roomId;

  Widget _tile(PublicPlayer p, int seat) {
    final me = p.seat == seat;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppBtn.bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: me ? AppBtn.borderStrong : AppBtn.borderWeak, width: me ? 1.3 : 1),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppBtn.bg,
              borderRadius: BorderRadius.circular(11),
              border: Border.all(color: me ? AppBtn.borderStrong : AppBtn.borderWeak),
            ),
            child: Text(
              '${p.seat}',
              style: TextStyle(
                color: me ? AppBtn.textStrong : AppBtn.textWeak,
                fontSize: 16,
                fontWeight: FontWeight.w800,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              p.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: me ? AppBtn.textStrong : AppBtn.text,
                fontSize: 17,
                fontWeight: me ? FontWeight.w800 : FontWeight.w600,
              ),
            ),
          ),
          if (me || p.isBot)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: AppBtn.bg,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: me ? AppBtn.borderStrong : AppBtn.border),
              ),
              child: Text(
                me ? '你' : '人机',
                style: TextStyle(
                  color: me ? AppBtn.textStrong : AppBtn.textWeak,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.black,
      body: SafeArea(
        child: ValueListenableBuilder<_WaitRosterData>(
          valueListenable: notifier,
          builder: (context, data, _) {
            final players = data.players;
            return Column(
              children: [
                SizedBox(
                  height: 56,
                  child: Row(
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: IconButton(
                          onPressed: () => Navigator.of(context).maybePop(),
                          icon: const Icon(Icons.arrow_back_rounded, color: AppColors.white, size: 24),
                          tooltip: '返回',
                        ),
                      ),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '入座名单',
                              style: TextStyle(color: AppColors.white, fontSize: 18, fontWeight: FontWeight.w800, letterSpacing: 1),
                            ),
                            Text(
                              '房间 ${roomId.isEmpty ? '----' : roomId}',
                              style: const TextStyle(color: AppColors.muted, fontSize: 11, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        margin: const EdgeInsets.only(right: 16),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                        decoration: BoxDecoration(
                          color: AppBtn.bg,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: AppBtn.border),
                        ),
                        child: Text(
                          '${data.count} / ${data.maxPlayers} 人',
                          style: const TextStyle(
                            color: AppBtn.text,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Container(height: 1, color: AppColors.line),
                Expanded(
                  child: players.isEmpty
                      ? const Center(
                          child: Text('等待其他玩家入座…', style: TextStyle(color: AppColors.dim, fontSize: 13)),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                          itemCount: players.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (context, i) => _tile(players[i], data.seat),
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
