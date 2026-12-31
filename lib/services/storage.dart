import 'package:shared_preferences/shared_preferences.dart';

class HostSession {
  const HostSession({required this.roomId, required this.godToken});
  final String roomId;
  final String godToken;
}

class PlayerSession {
  const PlayerSession({required this.token, required this.name, required this.seat});
  final String token;
  final String name;
  final int seat;
}

class WwStorage {
  static const _hostKey = 'ww_host_v1';
  static const _playerLastRoomKey = 'ww_player_last_room';
  static const _autoNarrKey = 'ww_auto_narr';

  static String _playerKey(String roomId) => 'ww_player_v1_$roomId';

  static Future<HostSession?> loadHost() async {
    final prefs = await SharedPreferences.getInstance();
    final roomId = prefs.getString('${_hostKey}_room');
    final token = prefs.getString('${_hostKey}_token');
    if (roomId == null || roomId.isEmpty || token == null || token.isEmpty) return null;
    return HostSession(roomId: roomId, godToken: token);
  }

  static Future<void> saveHost(HostSession s) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('${_hostKey}_room', s.roomId);
    await prefs.setString('${_hostKey}_token', s.godToken);
  }

  static Future<void> clearHost() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('${_hostKey}_room');
    await prefs.remove('${_hostKey}_token');
  }

  /// 自动播报开关（默认关闭，由上帝手动点击「播报」）
  static Future<bool> loadAutoNarrate() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_autoNarrKey) == '1';
    } catch (_) {
      return false;
    }
  }

  static Future<void> saveAutoNarrate(bool on) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_autoNarrKey, on ? '1' : '0');
    } catch (_) {}
  }

  static Future<String?> loadLastPlayerRoom() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_playerLastRoomKey);
  }

  static Future<void> saveLastPlayerRoom(String roomId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_playerLastRoomKey, roomId);
  }

  static Future<PlayerSession?> loadPlayer(String roomId) async {
    final prefs = await SharedPreferences.getInstance();
    final key = _playerKey(roomId);
    final token = prefs.getString('${key}_token');
    if (token == null || token.isEmpty) return null;
    return PlayerSession(
      token: token,
      name: prefs.getString('${key}_name') ?? '',
      seat: prefs.getInt('${key}_seat') ?? 0,
    );
  }

  static Future<void> savePlayer(String roomId, PlayerSession s) async {
    final prefs = await SharedPreferences.getInstance();
    final key = _playerKey(roomId);
    await prefs.setString('${key}_token', s.token);
    await prefs.setString('${key}_name', s.name);
    await prefs.setInt('${key}_seat', s.seat);
    await prefs.setString(_playerLastRoomKey, roomId);
  }

  static Future<void> clearPlayer(String roomId) async {
    final prefs = await SharedPreferences.getInstance();
    final key = _playerKey(roomId);
    await prefs.remove('${key}_token');
    await prefs.remove('${key}_name');
    await prefs.remove('${key}_seat');
  }
}