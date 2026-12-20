/// 与网页版共用的中转服务配置。
const String kApiBase = 'https://werewolf-relay-xskskkyfad.cn-hangzhou.fcapp.run';
const String kSiteBase = 'https://jingw-ui.github.io/Games/werewolf/';

const int kPollMs = 1200;
const int kCardFrontMs = 3000;
const double kNightVol = 0.22;
const double kDayVol = 0.22;

String playerUrlFor(String roomId) => '${kSiteBase}play.html?room=$roomId';

String normRoom(String value) {
  final s = value.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
  return s.length > 4 ? s.substring(0, 4) : s;
}