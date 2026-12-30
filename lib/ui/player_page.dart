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

class _PlayerPageState extends State<PlayerPage> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final WwApi _api = const WwApi();
  final AudioService _audio = AudioService();
  final TextEditingController _roomController = TextEditingController();
  final TextEditingController _nameController = TextEditingController();
  final FocusNode _roomFocus = FocusNode();
  final FocusNode _nameFocus = FocusNode();
  final math.Random _random = math.Random.secure();

  late final AnimationController _flipController;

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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _flipController = AnimationController(vsync: this, duration: const Duration(milliseconds: 260));
    unawaited(_init());
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    _autoTimer?.cancel();
    _flipController.dispose();
    _roomController.dispose();
    _nameController.dispose();
    _roomFocus.dispose();
    _nameFocus.dispose();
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

  /// 上帝重开房间后，旧房间会返回 room_moved；用原昵称自动入座新房间并继续轮询。
  Future<void> _followMovedRoom(String newRoom) async {
    if (newRoom.length != 4 || _followingMove || newRoom == _roomId) return;
    _followingMove = true;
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
    final useVersion = _failCount > 0 ? null : _version;
    final j = await _api.state(_roomId, _token, v: useVersion);
    _polling = false;
    if (!mounted || _disposed) return;

    if (j['ok'] == true) {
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

  Widget _waitCardBack({double opacity = 1}) {
    return Opacity(
      opacity: opacity,
      child: Container(
        width: 54,
        height: 81,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: AppColors.line),
          boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 10, offset: Offset(0, 4))],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: Image.asset('assets/cards/back.webp', fit: BoxFit.cover),
        ),
      ),
    );
  }

  Widget _waitPlayerChip(PublicPlayer p, int seat) {
    final me = p.seat == seat;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: me ? AppColors.white : AppColors.black,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: me ? AppColors.white : (p.isBot ? AppColors.line : AppColors.surface3)),
      ),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '${p.seat} ',
              style: TextStyle(
                color: me ? AppColors.black : AppColors.dim,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            TextSpan(
              text: p.name,
              style: TextStyle(
                color: me ? AppColors.black : (p.isBot ? AppColors.muted : AppColors.gray),
                fontSize: 12,
                fontWeight: me ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
            if (me)
              const TextSpan(
                text: '  你',
                style: TextStyle(color: AppColors.black, fontSize: 10, fontWeight: FontWeight.w700),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildWait(PlayerRoom? st) {
    final seat = st?.seat ?? _seat;
    final name = (st?.name ?? _name).isEmpty ? _nameController.text.trim() : (st?.name ?? _name);
    final count = st?.playerCount ?? 0;
    final maxPlayers = st?.maxPlayers ?? 20;
    final syncing = st != null && st.status != 'lobby';
    final players = List<PublicPlayer>.from(st?.players ?? const <PublicPlayer>[])
      ..sort((a, b) => a.seat.compareTo(b.seat));
    final progress = maxPlayers > 0 ? (count / maxPlayers).clamp(0.0, 1.0).toDouble() : 0.0;
    return Column(
      children: [
        TopBar(
          title: '房间 $_roomId',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              NetBadge(text: _netText),
              if (_netText.isNotEmpty) const SizedBox(width: 12),
            ],
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              return SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: math.max(0, constraints.maxHeight - 32)),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 400),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: AppColors.line),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 120,
                              height: 86,
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  Transform.translate(
                                    offset: const Offset(-24, 0),
                                    child: Transform.rotate(angle: -0.18, child: _waitCardBack(opacity: .45)),
                                  ),
                                  Transform.translate(
                                    offset: const Offset(24, 0),
                                    child: Transform.rotate(angle: 0.18, child: _waitCardBack(opacity: .45)),
                                  ),
                                  _waitCardBack(opacity: .95),
                                ],
                              ),
                            ),
                            const SizedBox(height: 14),
                            const Text(
                              '等待上帝发牌',
                              style: TextStyle(color: AppColors.white, fontSize: 18, fontWeight: FontWeight.w700, letterSpacing: 1),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              syncing ? '正在同步你的身份牌…' : '上帝正在准备本局身份牌，请稍候',
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: AppColors.muted, fontSize: 12, height: 1.5),
                            ),
                            const SizedBox(height: 18),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                                  decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(999)),
                                  child: Text(
                                    seat > 0 ? '$seat 号' : '— 号',
                                    style: const TextStyle(
                                      color: AppColors.black,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w800,
                                      fontFeatures: [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Flexible(
                                  child: Text(
                                    name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(color: AppColors.white, fontSize: 16, fontWeight: FontWeight.w600),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 20),
                            Row(
                              children: [
                                const Text('已入座', style: TextStyle(color: AppColors.muted, fontSize: 12)),
                                const Spacer(),
                                Text(
                                  '$count / $maxPlayers 人',
                                  style: const TextStyle(
                                    color: AppColors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    fontFeatures: [FontFeature.tabularFigures()],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(999),
                              child: SizedBox(
                                height: 4,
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
                            if (players.isNotEmpty) ...[
                              const SizedBox(height: 12),
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxHeight: 170),
                                child: SingleChildScrollView(
                                  child: Wrap(
                                    spacing: 6,
                                    runSpacing: 6,
                                    alignment: WrapAlignment.center,
                                    children: [
                                      for (final p in players) _waitPlayerChip(p, seat),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                            const SizedBox(height: 14),
                            Text(
                              syncing ? '请稍候，身份牌同步后会自动亮起' : '发牌后身份牌会自动亮起 3 秒\n也可随时轻触牌面查看',
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: AppColors.dim, fontSize: 11, height: 1.6),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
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
