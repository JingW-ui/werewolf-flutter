import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config.dart';

/// 阿里云 FC 中转接口封装，与网页版 js/api.js 协议一致。
class WwApi {
  const WwApi();

  Future<Map<String, dynamic>> _post(String path, Map<String, dynamic> body, {int timeoutMs = 9000}) async {
    try {
      final resp = await http
          .post(
            Uri.parse('$kApiBase$path'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode(body),
          )
          .timeout(Duration(milliseconds: timeoutMs));
      dynamic decoded;
      try {
        decoded = jsonDecode(resp.body);
      } catch (_) {
        return {'ok': false, 'error': 'bad_response', 'status': resp.statusCode};
      }
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
      return {'ok': false, 'error': 'bad_response', 'status': resp.statusCode};
    } on TimeoutException {
      return {'ok': false, 'error': 'timeout'};
    } catch (e) {
      return {'ok': false, 'error': 'network', 'message': '$e'};
    }
  }

  Future<Map<String, dynamic>> create(String hostName, {String room = ''}) {
    final body = <String, dynamic>{'hostName': hostName};
    if (room.isNotEmpty) body['room'] = room;
    return _post('/api/create', body);
  }

  Future<Map<String, dynamic>> join(String room, String name, {String token = ''}) {
    return _post('/api/join', {'room': room, 'name': name, 'token': token});
  }

  Future<Map<String, dynamic>> state(String room, String token, {int? v}) {
    return _post('/api/state', {
      'room': room,
      'token': token,
      'v': ?v,
    });
  }

  Future<Map<String, dynamic>> action(
    String room,
    String token,
    String action, [
    Map<String, dynamic> extra = const {},
  ]) {
    return _post('/api/action', {
      'room': room,
      'token': token,
      'action': action,
      ...extra,
    });
  }
}

bool isTransientError(Map<String, dynamic>? j) {
  final e = j?['error'];
  return e == 'network' || e == 'timeout' || e == 'bad_response';
}

String errorText(Map<String, dynamic>? j, {Map<String, String> extra = const {}}) {
  final code = j?['error'] == null ? '' : '${j!['error']}';
  if (code.isEmpty) return '未知错误';
  if (extra.containsKey(code)) return extra[code]!;
  const common = {
    'forbidden': '无权限（房间凭证失效）',
    'room_not_found': '房间不存在或已过期',
    'room_expired': '房间已过期',
    'not_lobby': '现在不在大厅阶段',
    'not_playing': '现在不在游戏阶段',
    'no_such_player': '没有这个座位',
    'roles_count_mismatch': '角色数 ≠ 玩家数',
    'unknown_role': '有未知角色',
    'bad_roles': '角色配置不对',
    'not_enough_players': '人数不足',
    'bad_max_players': '人数上限不合法',
    'max_players_too_small': '存在超出新上限的玩家',
    'bad_winner': '胜负参数不对',
    'bad_room_code': '房间号需为 4 位数字（首位不能为 0）',
    'room_exists': '这个房间号正在使用，换一个试试',
    'create_failed': '暂时没有可用房间号，请稍后再试',
    'name_taken': '昵称已被占用',
    'network': '网络不通，请检查网络',
    'timeout': '请求超时',
    'bad_response': '服务返回异常',
    'internal_error': '服务暂时不可用',
  };
  final text = common[code];
  if (text != null) return text;
  final msg = j?['message'];
  return msg == null || '$msg'.isEmpty ? code : '$code：$msg';
}