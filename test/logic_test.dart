import 'package:flutter_test/flutter_test.dart';

import 'package:werewolf_flutter/data/nicknames.dart';
import 'package:werewolf_flutter/models/role.dart';

void main() {
  group('板子规则', () {
    test('2-20 人自动板子都合法且人数匹配', () {
      for (var n = kMinPlayers; n <= kMaxPlayers; n++) {
        final roles = autoRoles(n);
        final check = checkBoard(roles, n);
        expect(check.ok, isTrue, reason: 'n=$n: ${check.reason}');
        expect(check.roles.length, n);
      }
    });

    test('预设板子内容与网页版一致', () {
      expect(autoRoles(6), ['werewolf', 'werewolf', 'seer', 'witch', 'villager', 'villager']);
      expect(autoRoles(12).where((r) => r == 'werewolf').length, 4);
      expect(autoRoles(12).contains('guard'), isTrue);
      expect(autoRoles(4).contains('guard'), isFalse);
      expect(autoRoles(20).where((r) => r == 'werewolf').length, 6);
      expect(autoRoles(20).where((r) => r == 'villager').length, 10);
      expect(autoRoles(20).contains('guard'), isTrue);
    });

    test('手动板子必须总人数匹配、至少一狼且不能全狼', () {
      expect(manualToRoles({'werewolf': 1, 'seer': 1, 'villager': 2}, 4), ['werewolf', 'seer', 'villager', 'villager']);
      expect(manualToRoles({'werewolf': 1, 'villager': 1}, 4), isNull);

      final noWolf = checkBoard(['seer', 'villager'], 2);
      expect(noWolf.ok, isFalse);
      expect(noWolf.reason, '至少需要 1 名狼人阵营');

      final allWolf = checkBoard(['werewolf', 'white_wolf_king'], 2);
      expect(allWolf.ok, isFalse);
      expect(allWolf.reason, '不能全是狼人，至少留 1 名好人');
    });

    test('夜晚步骤只包含板子里存在的角色', () {
      final six = buildSteps(countsOf(autoRoles(6)));
      final texts = six.map((s) => s.text).toList();
      expect(texts, ['天黑请闭眼', '狼人请睁眼', '狼人请闭眼', '预言家请睁眼', '预言家请闭眼', '女巫请睁眼', '女巫请闭眼', '天亮了', '请发言', '请投票']);
      expect(texts.contains('守卫请睁眼'), isFalse);

      final ten = buildSteps(countsOf(autoRoles(10)));
      expect(ten.any((s) => s.text == '守卫请睁眼'), isTrue);
    });

    test('白狼王参与狼人睁眼时合并显示', () {
      final steps = buildSteps({'white_wolf_king': 1, 'seer': 1, 'villager': 1});
      expect(steps.any((s) => s.text == '狼人 / 白狼王请睁眼'), isTrue);
    });

    test('狼孩子首夜步骤与骑士决斗步骤按板子出现', () {
      final steps = buildSteps({'werewolf': 1, 'wolf_child': 1, 'knight': 1, 'villager': 1});
      final texts = steps.map((s) => s.text).toList();
      expect(texts, containsAll(['狼孩子请睁眼', '狼孩子请闭眼', '骑士可发动决斗']));
      expect(texts.indexOf('狼孩子请睁眼'), greaterThan(texts.indexOf('狼人请闭眼')));
      expect(texts.indexOf('狼孩子请睁眼'), lessThan(texts.indexOf('天亮了')));
      expect(texts.indexOf('骑士可发动决斗'), greaterThan(texts.indexOf('请发言')));
      expect(texts.indexOf('骑士可发动决斗'), lessThan(texts.indexOf('请投票')));

      final noKnight = buildSteps({'werewolf': 1, 'villager': 1}).map((s) => s.text).toList();
      expect(noKnight.contains('骑士可发动决斗'), isFalse);
      expect(noKnight.contains('狼孩子请睁眼'), isFalse);
      expect(kRoles['knight']!.team, 'good');
      expect(kRoles['wolf_child']!.team, 'good');
    });
  });

  test('随机昵称池与网页版一致（259 个且不重复）', () {
    expect(kNicknames.length, 259);
    expect(kNicknames.toSet().length, 259);
    expect(kNicknames, containsAll(['暴富', '顶刊Accepted', '签证拿下', '上上签', '我不会撒谎', '不要贴脸', '狼王']));
  });
}