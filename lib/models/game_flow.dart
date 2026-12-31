import 'role.dart';

/// 流程引擎使用的轻量玩家视图（与网页端 flow.js 的玩家对象字段一致）。
class FlowPlayer {
  const FlowPlayer({required this.seat, this.role, this.alive = true});

  final int seat;
  final String? role;
  final bool alive;
}

int _gi(dynamic v, [int fallback = 0]) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse('${v ?? ''}') ?? fallback;
}

int? _gni(dynamic v) {
  if (v == null) return null;
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse('$v');
}

bool _gb(dynamic v, [bool fallback = false]) {
  if (v is bool) return v;
  if (v is num) return v != 0;
  final s = '${v ?? ''}'.toLowerCase();
  if (s == 'true' || s == '1') return true;
  if (s == 'false' || s == '0') return false;
  return fallback;
}

String _gs(dynamic v, [String fallback = '']) => v == null ? fallback : '$v';

class GameRules {
  GameRules({required this.order, required this.witchSelfSave, required this.sameGuardSaveDies});

  String order; // guard_first | wolf_first
  bool witchSelfSave;
  bool sameGuardSaveDies;

  factory GameRules.fromJson(dynamic raw, Map<String, int> counts) {
    final j = raw is Map ? Map<String, dynamic>.from(raw) : const <String, dynamic>{};
    final order = _gs(j['order']);
    return GameRules(
      order: order == 'guard_first' || order == 'wolf_first' ? order : flowDefaultOrder(counts),
      witchSelfSave: _gb(j['witchSelfSave'], true),
      sameGuardSaveDies: _gb(j['sameGuardSaveDies'], false),
    );
  }

  Map<String, dynamic> toJson() => {
        'order': order,
        'witchSelfSave': witchSelfSave,
        'sameGuardSaveDies': sameGuardSaveDies,
      };
}

class NightCur {
  NightCur();

  bool guardDone = false;
  int? guardTarget;
  bool wolfDone = false;
  int? wolfTarget;
  bool wolfChildDone = false;
  bool seerDone = false;
  int? seerTarget;
  String? seerResult;
  bool witchDone = false;
  bool witchSave = false;
  int? witchPoison;

  factory NightCur.fromJson(dynamic raw) {
    final j = raw is Map ? Map<String, dynamic>.from(raw) : const <String, dynamic>{};
    return NightCur()
      ..guardDone = _gb(j['guardDone'])
      ..guardTarget = _gni(j['guardTarget'])
      ..wolfDone = _gb(j['wolfDone'])
      ..wolfTarget = _gni(j['wolfTarget'])
      ..wolfChildDone = _gb(j['wolfChildDone'])
      ..seerDone = _gb(j['seerDone'])
      ..seerTarget = _gni(j['seerTarget'])
      ..seerResult = j['seerResult'] == null ? null : _gs(j['seerResult'])
      ..witchDone = _gb(j['witchDone'])
      ..witchSave = _gb(j['witchSave'])
      ..witchPoison = _gni(j['witchPoison']);
  }

  Map<String, dynamic> toJson() => {
        'guardDone': guardDone,
        'guardTarget': guardTarget,
        'wolfDone': wolfDone,
        'wolfTarget': wolfTarget,
        'wolfChildDone': wolfChildDone,
        'seerDone': seerDone,
        'seerTarget': seerTarget,
        'seerResult': seerResult,
        'witchDone': witchDone,
        'witchSave': witchSave,
        'witchPoison': witchPoison,
      };
}

class DawnState {
  DawnState();

  int round = 0;
  List<int> deaths = [];
  String text = '';
  bool resolved = false;
  bool saved = false;
  bool guarded = false;
  int? poisoned;
  int? wolfTarget;
  int? guardTarget;
  bool wolfChildTurned = false;
  List<String> notes = [];

  factory DawnState.fromJson(dynamic raw) {
    final j = raw is Map ? Map<String, dynamic>.from(raw) : const <String, dynamic>{};
    return DawnState()
      ..round = _gi(j['round'])
      ..deaths = (j['deaths'] as List? ?? const []).map((e) => _gi(e)).toList()
      ..text = _gs(j['text'])
      ..resolved = _gb(j['resolved'])
      ..saved = _gb(j['saved'])
      ..guarded = _gb(j['guarded'])
      ..poisoned = _gni(j['poisoned'])
      ..wolfTarget = _gni(j['wolfTarget'])
      ..guardTarget = _gni(j['guardTarget'])
      ..wolfChildTurned = _gb(j['wolfChildTurned'])
      ..notes = (j['notes'] as List? ?? const []).map((e) => '$e').toList();
  }

  Map<String, dynamic> toJson() => {
        'round': round,
        'deaths': List<int>.from(deaths),
        'text': text,
        'resolved': resolved,
        'saved': saved,
        'guarded': guarded,
        'poisoned': poisoned,
        'wolfTarget': wolfTarget,
        'guardTarget': guardTarget,
        'wolfChildTurned': wolfChildTurned,
        'notes': List<String>.from(notes),
      };
}

class DayState {
  DayState({required this.round});

  int round;
  bool knightDone = false;
  int? knightTarget;
  String? knightResult; // win | lose
  List<int> knightDeaths = [];

  factory DayState.fromJson(dynamic raw, int fallbackRound) {
    final j = raw is Map ? Map<String, dynamic>.from(raw) : const <String, dynamic>{};
    return DayState(round: _gi(j['round'], fallbackRound))
      ..knightDone = _gb(j['knightDone'])
      ..knightTarget = _gni(j['knightTarget'])
      ..knightResult = j['knightResult'] == null ? null : _gs(j['knightResult'])
      ..knightDeaths = (j['knightDeaths'] as List? ?? const []).map((e) => _gi(e)).toList();
  }

  Map<String, dynamic> toJson() => {
        'round': round,
        'knightDone': knightDone,
        'knightTarget': knightTarget,
        'knightResult': knightResult,
        'knightDeaths': List<int>.from(knightDeaths),
      };
}

class GameState {
  GameState({
    required this.template,
    required this.rules,
    required this.round,
    required this.cur,
    required this.dawn,
    required this.day,
    this.antidote = true,
    this.poison = true,
    this.wolfChildModel,
    this.wolfChildTurned = false,
    this.wolfChildDecidedRound = 0,
    this.lastGuardRound = 0,
    this.lastGuardSeat,
    List<Map<String, dynamic>>? checks,
    List<Map<String, dynamic>>? history,
  })  : checks = checks ?? [],
        history = history ?? [];

  String template;
  GameRules rules;
  int round;
  bool antidote;
  bool poison;
  int? wolfChildModel;
  bool wolfChildTurned;
  int wolfChildDecidedRound;
  int lastGuardRound;
  int? lastGuardSeat;
  NightCur cur;
  List<Map<String, dynamic>> checks;
  List<Map<String, dynamic>> history;
  DawnState dawn;
  DayState day;

  factory GameState.initial(Map<String, int> counts) {
    final g = GameState(
      template: flowTemplateName(counts),
      rules: GameRules(
        order: flowDefaultOrder(counts),
        witchSelfSave: true,
        sameGuardSaveDies: false,
      ),
      round: 1,
      cur: NightCur(),
      dawn: DawnState(),
      day: DayState(round: 1),
    );
    g.cur = g._emptyCur();
    return g;
  }

  NightCur _emptyCur() {
    return NightCur()
      ..wolfChildDone = wolfChildModel != null || wolfChildDecidedRound > 0;
  }

  factory GameState.fromJson(dynamic raw, Map<String, int> counts) {
    if (raw is! Map) return GameState.initial(counts);
    final j = Map<String, dynamic>.from(raw);
    final round = _gi(j['round'], 1);
    final wolfChild = j['wolfChild'] is Map ? Map<String, dynamic>.from(j['wolfChild']) : const <String, dynamic>{};
    final lastGuard = j['lastGuard'] is Map ? Map<String, dynamic>.from(j['lastGuard']) : const <String, dynamic>{};
    final potions = j['potions'] is Map ? Map<String, dynamic>.from(j['potions']) : const <String, dynamic>{};
    final g = GameState(
      template: _gs(j['template'], flowTemplateName(counts)),
      rules: GameRules.fromJson(j['rules'], counts),
      round: round,
      antidote: _gb(potions['antidote'], true),
      poison: _gb(potions['poison'], true),
      wolfChildModel: _gni(wolfChild['model']),
      wolfChildTurned: _gb(wolfChild['turned']),
      wolfChildDecidedRound: _gi(wolfChild['decidedRound'], _gb(wolfChild['turned']) ? 1 : 0),
      lastGuardRound: _gi(lastGuard['round']),
      lastGuardSeat: _gni(lastGuard['seat']),
      checks: (j['checks'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList(),
      history: (j['history'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList(),
      cur: j['cur'] is Map ? NightCur.fromJson(j['cur']) : NightCur(),
      dawn: DawnState.fromJson(j['dawn']),
      day: DayState.fromJson(j['day'], round),
    );
    if (j['cur'] is! Map) g.cur = g._emptyCur();
    return g;
  }

  Map<String, dynamic> toJson() => {
        'v': 1,
        'template': template,
        'rules': rules.toJson(),
        'round': round,
        'potions': {'antidote': antidote, 'poison': poison},
        'wolfChild': {
          'model': wolfChildModel,
          'turned': wolfChildTurned,
          'decidedRound': wolfChildDecidedRound,
        },
        'lastGuard': {'round': lastGuardRound, 'seat': lastGuardSeat},
        'cur': cur.toJson(),
        'checks': checks,
        'dawn': dawn.toJson(),
        'day': day.toJson(),
        'history': history,
      };

  void resetNight(int nextRound) {
    round = nextRound;
    cur = _emptyCur();
    day = DayState(round: nextRound);
  }

  bool get nightLocked => dawn.resolved && dawn.round == round;
}

bool _has(Map<String, int> counts, String k) => (counts[k] ?? 0) > 0;

String flowTemplateName(Map<String, int> counts) {
  final core = <String>[];
  if (_has(counts, 'seer')) core.add('预');
  if (_has(counts, 'witch')) core.add('女');
  if (_has(counts, 'hunter')) core.add('猎');
  if (_has(counts, 'guard')) core.add('守');
  final extra = <String>[];
  if (_has(counts, 'white_wolf_king')) extra.add('白狼王');
  if (_has(counts, 'knight')) extra.add('骑士');
  if (_has(counts, 'wolf_child')) extra.add('狼孩子');
  final base = core.isEmpty ? '基础' : core.join();
  return '${extra.isEmpty ? '' : '${extra.join('·')} · '}$base';
}

String flowDefaultOrder(Map<String, int> counts) => _has(counts, 'guard') ? 'guard_first' : 'wolf_first';

String flowOrderText(Map<String, int> counts, GameRules rules) {
  final slots = rules.order == 'guard_first'
      ? const ['guard', 'wolf', 'wolf_child', 'seer', 'witch']
      : const ['wolf', 'wolf_child', 'witch', 'seer', 'guard'];
  const names = {
    'guard': '守卫',
    'wolf': '狼队',
    'wolf_child': '狼孩子',
    'seer': '预言家',
    'witch': '女巫',
  };
  final out = <String>[];
  for (final k in slots) {
    if (k == 'guard' && !_has(counts, 'guard')) continue;
    if (k == 'wolf' && !(_has(counts, 'werewolf') || _has(counts, 'white_wolf_king') || _has(counts, 'wolf_child'))) continue;
    if (k == 'wolf_child' && !_has(counts, 'wolf_child')) continue;
    if (k == 'seer' && !_has(counts, 'seer')) continue;
    if (k == 'witch' && !_has(counts, 'witch')) continue;
    out.add(names[k]!);
  }
  return out.isEmpty ? '无夜晚角色' : out.join(' → ');
}

bool flowNightLocked(GameState g, [int? round]) {
  final r = round ?? g.round;
  return g.dawn.resolved && g.dawn.round == r;
}

/// 当前动作步骤是否已完成：必须选目标或明确点空过/不发动，才允许进入下一步。
bool flowStepResolved(GameState g, CueStep? step, List<FlowPlayer> players) {
  if (step == null || step.action == null) return true;
  final a = step.action;
  final c = g.cur;
  if (step.phase == 'night') {
    if (g.nightLocked) return true;
    if (a == 'guard') return c.guardDone;
    if (a == 'wolf') return c.wolfDone;
    if (a == 'wolf_child') return c.wolfChildDone || g.wolfChildModel != null || g.wolfChildDecidedRound > 0;
    if (a == 'seer') return c.seerDone;
    if (a == 'witch') return c.witchDone;
  }
  if (a == 'knight') {
    if (g.day.round == g.round && g.day.knightDone) return true;
    return !players.any((p) => p.alive && p.role == 'knight');
  }
  return true;
}

bool flowIsWolfNow(GameState g, FlowPlayer? p) {
  if (p == null || p.role == null) return false;
  if (p.role == 'werewolf' || p.role == 'white_wolf_king') return true;
  if (p.role == 'wolf_child' && g.wolfChildTurned) return true;
  return false;
}

String seerResultFor(GameState g, List<FlowPlayer> players, int seat) {
  FlowPlayer? p;
  for (final x in players) {
    if (x.seat == seat) {
      p = x;
      break;
    }
  }
  return flowIsWolfNow(g, p) ? 'wolf' : 'good';
}

Set<String> _aliveRoles(List<FlowPlayer> players, Map<String, int> counts) {
  final set = <String>{};
  var any = false;
  for (final p in players) {
    if (p.alive && p.role != null) {
      set.add(p.role!);
      any = true;
    }
  }
  if (!any) {
    counts.forEach((k, v) {
      if (v > 0) set.add(k);
    });
  }
  return set;
}

List<CueStep> buildFlowSteps(Map<String, int> counts, GameState g, List<FlowPlayer> players) {
  final steps = <CueStep>[
    const CueStep(key: 'night_close', text: '天黑请闭眼', narr: 'night_close', phase: 'night'),
  ];
  final alive = _aliveRoles(players, counts);
  final turnedChild = g.wolfChildTurned;
  final hasWolf = alive.contains('werewolf') || alive.contains('white_wolf_king') || (turnedChild && alive.contains('wolf_child'));
  final slots = g.rules.order == 'guard_first'
      ? const ['guard', 'wolf', 'wolf_child', 'seer', 'witch']
      : const ['wolf', 'wolf_child', 'witch', 'seer', 'guard'];

  void addRole(String role, String openKey, String closeKey, String action, String label) {
    steps.add(CueStep(
      key: 'open:$role',
      role: role,
      action: action,
      text: '$label请睁眼',
      sub: cueActionHint(action),
      narr: openKey,
      actionNarr: cueActionNarr(action),
      phase: 'night',
    ));
    steps.add(CueStep(key: 'close:$role', role: role, text: '$label请闭眼', narr: closeKey, phase: 'night'));
  }

  for (final slot in slots) {
    if (slot == 'guard') {
      if (!alive.contains('guard')) continue;
      addRole('guard', 'guard_open', 'guard_close', 'guard', '守卫');
    } else if (slot == 'wolf') {
      if (!hasWolf) continue;
      final wolfLabel = (counts['white_wolf_king'] ?? 0) > 0 ? '狼人 / 白狼王' : '狼人';
      addRole('werewolf', 'wolf_open', 'wolf_close', 'wolf', wolfLabel);
    } else if (slot == 'wolf_child') {
      if (!alive.contains('wolf_child') || turnedChild) continue;
      addRole('wolf_child', 'wolf_child_open', 'wolf_child_close', 'wolf_child', '狼孩子');
    } else if (slot == 'seer') {
      if (!alive.contains('seer')) continue;
      addRole('seer', 'seer_open', 'seer_close', 'seer', '预言家');
    } else if (slot == 'witch') {
      if (!alive.contains('witch')) continue;
      addRole('witch', 'witch_open', 'witch_close', 'witch', '女巫');
    }
  }

  steps.add(const CueStep(key: 'day_break', text: '天亮了', narr: 'day_break', phase: 'day'));
  // 天亮结算与昨晚结果合并为同一屏，由天亮面板展示并在播报时连读
  steps.add(const CueStep(
    key: 'speak',
    action: 'speak',
    text: '请发言',
    sub: '按顺序依次发言，说明你的判断和怀疑',
    narr: 'speak',
    phase: 'day',
  ));
  if ((counts['knight'] ?? 0) > 0) {
    steps.add(const CueStep(
      key: 'knight_duel',
      role: 'knight',
      action: 'knight',
      text: '骑士可发动决斗',
      sub: '可选择是否发动决斗，并指定一名玩家',
      narr: 'knight_duel',
      actionNarr: 'knight_action',
      phase: 'day',
    ));
  }
  steps.add(const CueStep(
    key: 'vote',
    action: 'vote',
    text: '请投票',
    sub: '所有存活玩家同时投票，放逐一名玩家',
    narr: 'vote',
    phase: 'day',
  ));
  return steps;
}

/// 切到下一步前，把当前动作步骤里没选的项明确记为“空过”。
void flowCompleteStepIfNeeded(GameState g, CueStep step) {
  final action = step.action;
  if (action == null) return;
  if (step.phase == 'night') {
    if (g.nightLocked) return;
    final c = g.cur;
    if (action == 'guard') {
      c.guardDone = true;
    } else if (action == 'wolf') {
      c.wolfDone = true;
    } else if (action == 'wolf_child') {
      c.wolfChildDone = true;
      if (g.wolfChildDecidedRound == 0) g.wolfChildDecidedRound = g.round;
    } else if (action == 'seer') {
      c.seerDone = true;
    } else if (action == 'witch') {
      c.witchDone = true;
    }
  } else if (action == 'knight') {
    if (g.day.round != g.round) g.day = DayState(round: g.round);
    g.day.knightDone = true;
  }
}

class DawnOutcome {
  const DawnOutcome({required this.deaths, required this.newlyResolved, required this.text, required this.notes});
  final List<int> deaths;
  final bool newlyResolved;
  final String text;
  final List<String> notes;
}

DawnOutcome resolveDawn(GameState g, List<FlowPlayer> players, [int? round]) {
  if (round != null) g.round = round;
  if (g.dawn.resolved && g.dawn.round == g.round) {
    return DawnOutcome(
      deaths: List<int>.from(g.dawn.deaths),
      newlyResolved: false,
      text: g.dawn.text,
      notes: List<String>.from(g.dawn.notes),
    );
  }
  final c = g.cur;
  final wolfTarget = c.wolfTarget;
  final guardTarget = c.guardTarget;
  final guarded = wolfTarget != null && guardTarget == wolfTarget;
  int? witchSeat;
  for (final p in players) {
    if (p.alive && p.role == 'witch') {
      witchSeat = p.seat;
      break;
    }
  }
  final selfSaveBlocked = wolfTarget != null && witchSeat == wolfTarget && !g.rules.witchSelfSave;
  final saved = wolfTarget != null && c.witchSave && g.antidote && !selfSaveBlocked;
  // 女巫每晚最多用一瓶：解药生效时忽略毒药字段；没有解药库存也不能救人。
  final poisonSeat = (!c.witchSave && c.witchPoison != null && g.poison) ? c.witchPoison : null;
  var wolfDies = false;
  final notes = <String>[];
  if (wolfTarget != null) {
    if (guarded && saved) {
      wolfDies = g.rules.sameGuardSaveDies;
    } else if (guarded || saved) {
      wolfDies = false;
    } else {
      wolfDies = true;
    }
    if (!wolfDies) {
      if (guarded && saved) {
        notes.add('狼队刀口 $wolfTarget 号同守同救，存活');
      } else if (guarded) {
        notes.add('狼队刀口 $wolfTarget 号被守卫守住');
      } else {
        notes.add('狼队刀口 $wolfTarget 号被女巫救回');
      }
    }
  } else {
    notes.add('狼队本夜空刀');
  }
  final deadSet = <int>{};
  if (wolfDies && wolfTarget != null) deadSet.add(wolfTarget);
  if (poisonSeat != null) {
    deadSet.add(poisonSeat);
    notes.add('女巫使用毒药：$poisonSeat 号');
  }
  final deaths = deadSet.toList()..sort();
  final text = deaths.isEmpty ? '昨晚是平安夜' : '昨晚 ${deaths.join('、')} 号倒牌';

  for (final d in deaths) {
    FlowPlayer? dp;
    for (final p in players) {
      if (p.seat == d) {
        dp = p;
        break;
      }
    }
    if (dp != null && dp.role == 'hunter') {
      if (poisonSeat == d) {
        notes.add('$d 号是猎人，被毒出局不能开枪');
      } else {
        notes.add('$d 号是猎人，可开枪带走一名玩家');
      }
    }
  }

  var childTurned = false;
  if (g.wolfChildModel != null && !g.wolfChildTurned && deadSet.contains(g.wolfChildModel)) {
    g.wolfChildTurned = true;
    childTurned = true;
    notes.add('狼孩子榜样 ${g.wolfChildModel} 号出局，下一夜加入狼队');
  }

  if (saved) g.antidote = false;
  if (poisonSeat != null) g.poison = false;
  g.lastGuardRound = g.round;
  g.lastGuardSeat = guardTarget;

  g.dawn = DawnState()
    ..round = g.round
    ..deaths = List<int>.from(deaths)
    ..text = text
    ..resolved = true
    ..saved = saved
    ..guarded = guarded
    ..poisoned = poisonSeat
    ..wolfTarget = wolfTarget
    ..guardTarget = guardTarget
    ..wolfChildTurned = childTurned
    ..notes = List<String>.from(notes);

  g.history.removeWhere((h) => _gi(h['round']) == g.round);
  g.history.add({
    'round': g.round,
    'wolfTarget': wolfTarget,
    'guardTarget': guardTarget,
    'saved': saved,
    'guarded': guarded,
    'poisoned': poisonSeat,
    'deaths': List<int>.from(deaths),
    'text': text,
    'notes': List<String>.from(notes),
  });
  g.history.sort((a, b) => _gi(a['round']).compareTo(_gi(b['round'])));

  return DawnOutcome(
    deaths: List<int>.from(deaths),
    newlyResolved: true,
    text: text,
    notes: List<String>.from(notes),
  );
}

bool _markWolfChildIfModelDied(GameState g, List<int> deaths) {
  if (g.wolfChildTurned || g.wolfChildModel == null) return false;
  if (deaths.contains(g.wolfChildModel)) {
    g.wolfChildTurned = true;
    return true;
  }
  return false;
}

class KnightOutcome {
  const KnightOutcome({
    required this.deaths,
    required this.result,
    required this.target,
    required this.knightSeat,
    required this.wolfChildTurned,
  });
  final List<int> deaths;
  final String result; // win | lose
  final int target;
  final int knightSeat;
  final bool wolfChildTurned;
}

KnightOutcome? knightDuel(GameState g, List<FlowPlayer> players, int targetSeat) {
  FlowPlayer? knight;
  for (final p in players) {
    if (p.alive && p.role == 'knight') {
      knight = p;
      break;
    }
  }
  if (knight == null) return null;
  FlowPlayer? target;
  for (final p in players) {
    if (p.alive && p.seat == targetSeat) {
      target = p;
      break;
    }
  }
  if (target == null || target.seat == knight.seat) return null;
  final isWolf = flowIsWolfNow(g, target);
  final deaths = isWolf ? [target.seat] : [knight.seat];
  if (g.day.round != g.round) g.day = DayState(round: g.round);
  g.day
    ..knightDone = true
    ..knightTarget = target.seat
    ..knightResult = isWolf ? 'win' : 'lose'
    ..knightDeaths = List<int>.from(deaths);
  final turned = _markWolfChildIfModelDied(g, deaths);
  for (final h in g.history) {
    if (_gi(h['round']) == g.round) {
      h['duel'] = {
        'target': target.seat,
        'result': isWolf ? 'win' : 'lose',
        'deaths': List<int>.from(deaths),
      };
      break;
    }
  }
  return KnightOutcome(
    deaths: List<int>.from(deaths),
    result: isWolf ? 'win' : 'lose',
    target: target.seat,
    knightSeat: knight.seat,
    wolfChildTurned: turned,
  );
}

class HistoryNode {
  const HistoryNode({
    required this.round,
    required this.phase,
    required this.role,
    required this.label,
    required this.value,
    this.detail = '',
  });

  final int round;
  final String phase; // night | dawn | day
  final String role;
  final String label;
  final String value;
  final String detail;
}

/// 历史主要节点：按回合汇总每夜行动、天亮结果与骑士决斗（与网页端 historyNodes 保持一致）。
List<HistoryNode> historyNodes(GameState g, List<FlowPlayer> players) {
  final out = <HistoryNode>[];
  final histByRound = <int, Map<String, dynamic>>{};
  var maxRound = g.round;
  for (final h in g.history) {
    final r = _gi(h['round']);
    histByRound[r] = h;
    if (r > maxRound) maxRound = r;
  }
  bool boardHas(String role) => players.any((p) => p.role == role);

  for (var r = 1; r <= maxRound; r++) {
    final h = histByRound[r];
    final live = h == null && r == g.round;
    if (h == null && !live) continue;
    final c = g.cur;
    final nodes = <HistoryNode>[];
    void add(String role, String label, String value) {
      nodes.add(HistoryNode(round: r, phase: 'night', role: role, label: label, value: value));
    }

    final guardTarget = h != null ? _gni(h['guardTarget']) : (c.guardDone ? c.guardTarget : null);
    if (guardTarget != null) add('guard', '守卫', '守护 $guardTarget 号');
    if (h != null || c.wolfDone) {
      final wt = h != null ? _gni(h['wolfTarget']) : c.wolfTarget;
      add('wolf', '狼队', wt != null ? '袭击 $wt 号' : '空刀');
    }
    if (g.wolfChildDecidedRound == r && g.wolfChildDecidedRound > 0) {
      add('wolf_child', '狼孩子', g.wolfChildModel != null ? '榜样 ${g.wolfChildModel} 号' : '未选榜样');
    }
    Map<String, dynamic>? chk;
    for (final x in g.checks) {
      if (_gi(x['round']) == r) {
        chk = x;
        break;
      }
    }
    if (chk != null && chk['seat'] != null) {
      final seat = _gni(chk['seat'])!;
      add('seer', '预言家', '查验 $seat 号 · ${_gs(chk['result']) == 'wolf' ? '狼人' : '好人'}');
    } else if (live && c.seerDone && c.seerTarget != null) {
      add('seer', '预言家', '查验 ${c.seerTarget} 号 · ${c.seerResult == 'wolf' ? '狼人' : '好人'}');
    }
    final witchHas = boardHas('witch') ||
        (h != null && (_gb(h['saved']) || _gni(h['poisoned']) != null)) ||
        (live && c.witchDone && (c.witchSave || c.witchPoison != null));
    if (witchHas) {
      var wv = '';
      if (h != null) {
        final saved = _gb(h['saved']);
        final wt = _gni(h['wolfTarget']);
        final poisoned = _gni(h['poisoned']);
        if (saved && wt != null) {
          wv = '解药救 $wt 号';
        } else if (poisoned != null) {
          wv = '毒药 $poisoned 号';
        } else if (boardHas('witch')) {
          wv = '不用药';
        }
      } else if (c.witchDone) {
        if (c.witchSave && c.wolfTarget != null) {
          wv = '解药救 ${c.wolfTarget} 号';
        } else if (!c.witchSave && c.witchPoison != null) {
          wv = '毒药 ${c.witchPoison} 号';
        } else {
          wv = '不用药';
        }
      }
      if (wv.isNotEmpty) add('witch', '女巫', wv);
    }
    if (h != null) {
      final detail = (h['notes'] as List? ?? const []).map((e) => '$e').join(' · ');
      nodes.add(HistoryNode(
        round: r,
        phase: 'dawn',
        role: 'dawn',
        label: '天亮',
        value: _gs(h['text']),
        detail: detail,
      ));
    }
    final rawDuel = h?['duel'];
    Map<String, dynamic>? duel = rawDuel is Map ? Map<String, dynamic>.from(rawDuel) : null;
    if (duel == null && g.day.round == r && g.day.knightDone && g.day.knightTarget != null) {
      duel = {
        'target': g.day.knightTarget,
        'result': g.day.knightResult,
      };
    }
    if (duel != null) {
      final target = _gni(duel['target']);
      final res = _gs(duel['result']);
      if (target != null) {
        nodes.add(HistoryNode(
          round: r,
          phase: 'day',
          role: 'knight',
          label: '骑士',
          value: '决斗 $target 号 · ${res == 'win' ? '对方出局' : '骑士出局'}',
        ));
      }
    }
    out.addAll(nodes);
  }
  return out;
}