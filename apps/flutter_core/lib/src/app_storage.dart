// 本地持久化：SharedPreferences 封装（测试用 MemoryStore），保存配置 / 令牌 / 服务端地址 / 设备 ID
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'config_logic.dart';
import 'models.dart';

abstract class KeyValueStore {
  String? getString(String key);
  Future<void> setString(String key, String value);
  Future<void> remove(String key);
}

class MemoryStore implements KeyValueStore {
  final Map<String, String> _data = {};
  @override
  String? getString(String key) => _data[key];
  @override
  Future<void> setString(String key, String value) async => _data[key] = value;
  @override
  Future<void> remove(String key) async => _data.remove(key);
}

class PrefsStore implements KeyValueStore {
  final SharedPreferences _prefs;
  PrefsStore(this._prefs);
  static Future<PrefsStore> create() async => PrefsStore(await SharedPreferences.getInstance());
  @override
  String? getString(String key) => _prefs.getString(key);
  @override
  Future<void> setString(String key, String value) => _prefs.setString(key, value);
  @override
  Future<void> remove(String key) => _prefs.remove(key);
}

class AppStorage {
  final KeyValueStore kv;
  AppStorage(this.kv);

  ClientConfig loadConfig() {
    final raw = kv.getString(cfgStorageKey);
    if (raw == null || raw.isEmpty) return ClientConfig();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return ClientConfig.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      // 损坏配置直接回到空配置，不影响启动
    }
    return ClientConfig();
  }

  Future<void> saveConfig(ClientConfig cfg) async {
    await kv.setString(cfgStorageKey, cfg.encode());
  }

  AuthTokens? loadTokens() {
    final raw = kv.getString(tokenStorageKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final j = jsonDecode(raw);
      if (j is Map) {
        final t = AuthTokens.fromJson(Map<String, dynamic>.from(j));
        if (t.access.isNotEmpty) return t;
      }
    } catch (_) {}
    return null;
  }

  Future<void> saveTokens(AuthTokens? tokens) async {
    if (tokens == null) {
      await kv.remove(tokenStorageKey);
    } else {
      await kv.setString(tokenStorageKey, jsonEncode(tokens.toJson()));
    }
  }

  String get serverUrl => kv.getString(serverUrlStorageKey) ?? '';

  Future<void> setServerUrl(String url) async {
    final normalized = normalizeServerBase(url);
    if (normalized.isEmpty) {
      await kv.remove(serverUrlStorageKey);
    } else {
      await kv.setString(serverUrlStorageKey, normalized);
    }
  }

  String get deviceId {
    final existing = kv.getString(deviceIdStorageKey);
    if (existing != null && existing.isNotEmpty) return existing;
    final id = 'flutter-${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}';
    kv.setString(deviceIdStorageKey, id);
    return id;
  }
}

/// 打开默认本地持久化存储（Android 上由 shared_preferences 托管）
Future<AppStorage> openAppStorage() async => AppStorage(await PrefsStore.create());
