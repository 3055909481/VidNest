// VidNest 服务端 API 客户端（仅认证 + 跨设备配置同步 + 可选云端媒体库；媒体由客户端直连）
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'models.dart';

class ApiException implements Exception {
  final int status;
  final String message;
  const ApiException(this.status, this.message);
  @override
  String toString() => 'HTTP $status: $message';
}

class TokenResponse {
  final AuthTokens tokens;
  final AuthUser user;
  const TokenResponse(this.tokens, this.user);
}

/// 电视/大屏扫码配对：设备码挑战（RFC 8628 风格）
class DeviceCodeChallenge {
  final String deviceCode;
  final String userCode;
  final String verificationUri;
  final String verificationUriComplete;
  final int expiresIn;
  final int interval;
  const DeviceCodeChallenge({
    required this.deviceCode,
    required this.userCode,
    required this.verificationUri,
    required this.verificationUriComplete,
    required this.expiresIn,
    required this.interval,
  });
}

class VidNestApi {
  String baseUrl;
  AuthTokens? tokens;
  final http.Client _client;
  /// 最近一次 refresh() 是否属于「服务端明确拒绝刷新令牌」（400/401/403）而非网络/超时故障
  bool _lastRefreshHardFailed = false;
  /// 任意请求触发静默刷新并换得新令牌时回调（由 AppState 接管立即写回本地，防止 refresh token 轮换后丢失）
  void Function(AuthTokens tokens)? onTokensRefreshed;

  VidNestApi({this.baseUrl = 'http://127.0.0.1:8080', http.Client? client}) : _client = client ?? http.Client();

  Uri _uri(String path, [Map<String, String>? query]) {
    final base = baseUrl.replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse('$base$path');
    return query == null ? uri : uri.replace(queryParameters: {...uri.queryParameters, ...query});
  }

  Map<String, String> _headers({bool json = true, bool auth = true}) => {
        if (json) 'Content-Type': 'application/json',
        'Accept': 'application/json',
        if (auth && tokens != null && tokens!.access.isNotEmpty) 'Authorization': 'Bearer ${tokens!.access}',
      };

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Object? body,
    bool auth = true,
    bool retry = true,
  }) async {
    final uri = _uri(path);
    final headers = _headers(auth: auth);
    final payload = body == null ? null : jsonEncode(body);
    Future<http.Response> pending;
    switch (method) {
      case 'GET':
        pending = _client.get(uri, headers: headers);
        break;
      case 'PUT':
        pending = _client.put(uri, headers: headers, body: payload ?? '{}');
        break;
      case 'DELETE':
        pending = _client.delete(uri, headers: headers);
        break;
      default:
        pending = _client.post(uri, headers: headers, body: payload ?? '{}');
    }
    // 所有 API 请求设置超时：防止电视刚开机 Wi-Fi 未就绪或服务端挂起时启动/登出无限等待
    final res = await pending.timeout(const Duration(seconds: 10));
    if (res.statusCode == 401 && retry && auth && tokens != null && !path.startsWith('/auth/')) {
      if (await refresh()) {
        return _request(method, path, body: body, auth: auth, retry: false);
      }
      // 只有刷新令牌被服务端明确拒绝才清空内存令牌；网络超时/5xx 等临时故障保留令牌供重试
      if (_lastRefreshHardFailed) tokens = null;
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      final text = _snippet(res.body);
      throw ApiException(res.statusCode, text.isEmpty ? '请求失败' : text);
    }
    if (res.body.isEmpty) return <String, dynamic>{};
    final decoded = jsonDecode(utf8.decode(res.bodyBytes));
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
    return <String, dynamic>{'data': decoded};
  }

  String _snippet(String body) {
    final text = body.trim();
    if (text.isEmpty) return '';
    try {
      final j = jsonDecode(text);
      if (j is Map) {
        final msg = j['message'] ?? j['error'];
        if (msg != null) return '$msg';
      }
    } catch (_) {}
    return text.length > 160 ? text.substring(0, 160) : text;
  }

  /// 健康检查：登录页 / 设置页的「测试连接」
  Future<({bool ok, String detail})> health({String? overrideBase}) async {
    final base = (overrideBase == null || overrideBase.isEmpty) ? baseUrl : overrideBase;
    try {
      final uri = Uri.parse('${base.replaceAll(RegExp(r'/+$'), '')}/api/health');
      final res = await _client.get(uri).timeout(const Duration(seconds: 6));
      if (res.statusCode == 200) {
        final j = jsonDecode(res.body);
        if (j is Map && j['service'] == 'vidnest') return (ok: true, detail: '服务端已就绪');
      }
      return (ok: false, detail: 'HTTP ${res.statusCode}：不是 VidNest 服务端');
    } on TimeoutException {
      return (ok: false, detail: '连接超时（6 秒）');
    } catch (_) {
      return (ok: false, detail: '无法连接（容器未启动 / 地址端口不对 / 被防火墙拦截）');
    }
  }

  Future<TokenResponse> _auth(String action, String username, String password, String deviceId) async {
    final data = await _request('POST', '/api/auth/$action', auth: false, body: {
      'username': username,
      'password': password,
      'device_id': deviceId,
    });
    final t = AuthTokens(access: str(data['access_token']), refresh: str(data['refresh_token']));
    if (t.access.isEmpty) throw const ApiException(500, '服务端未返回登录令牌');
    tokens = t;
    final u = data['user'];
    final user = u is Map ? AuthUser.fromJson(Map<String, dynamic>.from(u)) : const AuthUser(id: '', username: '', role: 'member');
    return TokenResponse(t, user);
  }

  Future<TokenResponse> login(String username, String password, String deviceId) =>
      _auth('login', username, password, deviceId);

  Future<TokenResponse> register(String username, String password, String deviceId) =>
      _auth('register', username, password, deviceId);

  // ---------- 电视/大屏扫码配对（设备码流程） ----------
  /// 电视端发起配对：返回屏显短码与二维码链接（verificationUriComplete）
  Future<DeviceCodeChallenge> requestDeviceCode({
    String deviceName = 'VidNest 设备',
    String platform = 'unknown',
    String deviceId = '',
  }) async {
    final data = await _request('POST', '/api/auth/device/code', auth: false, retry: false, body: {
      'device_name': deviceName,
      'platform': platform,
      'device_id': deviceId,
    });
    final challenge = DeviceCodeChallenge(
      deviceCode: str(data['device_code']),
      userCode: str(data['user_code']),
      verificationUri: str(data['verification_uri']),
      verificationUriComplete: str(data['verification_uri_complete']),
      expiresIn: asInt(data['expires_in'], 300),
      interval: asInt(data['interval'], 2).clamp(1, 30),
    );
    if (challenge.deviceCode.isEmpty || challenge.userCode.isEmpty) {
      throw const ApiException(500, '服务端未返回配对码');
    }
    return challenge;
  }

  /// 电视端轮询：待授权返回 null；已授权返回令牌；过期/拒绝/失效抛 ApiException
  Future<TokenResponse?> pollDeviceToken(String deviceCode) async {
    try {
      final data = await _request(
        'GET',
        '/api/auth/device/token?device_code=${Uri.encodeQueryComponent(deviceCode)}',
        auth: false,
        retry: false,
      );
      final t = AuthTokens(access: str(data['access_token']), refresh: str(data['refresh_token']));
      if (t.access.isEmpty) throw const ApiException(500, '服务端未返回登录令牌');
      final u = data['user'];
      final user = u is Map
          ? AuthUser.fromJson(Map<String, dynamic>.from(u))
          : const AuthUser(id: '', username: '', role: 'member');
      return TokenResponse(t, user);
    } on ApiException catch (e) {
      if (e.message.contains('authorization_pending')) return null;
      rethrow;
    }
  }

  /// 手机端批准/拒绝电视配对（需已登录）
  Future<Map<String, dynamic>> approveDeviceCode(String userCode, {bool deny = false}) {
    return _request('POST', '/api/auth/device/approve', body: {'user_code': userCode, 'deny': deny});
  }

  /// 配对确认页展示设备信息（需已登录）
  Future<Map<String, dynamic>> inspectDeviceCode(String userCode) {
    return _request('GET', '/api/auth/device/inspect?user_code=${Uri.encodeQueryComponent(userCode)}');
  }

  Future<AuthUser> me() async {
    final data = await _request('GET', '/api/auth/me');
    return AuthUser.fromJson(data);
  }

  Future<void> logout({bool all = false}) async {
    try {
      await _request('POST', '/api/auth/logout${all ? '?all=true' : ''}', body: const {});
    } catch (_) {}
    tokens = null;
  }

  Future<bool> refresh() async {
    final rt = tokens?.refresh ?? '';
    if (rt.isEmpty) {
      _lastRefreshHardFailed = false;
      return false;
    }
    _lastRefreshHardFailed = false;
    try {
      final data = await _request('POST', '/api/auth/refresh', auth: false, body: {'refresh_token': rt})
          .timeout(const Duration(seconds: 10));
      final t = AuthTokens(access: str(data['access_token']), refresh: str(data['refresh_token']));
      if (t.access.isEmpty) {
        _lastRefreshHardFailed = true;
        return false;
      }
      tokens = t;
      onTokensRefreshed?.call(t);
      return true;
    } on ApiException catch (e) {
      _lastRefreshHardFailed = e.status == 400 || e.status == 401 || e.status == 403;
      return false;
    } catch (_) {
      // TimeoutException / SocketException / ClientException 等临时网络问题：绝不视为令牌失效
      _lastRefreshHardFailed = false;
      return false;
    }
  }

  // ---------- 跨设备配置同步 ----------
  Future<List<Map<String, dynamic>>> listConfigs() async {
    final data = await _request('GET', '/api/config');
    final items = data['items'];
    if (items is! List) return const [];
    return items.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<Map<String, dynamic>> putConfig(
    String key, {
    required Map<String, dynamic> payload,
    int version = 0,
    bool syncEnabled = true,
    String deviceId = '',
  }) {
    return _request('PUT', '/api/config/${Uri.encodeComponent(key)}', body: {
      'payload': payload,
      'version': version,
      'sync_enabled': syncEnabled,
      'device_id': deviceId,
    });
  }

  // ---------- 播放进度与媒体令牌（可选，仅登录后使用云端媒体库时） ----------
  Future<String> mediaToken(String itemId, String scope) async {
    final data = await _request('POST', '/api/media/token', body: {'item_id': itemId, 'scope': scope});
    return str(data['token']);
  }

  Future<String> directStreamUrl(String itemId) async {
    final mt = await mediaToken(itemId, 'direct');
    final base = baseUrl.replaceAll(RegExp(r'/+$'), '');
    return '$base/api/stream/$itemId/direct?mt=${Uri.encodeQueryComponent(mt)}';
  }

  Future<PlaybackStateInfo> state(String itemId) async {
    final data = await _request('GET', '/api/playback/$itemId/state');
    return PlaybackStateInfo.fromJson(data);
  }

  Future<PlaybackStateInfo> saveState(
    String itemId, {
    required int positionMs,
    required int durationMs,
    required int version,
    String deviceId = '',
  }) async {
    final data = await _request('PUT', '/api/playback/$itemId/state', body: {
      'position_ms': positionMs,
      'duration_ms': durationMs,
      'version': version,
      'device_id': deviceId,
    });
    return PlaybackStateInfo.fromJson(data);
  }

  Future<void> registerDevice(String id, String name, String platform) async {
    await _request('POST', '/api/sync/devices', body: {'id': id, 'name': name, 'platform': platform});
  }
}

class PlaybackStateInfo {
  final int positionMs;
  final int durationMs;
  final bool played;
  final bool favorite;
  final int version;
  const PlaybackStateInfo({
    this.positionMs = 0,
    this.durationMs = 0,
    this.played = false,
    this.favorite = false,
    this.version = 0,
  });
  factory PlaybackStateInfo.fromJson(Map<String, dynamic> j) => PlaybackStateInfo(
        positionMs: asInt(j['position_ms']),
        durationMs: asInt(j['duration_ms']),
        played: asBool(j['played']),
        favorite: asBool(j['favorite']),
        version: asInt(j['version']),
      );
}
