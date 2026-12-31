/// 角色元数据、板子预设与夜晚/白天提词脚本（与网页版 roles.js 保持一致）。
class Role {
  const Role({
    required this.key,
    required this.name,
    required this.en,
    required this.team,
    required this.card,
    required this.cardAspect,
    required this.brief,
  });

  final String key;
  final String name;
  final String en;
  final String team;
  final String card;

  /// 裁掉黑边后的卡面宽高比（宽 / 高），用于避免拉伸或留下黑边。
  final double cardAspect;
  final String brief;

  bool get isWolf => team == 'wolf';
}

const Map<String, Role> kRoles = {
  'werewolf': Role(
    key: 'werewolf',
    name: '狼人',
    en: 'Werewolf',
    team: 'wolf',
    card: 'assets/cards/werewolf.webp',
    cardAspect: 0.5465,
    brief: '每晚与同伴一起睁眼，商议并刀掉一名玩家；白天伪装成好人，混淆视听。',
  ),
  'white_wolf_king': Role(
    key: 'white_wolf_king',
    name: '白狼王',
    en: 'White Wolf King',
    team: 'wolf',
    card: 'assets/cards/white_wolf_king.webp',
    cardAspect: 0.6594,
    brief: '狼人阵营。白天可自爆并带走一名玩家；夜晚与狼人一起睁眼行动。',
  ),
  'seer': Role(
    key: 'seer',
    name: '预言家',
    en: 'Seer',
    team: 'good',
    card: 'assets/cards/seer.webp',
    cardAspect: 0.6441,
    brief: '每晚查验一名玩家，得知其是好人还是狼人，是好人阵营的眼睛。',
  ),
  'witch': Role(
    key: 'witch',
    name: '女巫',
    en: 'Witch',
    team: 'good',
    card: 'assets/cards/witch.webp',
    cardAspect: 0.6558,
    brief: '拥有解药和毒药各一瓶，每晚最多使用一瓶：可救回被刀者，或毒杀一名玩家。',
  ),
  'hunter': Role(
    key: 'hunter',
    name: '猎人',
    en: 'Hunter',
    team: 'good',
    card: 'assets/cards/hunter.webp',
    cardAspect: 0.6528,
    brief: '出局时可开枪带走一名玩家，被女巫毒死时无法开枪。',
  ),
  'guard': Role(
    key: 'guard',
    name: '守卫',
    en: 'Guard',
    team: 'good',
    card: 'assets/cards/guard.webp',
    cardAspect: 0.5493,
    brief: '每晚守护一名玩家使其免受狼人袭击，不能连续两晚守护同一人。',
  ),
  'knight': Role(
    key: 'knight',
    name: '骑士',
    en: 'Knight',
    team: 'good',
    card: 'assets/cards/knight.webp',
    cardAspect: 0.6660,
    brief: '好人阵营。白天投票前可翻牌决斗一名玩家：对方是狼人则对方出局，否则骑士出局。',
  ),
  'wolf_child': Role(
    key: 'wolf_child',
    name: '狼孩子',
    en: 'Wolf Child',
    team: 'good',
    card: 'assets/cards/wolf_child.webp',
    cardAspect: 0.6660,
    brief: '开局属于好人阵营，首夜选择一名榜样；榜样出局后，下一夜变成狼人并加入狼队。',
  ),
  'villager': Role(
    key: 'villager',
    name: '平民',
    en: 'Villager',
    team: 'good',
    card: 'assets/cards/villager.webp',
    cardAspect: 0.5876,
    brief: '没有特殊技能，凭发言与推理找出狼人，用投票把狼人放逐出局。',
  ),
};

/// 未翻开时卡背的宽高比（同样已裁掉黑边）。
const double kCardBackAspect = 0.6604;

const List<String> kRoleOrder = [
  'werewolf',
  'white_wolf_king',
  'seer',
  'witch',
  'hunter',
  'guard',
  'knight',
  'wolf_child',
  'villager',
];

const int kMinPlayers = 2;
const int kMaxPlayers = 20;

const Map<int, List<String>> kPresets = {
  2: ['werewolf', 'villager'],
  3: ['werewolf', 'seer', 'villager'],
  4: ['werewolf', 'seer', 'villager', 'villager'],
  5: ['werewolf', 'werewolf', 'seer', 'villager', 'villager'],
  6: ['werewolf', 'werewolf', 'seer', 'witch', 'villager', 'villager'],
  7: ['werewolf', 'werewolf', 'seer', 'witch', 'hunter', 'villager', 'villager'],
  8: ['werewolf', 'werewolf', 'werewolf', 'seer', 'witch', 'villager', 'villager', 'villager'],
  9: ['werewolf', 'werewolf', 'werewolf', 'seer', 'witch', 'hunter', 'villager', 'villager', 'villager'],
  10: ['werewolf', 'werewolf', 'werewolf', 'seer', 'witch', 'hunter', 'guard', 'villager', 'villager', 'villager'],
  11: ['werewolf', 'werewolf', 'werewolf', 'seer', 'witch', 'hunter', 'guard', 'villager', 'villager', 'villager', 'villager'],
  12: ['werewolf', 'werewolf', 'werewolf', 'werewolf', 'seer', 'witch', 'hunter', 'guard', 'villager', 'villager', 'villager', 'villager'],
  13: ['werewolf', 'werewolf', 'werewolf', 'werewolf', 'seer', 'witch', 'hunter', 'guard', 'villager', 'villager', 'villager', 'villager', 'villager'],
  14: ['werewolf', 'werewolf', 'werewolf', 'werewolf', 'seer', 'witch', 'hunter', 'guard', 'villager', 'villager', 'villager', 'villager', 'villager', 'villager'],
  15: ['werewolf', 'werewolf', 'werewolf', 'werewolf', 'werewolf', 'seer', 'witch', 'hunter', 'guard', 'villager', 'villager', 'villager', 'villager', 'villager', 'villager'],
  16: ['werewolf', 'werewolf', 'werewolf', 'werewolf', 'werewolf', 'seer', 'witch', 'hunter', 'guard', 'villager', 'villager', 'villager', 'villager', 'villager', 'villager', 'villager'],
  17: ['werewolf', 'werewolf', 'werewolf', 'werewolf', 'werewolf', 'seer', 'witch', 'hunter', 'guard', 'villager', 'villager', 'villager', 'villager', 'villager', 'villager', 'villager', 'villager'],
  18: ['werewolf', 'werewolf', 'werewolf', 'werewolf', 'werewolf', 'werewolf', 'seer', 'witch', 'hunter', 'guard', 'villager', 'villager', 'villager', 'villager', 'villager', 'villager', 'villager', 'villager'],
  19: ['werewolf', 'werewolf', 'werewolf', 'werewolf', 'werewolf', 'werewolf', 'seer', 'witch', 'hunter', 'guard', 'villager', 'villager', 'villager', 'villager', 'villager', 'villager', 'villager', 'villager', 'villager'],
  20: ['werewolf', 'werewolf', 'werewolf', 'werewolf', 'werewolf', 'werewolf', 'seer', 'witch', 'hunter', 'guard', 'villager', 'villager', 'villager', 'villager', 'villager', 'villager', 'villager', 'villager', 'villager', 'villager'],
};

int clampPlayers(int n) => n.clamp(kMinPlayers, kMaxPlayers);

List<String> autoRoles(int n) {
  final list = kPresets[clampPlayers(n)] ?? kPresets[5]!;
  return List<String>.from(list);
}

Map<String, int> countsOf(Iterable<String> roles) {
  final counts = <String, int>{for (final k in kRoleOrder) k: 0};
  for (final role in roles) {
    if (counts.containsKey(role)) counts[role] = counts[role]! + 1;
  }
  return counts;
}

Map<String, int> autoCounts(int n) => countsOf(autoRoles(n));

List<String>? manualToRoles(Map<String, int>? manual, int n) {
  if (manual == null) return null;
  final arr = <String>[];
  for (final key in kRoleOrder) {
    final v = (manual[key] ?? 0).clamp(0, kMaxPlayers);
    for (var i = 0; i < v; i++) {
      arr.add(key);
    }
  }
  if (arr.length != n) return null;
  return arr;
}

class BoardCheck {
  const BoardCheck({required this.ok, this.reason = '', this.roles = const [], this.counts = const {}});
  final bool ok;
  final String reason;
  final List<String> roles;
  final Map<String, int> counts;
}

BoardCheck checkBoard(List<String> roles, int n) {
  if (roles.isEmpty) return const BoardCheck(ok: false, reason: '还没有配置板子');
  if (roles.length != n) {
    return BoardCheck(ok: false, reason: '角色总数 ${roles.length} ≠ 玩家数 $n');
  }
  var wolves = 0;
  for (final key in roles) {
    final role = kRoles[key];
    if (role == null) return BoardCheck(ok: false, reason: '未知角色：$key');
    if (role.isWolf) wolves++;
  }
  if (wolves < 1) return const BoardCheck(ok: false, reason: '至少需要 1 名狼人阵营');
  if (wolves >= roles.length) return const BoardCheck(ok: false, reason: '不能全是狼人，至少留 1 名好人');
  return BoardCheck(ok: true, roles: List<String>.from(roles), counts: countsOf(roles));
}

class NightStep {
  const NightStep({required this.role, required this.open, required this.close, required this.label});
  final String role;
  final String open;
  final String close;
  final String label;
}

List<NightStep> nightSteps(Map<String, int> counts) {
  final steps = <NightStep>[];
  final hasWolf = (counts['werewolf'] ?? 0) > 0 || (counts['white_wolf_king'] ?? 0) > 0;
  if (hasWolf) {
    final label = (counts['white_wolf_king'] ?? 0) > 0 ? '狼人 / 白狼王' : '狼人';
    steps.add(NightStep(role: 'werewolf', open: 'wolf_open', close: 'wolf_close', label: label));
  }
  const rest = [
    NightStep(role: 'wolf_child', open: 'wolf_child_open', close: 'wolf_child_close', label: '狼孩子'),
    NightStep(role: 'seer', open: 'seer_open', close: 'seer_close', label: '预言家'),
    NightStep(role: 'witch', open: 'witch_open', close: 'witch_close', label: '女巫'),
    NightStep(role: 'guard', open: 'guard_open', close: 'guard_close', label: '守卫'),
  ];
  for (final s in rest) {
    if ((counts[s.role] ?? 0) > 0) steps.add(s);
  }
  return steps;
}

class CueStep {
  const CueStep({
    required this.key,
    required this.text,
    required this.phase,
    this.narr = '',
    this.role,
    this.action,
    this.sub = '',
    this.actionNarr = '',
  });

  final String key;
  final String text;
  final String phase;
  final String narr;
  final String? role;

  /// 需要上帝操作的步骤类型：guard / wolf / wolf_child / seer / witch / knight。
  final String? action;

  /// 主提词下方的动作说明（如“请选择你要刀的玩家”）。
  final String sub;

  /// 主旁白之后继续播放的动作口令音频名。
  final String actionNarr;
}

/// 角色睁眼后的动作提示：主提词只念一句，动作指令作为第二句一起显示和播报。
String cueActionHint(String? action) {
  switch (action) {
    case 'wolf':
      return '请选择你要刀的玩家';
    case 'wolf_child':
      return '请选择一名玩家作为你的榜样';
    case 'seer':
      return '请选择你要查验的玩家或对象';
    case 'witch':
      return '请选择是否使用解药或毒药';
    case 'guard':
      return '请选择今晚你要守护的玩家';
    case 'knight':
      return '可选择是否发动决斗，并指定一名玩家';
    case 'speak':
      return '按顺序依次发言，说明你的判断和怀疑';
    case 'vote':
      return '所有存活玩家同时投票，放逐一名玩家';
    default:
      return '';
  }
}

String cueActionNarr(String? action) {
  switch (action) {
    case 'wolf':
      return 'wolf_action';
    case 'wolf_child':
      return 'wolf_child_action';
    case 'seer':
      return 'seer_action';
    case 'witch':
      return 'witch_action';
    case 'guard':
      return 'guard_action';
    case 'knight':
      return 'knight_action';
    default:
      return '';
  }
}

List<CueStep> buildSteps(Map<String, int> counts) {
  final steps = <CueStep>[
    const CueStep(key: 'night_close', text: '天黑请闭眼', narr: 'night_close', phase: 'night'),
  ];
  for (final s in nightSteps(counts)) {
    final action = s.role == 'werewolf'
        ? 'wolf'
        : (s.role == 'wolf_child'
            ? 'wolf_child'
            : (s.role == 'seer'
                ? 'seer'
                : (s.role == 'witch' ? 'witch' : 'guard')));
    steps.add(CueStep(
      key: 'open:${s.role}',
      role: s.role,
      action: action,
      text: '${s.label}请睁眼',
      sub: cueActionHint(action),
      narr: s.open,
      actionNarr: cueActionNarr(action),
      phase: 'night',
    ));
    steps.add(CueStep(key: 'close:${s.role}', role: s.role, text: '${s.label}请闭眼', narr: s.close, phase: 'night'));
  }
  steps.addAll(const [
    CueStep(key: 'day_break', text: '天亮了', narr: 'day_break', phase: 'day'),
    CueStep(key: 'speak', action: 'speak', text: '请发言', sub: '按顺序依次发言，说明你的判断和怀疑', narr: 'speak', phase: 'day'),
  ]);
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

String boardText(Map<String, int> counts) {
  final parts = <String>[];
  for (final key in kRoleOrder) {
    final n = counts[key] ?? 0;
    if (n > 0) parts.add('$n ${kRoles[key]!.name}');
  }
  return parts.isEmpty ? '（空）' : parts.join(' · ');
}

/// 按当前板子构成生成双方获胜规则说明（标准屠边），与网页版 roles.js 一致。
String goodWinRule(Map<String, int> counts) {
  return '所有狼人阵营出局（含白狼王；狼孩子变狼后计入狼人阵营）。';
}

String wolfWinRule(Map<String, int> counts) {
  int num(String k) => (counts[k] ?? 0) < 0 ? 0 : (counts[k] ?? 0);
  final gods = num('seer') + num('witch') + num('hunter') + num('guard') + num('knight') + num('wolf_child');
  final villagers = num('villager');
  if (villagers > 0 && gods > 0) {
    return '屠边：所有平民（$villagers 人）出局，或所有神职/特殊（$gods 人）出局。';
  }
  if (villagers > 0) {
    return '屠边：所有平民（$villagers 人）出局即获胜（本板无神职）。';
  }
  if (gods > 0) {
    return '屠边：所有神职/特殊（$gods 人）出局即获胜（本板无平民）。';
  }
  return '消灭全部好人即获胜。';
}