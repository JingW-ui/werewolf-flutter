import 'package:flutter_test/flutter_test.dart';

import 'package:werewolf_flutter/models/game_flow.dart';
import 'package:werewolf_flutter/models/room.dart';
import 'package:werewolf_flutter/models/role.dart';

List<FlowPlayer> _players() => const [
      FlowPlayer(seat: 1, role: 'werewolf'),
      FlowPlayer(seat: 2, role: 'werewolf'),
      FlowPlayer(seat: 3, role: 'seer'),
      FlowPlayer(seat: 4, role: 'witch'),
      FlowPlayer(seat: 5, role: 'guard'),
      FlowPlayer(seat: 6, role: 'hunter'),
      FlowPlayer(seat: 7, role: 'knight'),
      FlowPlayer(seat: 8, role: 'wolf_child'),
      FlowPlayer(seat: 9, role: 'villager'),
      FlowPlayer(seat: 10, role: 'villager'),
    ];

Map<String, int> _counts() => const {
      'werewolf': 2,
      'seer': 1,
      'witch': 1,
      'guard': 1,
      'hunter': 1,
      'knight': 1,
      'wolf_child': 1,
      'villager': 2,
    };

void main() {
  group('板型模板与流程步骤', () {
    test('模板名与默认夜晚顺序由板子决定', () {
      expect(flowTemplateName(_counts()), '骑士·狼孩子 · 预女猎守');
      expect(flowTemplateName({'werewolf': 1, 'villager': 1}), '基础');
      expect(flowTemplateName({'werewolf': 2, 'seer': 1, 'witch': 1, 'hunter': 1, 'villager': 4}),
          '预女猎');
      expect(flowDefaultOrder(_counts()), 'guard_first');
      expect(flowDefaultOrder({'werewolf': 2, 'seer': 1, 'witch': 1}), 'wolf_first');
    });

    test('守卫先与狼人先模板改变夜晚步骤顺序', () {
      final g = GameState.initial(_counts());
      final defaultTexts = buildFlowSteps(_counts(), g, _players()).map((s) => s.text).toList();
      expect(defaultTexts.indexOf('守卫请睁眼'), lessThan(defaultTexts.indexOf('狼人请睁眼')));
      expect(flowOrderText(_counts(), g.rules), '守卫 → 狼队 → 狼孩子 → 预言家 → 女巫');

      g.rules.order = 'wolf_first';
      final wolfFirst = buildFlowSteps(_counts(), g, _players()).map((s) => s.text).toList();
      expect(wolfFirst.indexOf('狼人请睁眼'), lessThan(wolfFirst.indexOf('守卫请睁眼')));
      expect(wolfFirst.indexOf('女巫请睁眼'), lessThan(wolfFirst.indexOf('预言家请睁眼')));
      expect(flowOrderText(_counts(), g.rules), '狼队 → 狼孩子 → 女巫 → 预言家 → 守卫');
    });

    test('猎人没有夜晚步骤，骑士在白天发言后出现', () {
      final g = GameState.initial(_counts());
      final steps = buildFlowSteps(_counts(), g, _players());
      expect(steps.any((s) => s.role == 'hunter'), isFalse);
      final texts = steps.map((s) => s.text).toList();
      expect(texts.contains('骑士可发动决斗'), isTrue);
      expect(texts.indexOf('骑士可发动决斗'), greaterThan(texts.indexOf('请发言')));
      expect(texts.indexOf('骑士可发动决斗'), lessThan(texts.indexOf('请投票')));
    });

    test('出局角色不再进入夜晚步骤', () {
      final g = GameState.initial(_counts());
      final alive = _players().where((p) => p.seat != 3 && p.seat != 5).toList();
      final texts = buildFlowSteps(_counts(), g, alive).map((s) => s.text).toList();
      expect(texts.contains('预言家请睁眼'), isFalse);
      expect(texts.contains('守卫请睁眼'), isFalse);
      expect(texts.contains('女巫请睁眼'), isTrue);
    });
  });

  group('天亮自动结算', () {
    test('狼刀未被救/守则倒牌，平安夜与猎人提示正确', () {
      final g = GameState.initial(_counts());
      g.cur
        ..wolfDone = true
        ..wolfTarget = 6;
      final out = resolveDawn(g, _players());
      expect(out.newlyResolved, isTrue);
      expect(out.deaths, [6]);
      expect(out.text, '昨晚 6 号倒牌');
      expect(out.notes.any((n) => n.contains('6 号是猎人，可开枪')), isTrue);
      expect(g.history.length, 1);
      expect(g.history.first['deaths'], [6]);
    });

    test('守卫守住狼队刀口则无人出局', () {
      final g = GameState.initial(_counts());
      g.cur
        ..guardDone = true
        ..guardTarget = 9
        ..wolfDone = true
        ..wolfTarget = 9;
      final out = resolveDawn(g, _players());
      expect(out.deaths, isEmpty);
      expect(out.text, '昨晚是平安夜');
      expect(out.notes.any((n) => n.contains('被守卫守住')), isTrue);
      expect(g.lastGuardSeat, 9);
      expect(g.lastGuardRound, 1);
    });

    test('同守同救默认存活并消耗解药；开启村规后死亡', () {
      final g = GameState.initial(_counts());
      g.cur
        ..guardDone = true
        ..guardTarget = 9
        ..wolfDone = true
        ..wolfTarget = 9
        ..witchDone = true
        ..witchSave = true;
      var out = resolveDawn(g, _players());
      expect(out.deaths, isEmpty);
      expect(g.antidote, isFalse);
      expect(g.poison, isTrue);
      expect(out.notes.any((n) => n.contains('同守同救，存活')), isTrue);

      final g2 = GameState.initial(_counts());
      g2.rules.sameGuardSaveDies = true;
      g2.cur
        ..guardDone = true
        ..guardTarget = 9
        ..wolfDone = true
        ..wolfTarget = 9
        ..witchDone = true
        ..witchSave = true;
      final out2 = resolveDawn(g2, _players());
      expect(out2.deaths, [9]);
      expect(g2.antidote, isFalse);
    });

    test('女巫毒药不怕守卫且每晚最多一瓶；被毒猎人不能开枪', () {
      final g = GameState.initial(_counts());
      g.cur
        ..guardDone = true
        ..guardTarget = 6
        ..wolfDone = true
        ..wolfTarget = 4 // 女巫本人，未用解药会被刀
        ..witchDone = true
        ..witchSave = false
        ..witchPoison = 6;
      final out = resolveDawn(g, _players());
      expect(out.deaths, [4, 6]);
      expect(g.poison, isFalse);
      expect(g.antidote, isTrue);
      expect(out.notes.any((n) => n.contains('6 号是猎人，被毒出局不能开枪')), isTrue);
    });

    test('解药生效时忽略毒药字段，保证每晚最多使用一瓶', () {
      final g = GameState.initial(_counts());
      g.cur
        ..wolfDone = true
        ..wolfTarget = 9
        ..witchDone = true
        ..witchSave = true
        ..witchPoison = 6;
      final out = resolveDawn(g, _players());
      expect(out.deaths, isEmpty);
      expect(g.antidote, isFalse);
      expect(g.poison, isTrue);
    });

    test('女巫不可自救时引擎也拦截自救', () {
      final g = GameState.initial(_counts());
      g.rules.witchSelfSave = false;
      g.cur
        ..wolfDone = true
        ..wolfTarget = 4
        ..witchDone = true
        ..witchSave = true;
      final out = resolveDawn(g, _players());
      expect(out.deaths, [4]);
      expect(g.antidote, isTrue);
      expect(g.dawn.saved, isFalse);
    });

    test('天亮结算幂等：重复进入不会重复扣药或改死讯', () {
      final g = GameState.initial(_counts());
      g.cur
        ..wolfDone = true
        ..wolfTarget = 9
        ..witchDone = true
        ..witchSave = true;
      final first = resolveDawn(g, _players());
      final second = resolveDawn(g, _players());
      expect(first.newlyResolved, isTrue);
      expect(second.newlyResolved, isFalse);
      expect(second.deaths, first.deaths);
      expect(second.deaths, isEmpty);
      expect(g.antidote, isFalse);
      expect(g.history.length, 1);
    });

    test('未行动的动作步骤在下一步前记为明确空过', () {
      final g = GameState.initial(_counts());
      final steps = buildFlowSteps(_counts(), g, _players());
      final guardOpen = steps.firstWhere((s) => s.key == 'open:guard');
      flowCompleteStepIfNeeded(g, guardOpen);
      expect(g.cur.guardDone, isTrue);
      expect(g.cur.guardTarget, isNull);

      final wcOpen = steps.firstWhere((s) => s.key == 'open:wolf_child');
      flowCompleteStepIfNeeded(g, wcOpen);
      expect(g.wolfChildDecidedRound, 1);
      expect(g.cur.wolfChildDone, isTrue);
    });
  });

  group('预言家与狼孩子', () {
    test('预言家查验狼人与好人，狼孩子变狼后显示狼人', () {
      final g = GameState.initial(_counts());
      expect(seerResultFor(g, _players(), 1), 'wolf');
      expect(seerResultFor(g, _players(), 8), 'good');
      expect(seerResultFor(g, _players(), 9), 'good');

      g.wolfChildModel = 9;
      g.cur.wolfTarget = 9;
      g.wolfChildTurned = false;
      final out = resolveDawn(g, _players());
      expect(out.deaths, [9]);
      expect(g.wolfChildTurned, isTrue);
      expect(out.notes.any((n) => n.contains('狼孩子榜样 9 号出局')), isTrue);
      expect(seerResultFor(g, _players(), 8), 'wolf');
      expect(flowIsWolfNow(g, _players()[7]), isTrue);
    });

    test('狼孩子加入狼队后不再单独睁眼，狼队步骤仍在', () {
      final g = GameState.initial(_counts());
      g.wolfChildTurned = true;
      final onlyChildAndGood = _players().where((p) => p.role != 'werewolf').toList();
      final texts = buildFlowSteps(_counts(), g, onlyChildAndGood).map((s) => s.text).toList();
      expect(texts.contains('狼人请睁眼'), isTrue);
      expect(texts.contains('狼孩子请睁眼'), isFalse);
    });
  });

  group('骑士决斗与状态持久化', () {
    test('骑士决斗狼人则狼人出局，决斗好人则骑士出局', () {
      final g = GameState.initial(_counts());
      g.cur.wolfTarget = null;
      resolveDawn(g, _players());
      final win = knightDuel(g, _players(), 1);
      expect(win, isNotNull);
      expect(win!.result, 'win');
      expect(win.deaths, [1]);
      expect(g.day.knightDone, isTrue);
      expect(g.day.knightTarget, 1);
      expect(g.history.first['duel'], isNotNull);

      final g2 = GameState.initial(_counts());
      resolveDawn(g2, _players());
      final lose = knightDuel(g2, _players(), 9);
      expect(lose, isNotNull);
      expect(lose!.result, 'lose');
      expect(lose.deaths, [7]);
    });

    test('骑士不能决斗自己，狼孩子榜样被决斗出局也会变狼', () {
      final g = GameState.initial(_counts());
      g.wolfChildModel = 1; // 榜样是1号狼人
      g.wolfChildTurned = false;
      resolveDawn(g, _players());
      expect(knightDuel(g, _players(), 7), isNull);
      final out = knightDuel(g, _players(), 1);
      expect(out, isNotNull);
      expect(out!.deaths, [1]);
      expect(g.wolfChildTurned, isTrue);
    });

    test('GameState JSON 往返与 GodRoom 解析保持记录', () {
      final g = GameState.initial(_counts());
      g.rules
        ..order = 'wolf_first'
        ..sameGuardSaveDies = true;
      g.cur
        ..guardDone = true
        ..guardTarget = 3
        ..wolfDone = true
        ..wolfTarget = 9
        ..seerDone = true
        ..seerTarget = 1
        ..seerResult = 'wolf';
      g.checks.add({'round': 1, 'seat': 1, 'result': 'wolf'});
      resolveDawn(g, _players());

      final restored = GameState.fromJson(g.toJson(), _counts());
      expect(restored.template, g.template);
      expect(restored.rules.order, 'wolf_first');
      expect(restored.rules.sameGuardSaveDies, isTrue);
      expect(restored.cur.guardTarget, 3);
      expect(restored.cur.seerResult, 'wolf');
      expect(restored.checks.single['seat'], 1);
      expect(restored.dawn.deaths, [9]);
      expect(restored.history.length, 1);

      final room = GodRoom.fromJson({
        'roomId': 'AB3D',
        'status': 'playing',
        'round': 1,
        'line': '昨晚 9 号倒牌',
        'board': {
          'roles': ['werewolf', 'villager'],
          'counts': {'werewolf': 1, 'villager': 1},
        },
        'game': g.toJson(),
        'players': [
          {'seat': 1, 'name': '甲', 'role': 'werewolf', 'alive': true},
          {'seat': 2, 'name': '乙', 'role': 'villager', 'alive': true},
        ],
      });
      expect(room.game, isNotNull);
      expect(room.game!.dawn.deaths, [9]);
    });

    test('动作步骤未选目标/空过时不允许下一步，结算后不可回退', () {
      final g = GameState.initial(_counts());
      final steps = buildFlowSteps(_counts(), g, _players());
      final guardStep = steps.firstWhere((s) => s.action == 'guard');
      expect(flowStepResolved(g, guardStep, _players()), isFalse);
      g.cur.guardDone = true;
      g.cur.guardTarget = null;
      expect(flowStepResolved(g, guardStep, _players()), isTrue);
      g.cur.guardDone = false;
      expect(flowStepResolved(g, steps.firstWhere((s) => s.action == 'seer'), _players()), isFalse);
      g.cur.wolfDone = true;
      g.cur.wolfTarget = 3;
      expect(flowStepResolved(g, steps.firstWhere((s) => s.action == 'wolf'), _players()), isTrue);
      final deadKnight = [
        for (final p in _players()) FlowPlayer(seat: p.seat, role: p.role, alive: p.role != 'knight'),
      ];
      const knightStep = CueStep(key: 'knight', text: '', phase: 'day', action: 'knight');
      expect(flowStepResolved(g, knightStep, deadKnight), isTrue);
      expect(flowStepResolved(g, knightStep, _players()), isFalse);
      resolveDawn(g, _players());
      expect(g.nightLocked, isTrue);
      expect(flowStepResolved(g, steps.firstWhere((s) => s.action == 'seer'), _players()), isTrue);
    });

    test('20 人自动板子能构建完整流程且不出错', () {
      final roles = autoRoles(20);
      final counts = countsOf(roles);
      final players = <FlowPlayer>[
        for (var i = 0; i < roles.length; i++) FlowPlayer(seat: i + 1, role: roles[i]),
      ];
      final g = GameState.initial(counts);
      final steps = buildFlowSteps(counts, g, players);
      expect(steps.first.text, '天黑请闭眼');
      expect(steps.last.text, '请投票');
      expect(steps.any((s) => s.action == 'guard'), isTrue);
      expect(steps.any((s) => s.action == 'seer'), isTrue);
      expect(steps.any((s) => s.action == 'witch'), isTrue);
    });

    test('天亮结果不再作为独立步骤，历史节点汇总每晚行动与骑士决斗', () {
      final g = GameState.initial(_counts());
      final steps = buildFlowSteps(_counts(), g, _players());
      expect(steps.any((s) => s.key == 'dawn_report'), isFalse);
      expect(steps.where((s) => s.key == 'day_break').length, 1);
      expect(steps.indexWhere((s) => s.key == 'day_break') + 1,
          steps.indexWhere((s) => s.key == 'speak'));

      g.cur
        ..guardDone = true
        ..guardTarget = 5
        ..wolfDone = true
        ..wolfTarget = 6
        ..wolfChildDone = true
        ..seerDone = true
        ..seerTarget = 3
        ..seerResult = 'wolf'
        ..witchDone = true
        ..witchSave = true;
      g.wolfChildModel = 8;
      g.wolfChildDecidedRound = 1;
      g.checks.add({'round': 1, 'seat': 3, 'result': 'wolf'});
      resolveDawn(g, _players());
      var nodes = historyNodes(g, _players());
      expect(nodes.any((n) => n.role == 'guard' && n.value == '守护 5 号'), isTrue);
      expect(nodes.any((n) => n.role == 'wolf' && n.value == '袭击 6 号'), isTrue);
      expect(nodes.any((n) => n.role == 'wolf_child' && n.value == '榜样 8 号'), isTrue);
      expect(nodes.any((n) => n.role == 'seer' && n.value == '查验 3 号 · 狼人'), isTrue);
      expect(nodes.any((n) => n.role == 'witch' && n.value == '解药救 6 号'), isTrue);
      final dawn = nodes.firstWhere((n) => n.phase == 'dawn');
      expect(dawn.value, g.dawn.text);

      g.day.knightDone = true;
      g.day.knightTarget = 2;
      g.day.knightResult = 'win';
      g.day.round = 1;
      g.history.last['duel'] = {'target': 2, 'result': 'win'};
      nodes = historyNodes(g, _players());
      expect(nodes.any((n) => n.role == 'knight' && n.value == '决斗 2 号 · 对方出局'), isTrue);
    });
  });
}