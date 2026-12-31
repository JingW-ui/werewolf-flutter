import 'game_flow.dart';

int asInt(dynamic v, [int fallback = 0]) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse('${v ?? ''}') ?? fallback;
}

int? asNullableInt(dynamic v) {
  if (v == null) return null;
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse('$v');
}

bool asBool(dynamic v, [bool fallback = false]) {
  if (v is bool) return v;
  if (v is num) return v != 0;
  final s = '${v ?? ''}'.toLowerCase();
  if (s == 'true' || s == '1') return true;
  if (s == 'false' || s == '0') return false;
  return fallback;
}

String asStr(dynamic v, [String fallback = '']) => v == null ? fallback : '$v';

class PlayerRec {
  PlayerRec({
    required this.seat,
    required this.name,
    this.role,
    this.alive = true,
    this.joinedAt = 0,
    this.isBot = false,
  });

  final int seat;
  final String name;
  final String? role;
  bool alive;
  final int joinedAt;
  final bool isBot;

  factory PlayerRec.fromJson(Map<String, dynamic> j) => PlayerRec(
        seat: asInt(j['seat']),
        name: asStr(j['name']),
        role: j['role'] == null ? null : asStr(j['role']),
        alive: asBool(j['alive'], true),
        joinedAt: asInt(j['joinedAt']),
        isBot: asBool(j['isBot']),
      );
}

class BoardData {
  BoardData({required this.roles, required this.counts});

  final List<String> roles;
  final Map<String, int> counts;

  factory BoardData.fromJson(Map<String, dynamic> j) {
    final roles = (j['roles'] as List? ?? const []).map((e) => '$e').toList();
    final rawCounts = j['counts'];
    final counts = <String, int>{};
    if (rawCounts is Map) {
      rawCounts.forEach((k, v) => counts['$k'] = asInt(v));
    }
    return BoardData(roles: roles, counts: counts);
  }
}

class RoomSettings {
  RoomSettings({this.manual, this.minimal, this.flow});

  /// null 表示自动板子；非 null 表示手动计数。
  Map<String, int>? manual;

  /// 精简模式：上帝端只发牌、夜晚提词和快速下一把，不记牌、不留历史。
  bool? minimal;

  /// 持久化的流程规则（夜晚顺序 / 女巫自救 / 同守同救）。
  Map<String, dynamic>? flow;

  factory RoomSettings.fromJson(dynamic raw) {
    if (raw is! Map) return RoomSettings();
    final m = raw['manual'];
    Map<String, int>? manual;
    if (m is Map) {
      manual = <String, int>{};
      m.forEach((k, v) => manual!['$k'] = asInt(v));
    }
    final flowRaw = raw['flow'];
    final flow = flowRaw is Map ? Map<String, dynamic>.from(flowRaw) : null;
    return RoomSettings(
      manual: manual,
      minimal: raw['minimal'] is bool ? raw['minimal'] as bool : null,
      flow: flow,
    );
  }
}

class ShuffleCheer {
  const ShuffleCheer({required this.id, required this.seat, required this.name, required this.at});

  final int id;
  final int seat;
  final String name;
  final int at;

  factory ShuffleCheer.fromJson(Map<String, dynamic> j) => ShuffleCheer(
        id: asInt(j['id']),
        seat: asInt(j['seat']),
        name: asStr(j['name']),
        at: asInt(j['at']),
      );
}

class GodRoom {
  GodRoom({
    required this.roomId,
    required this.hostName,
    required this.status,
    required this.round,
    required this.phase,
    required this.line,
    required this.winner,
    required this.maxPlayers,
    required this.locked,
    required this.settings,
    required this.board,
    required this.playedAt,
    required this.createdAt,
    required this.updatedAt,
    required this.players,
    this.game,
    this.shuffleCheer,
  });

  String roomId;
  String hostName;
  String status; // lobby | playing | finished
  int round;
  String phase; // lobby | night | day | over
  String line;
  String? winner; // null | wolf | good
  int maxPlayers;
  bool locked;
  RoomSettings settings;
  BoardData? board;
  GameState? game;
  ShuffleCheer? shuffleCheer;
  int? playedAt;
  int createdAt;
  int updatedAt;
  List<PlayerRec> players;

  bool get isLobby => status == 'lobby';
  bool get isFinished => status == 'finished';
  bool get isPlaying => status == 'playing';

  factory GodRoom.fromJson(Map<String, dynamic> j) {
    final players = (j['players'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => PlayerRec.fromJson(Map<String, dynamic>.from(e)))
        .toList()
      ..sort((a, b) => a.seat.compareTo(b.seat));
    final board = j['board'];
    final counts = board is Map ? BoardData.fromJson(Map<String, dynamic>.from(board)).counts : const <String, int>{};
    return GodRoom(
      roomId: asStr(j['roomId']),
      hostName: asStr(j['hostName'], '上帝'),
      status: asStr(j['status'], 'lobby'),
      round: asInt(j['round']),
      phase: asStr(j['phase'], 'lobby'),
      line: asStr(j['line']),
      winner: j['winner'] == null ? null : asStr(j['winner']),
      maxPlayers: asInt(j['maxPlayers'], 20),
      locked: asBool(j['locked']),
      settings: RoomSettings.fromJson(j['settings']),
      board: board is Map ? BoardData.fromJson(Map<String, dynamic>.from(board)) : null,
      game: j['game'] is Map ? GameState.fromJson(j['game'], counts) : null,
      shuffleCheer: j['shuffleCheer'] is Map ? ShuffleCheer.fromJson(Map<String, dynamic>.from(j['shuffleCheer'])) : null,
      playedAt: asNullableInt(j['playedAt']),
      createdAt: asInt(j['createdAt']),
      updatedAt: asInt(j['updatedAt']),
      players: players,
    );
  }
}

class PublicPlayer {
  PublicPlayer({required this.seat, required this.name, required this.alive, this.isBot = false});

  final int seat;
  final String name;
  final bool alive;
  final bool isBot;

  factory PublicPlayer.fromJson(Map<String, dynamic> j) => PublicPlayer(
        seat: asInt(j['seat']),
        name: asStr(j['name']),
        alive: asBool(j['alive'], true),
        isBot: asBool(j['isBot']),
      );
}

class PlayerRoom {
  PlayerRoom({
    required this.roomId,
    required this.status,
    required this.round,
    required this.phase,
    required this.line,
    required this.winner,
    required this.seat,
    required this.name,
    required this.myRole,
    required this.alive,
    required this.playerCount,
    required this.maxPlayers,
    required this.locked,
    required this.players,
    required this.playedAt,
    required this.updatedAt,
  });

  final String roomId;
  final String status;
  final int round;
  final String phase;
  final String line;
  final String? winner;
  final int seat;
  final String name;
  final String? myRole;
  final bool alive;
  final int playerCount;
  final int maxPlayers;
  final bool locked;
  final List<PublicPlayer> players;
  final int? playedAt;
  final int updatedAt;

  factory PlayerRoom.fromJson(Map<String, dynamic> j) {
    final players = (j['players'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => PublicPlayer.fromJson(Map<String, dynamic>.from(e)))
        .toList()
      ..sort((a, b) => a.seat.compareTo(b.seat));
    return PlayerRoom(
      roomId: asStr(j['roomId']),
      status: asStr(j['status'], 'lobby'),
      round: asInt(j['round']),
      phase: asStr(j['phase'], 'lobby'),
      line: asStr(j['line']),
      winner: j['winner'] == null ? null : asStr(j['winner']),
      seat: asInt(j['seat']),
      name: asStr(j['name']),
      myRole: j['myRole'] == null ? null : asStr(j['myRole']),
      alive: asBool(j['alive'], true),
      playerCount: asInt(j['playerCount']),
      maxPlayers: asInt(j['maxPlayers'], 20),
      locked: asBool(j['locked']),
      players: players,
      playedAt: asNullableInt(j['playedAt']),
      updatedAt: asInt(j['updatedAt']),
    );
  }
}