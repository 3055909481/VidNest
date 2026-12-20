import 'dart:convert';
import 'package:http/http.dart' as http;

class ApiException implements Exception {
  final int status;
  final String message;
  const ApiException(this.status, this.message);
  @override
  String toString() => 'HTTP $status: $message';
}

class MediaItem {
  final String id;
  final String kind;
  final String title;
  final int? year;
  final int? season;
  final int? episode;
  final String path;

  const MediaItem({
    required this.id,
    required this.kind,
    required this.title,
    this.year,
    this.season,
    this.episode,
    required this.path,
  });

  factory MediaItem.fromJson(Map<String, dynamic> j) => MediaItem(
        id: j['id'] as String,
        kind: (j['kind'] ?? 'movie') as String,
        title: (j['title'] ?? '') as String,
        year: j['year'] as int?,
        season: j['season'] as int?,
        episode: j['episode'] as int?,
        path: (j['path'] ?? '') as String,
      );
}

class PlaybackState {
  final String itemId;
  final int positionMs;
  final int durationMs;
  final bool played;
  final bool favorite;
  final int version;

  const PlaybackState({
    required this.itemId,
    required this.positionMs,
    required this.durationMs,
    required this.played,
    required this.favorite,
    required this.version,
  });

  factory PlaybackState.fromJson(Map<String, dynamic> j) => PlaybackState(
        itemId: (j['item_id'] ?? '') as String,
        positionMs: ((j['position_ms'] ?? 0) as num).toInt(),
        durationMs: ((j['duration_ms'] ?? 0) as num).toInt(),
        played: j['played'] == true,
        favorite: j['favorite'] == true,
        version: ((j['version'] ?? 0) as num).toInt(),
      );
}

class AuthUser {
  final String id;
  final String username;
  final String role;
  const AuthUser({required this.id, required this.username, required this.role});
  factory AuthUser.fromJson(Map<String, dynamic> j) => AuthUser(
        id: j['id'] as String,
        username: (j['username'] ?? '') as String,
        role: (j['role'] ?? 'member') as String,
      );
}

/// VidNest 移动端 API 客户端（JWT 认证 + 进度同步）
class ApiClient {
  String baseUrl;
  final String deviceId;
  String? accessToken;
  String? refreshToken;
  AuthUser? user;
  final http.Client _http = http.Client();

  ApiClient({this.baseUrl = 'http://10.0.2.2:8080', this.deviceId = 'flutter-mobile'});

  Uri _uri(String path, [Map<String, String>? query]) =>
      Uri.parse('$baseUrl$path').replace(queryParameters: query);

  Map<String, String> _headers({bool json = true}) => {
        if (json) 'Content-Type': 'application/json',
        if (accessToken != null) 'Authorization': 'Bearer $accessToken',
      };

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Object? body,
    bool retry = true,
  }) async {
    final uri = _uri(path);
    http.Response res;
    if (method == 'GET') {
      res = await _http.get(uri, headers: _headers(json: false));
    } else if (method == 'PUT') {
      // 播放进度接口为 PUT；此前误走 POST 导致 404，进度永不落库
      res = await _http.put(uri, headers: _headers(), body: jsonEncode(body ?? {}));
    } else {
      res = await _http.post(uri, headers: _headers(), body: jsonEncode(body ?? {}));
    }
    if (res.statusCode == 401 && retry && refreshToken != null && !path.startsWith('/api/auth/')) {
      if (await refresh()) {
        return _request(method, path, body: body, retry: false);
      }
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw ApiException(res.statusCode, res.body);
    }
    if (res.body.isEmpty) return <String, dynamic>{};
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  Future<void> _applyTokens(Map<String, dynamic> data) async {
    accessToken = data['access_token'] as String?;
    refreshToken = data['refresh_token'] as String?;
    final u = data['user'];
    if (u is Map<String, dynamic>) user = AuthUser.fromJson(u);
  }

  Future<AuthUser> login(String username, String password) async {
    final data = await _request('POST', '/api/auth/login',
        body: {'username': username, 'password': password, 'device_id': deviceId});
    await _applyTokens(data);
    return user!;
  }

  Future<AuthUser> register(String username, String password) async {
    final data = await _request('POST', '/api/auth/register',
        body: {'username': username, 'password': password, 'device_id': deviceId});
    await _applyTokens(data);
    return user!;
  }

  Future<void> logout({bool all = false}) async {
    try {
      await _request('POST', '/api/auth/logout${all ? '?all=true' : ''}', body: const {});
    } catch (_) {}
    accessToken = null;
    refreshToken = null;
  }

  Future<bool> refresh() async {
    try {
      final data = await _request('POST', '/api/auth/refresh',
          body: {'refresh_token': refreshToken}, retry: false);
      await _applyTokens(data);
      return true;
    } catch (_) {
      accessToken = null;
      refreshToken = null;
      return false;
    }
  }

  Future<List<MediaItem>> movies() async {
    final data = await _request('GET', '/api/library/movies');
    return ((data['items'] ?? []) as List)
        .map((e) => MediaItem.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<List<MediaItem>> continueWatching() async {
    final data = await _request('GET', '/api/playback/continue');
    return ((data['items'] ?? []) as List).map((e) {
      final m = e as Map<String, dynamic>;
      return MediaItem(
        id: (m['item_id'] ?? '') as String,
        kind: (m['kind'] ?? 'movie') as String,
        title: (m['title'] ?? '') as String,
        path: (m['path'] ?? '') as String,
      );
    }).toList();
  }

  Future<PlaybackState> state(String itemId) async {
    final data = await _request('GET', '/api/playback/$itemId/state');
    return PlaybackState.fromJson(data);
  }

  Future<PlaybackState> saveState(
    String itemId, {
    required int positionMs,
    required int durationMs,
    required int version,
    String deviceId = 'flutter-mobile',
  }) async {
    final data = await _request('PUT', '/api/playback/$itemId/state', body: {
      'position_ms': positionMs,
      'duration_ms': durationMs,
      'version': version,
      'device_id': deviceId,
    });
    return PlaybackState.fromJson(data);
  }

  Future<MediaItem> nextEpisode(String itemId) async {
    final data = await _request('GET', '/api/library/items/$itemId/next');
    return MediaItem.fromJson(data);
  }

  Future<void> registerDevice(String id, String name, String platform) async {
    await _request('POST', '/api/sync/devices',
        body: {'id': id, 'name': name, 'platform': platform});
  }

  /// 换取短时媒体令牌（绑定 scope + item；媒体端点不再接受长效 access token）
  Future<String> mediaToken(String itemId, String scope) async {
    final data = await _request('POST', '/api/media/token',
        body: {'item_id': itemId, 'scope': scope});
    return data['token'] as String;
  }

  /// 直连播放地址（带 ?mt= 短时媒体令牌，供 video_player 使用）
  Future<String> directStreamUrl(String itemId) async {
    final mt = await mediaToken(itemId, 'direct');
    return '$baseUrl/api/stream/$itemId/direct?mt=${Uri.encodeQueryComponent(mt)}';
  }

  /// 通知服务端停止转码并清理分片（非转码播放为无害空操作）
  Future<void> stopTranscode(String itemId) async {
    try {
      await _request('POST', '/api/stream/$itemId/transcode/stop', body: const {});
    } catch (_) {}
  }
}
