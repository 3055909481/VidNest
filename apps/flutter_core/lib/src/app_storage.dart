// 本地持久化：SharedPreferences 保存小体量配置 / 令牌 / 偏好；大体量 library_index 拆到内部存储原子文件
// - 避免把上万条媒体条目塞进单个 SharedPreferences XML：改任意开关都整份重写巨型 XML 导致主线程卡顿、退出丢写。
// - 令牌同时原子双写到独立小文件：防止断电 / 强杀进程时 SharedPreferences apply() 异步落盘未完成而丢登录态。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:shared_preferences/shared_preferences.dart';

import 'config_logic.dart';
import 'home_sections.dart';
import 'image_cache.dart';
import 'models.dart';

const _kAuthUserKey = 'vidnest_auth_user';
const _kTvSourceFilterKey = 'vidnest_tv_source_filter';
const _kTvHomeFavKey = 'vidnest_tv_home_fav';
const _kMobileSourceFilterKey = 'vidnest_mobile_source_filter';
const _kLibraryFileName = 'library_index.json';
const _kLibraryBrowseFileName = 'library_browse.json';
const _kCoreConfigFileName = 'config_core.json';
const _kAuthTokenFileName = 'auth_tokens.json';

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

/// 后台 isolate 执行的大 JSON 编解码（避免主线程一次解码/编码数十 MB 卡帧）
Map<String, dynamic> _decodeJsonMap(String raw) => Map<String, dynamic>.from(jsonDecode(raw) as Map);

List<LibraryItem> _decodeLibraryArray(String raw) {
  final list = jsonDecode(raw);
  if (list is! List) return const [];
  return [for (final e in list) if (e is Map) LibraryItem.fromJson(Map<String, dynamic>.from(e))];
}

/// 直接在后台 isolate 读取并解码大索引文件，避免主线程先读数十 MB 字符串再跨 isolate 拷贝
List<LibraryItem>? _readAndDecodeLibraryFile(String path) {
  try {
    final f = File(path);
    if (!f.existsSync()) return null;
    final raw = f.readAsStringSync();
    if (raw.isEmpty) return const [];
    return _decodeLibraryArray(raw);
  } catch (_) {
    return null;
  }
}

String _encodeLibraryArray(List<LibraryItem> items) =>
    jsonEncode([for (final it in items) it.toJson()]);

/// 生成轻量首页预览索引（去重后的一剧一卡 + 全部有播放记录的条目），供大媒体库秒开首页
String _encodeBrowseSnapshot(({List<LibraryItem> items, Set<String> playbackIds}) args) {
  final deduped = dedupeBrowseItems(args.items);
  final seen = <String>{for (final it in deduped) it.id};
  final out = <LibraryItem>[...deduped];
  if (args.playbackIds.isNotEmpty) {
    for (final it in args.items) {
      if (args.playbackIds.contains(it.id) && seen.add(it.id)) {
        out.add(it);
      }
    }
  }
  return jsonEncode([for (final it in out) it.toJson()]);
}

class AppStorage {
  final KeyValueStore kv;
  /// 应用内部文件目录（由原生 filesDir 提供）；测试不传时完全退回原有纯 kv 行为
  final Directory? fileDir;
  bool _libraryFileReady = false;
  Future<void> _fileQueue = Future.value();

  AppStorage(this.kv, {this.fileDir});

  bool get _externalLibrary => fileDir != null;

  File _file(String name) => File('${fileDir!.path}${Platform.pathSeparator}$name');

  Future<String?> _readText(String name) async {
    if (fileDir == null) return null;
    try {
      final f = _file(name);
      if (!await f.exists()) return null;
      return await f.readAsString();
    } catch (_) {
      return null;
    }
  }

  /// 同一队列串行执行原子写/删（先写 .tmp + flush，再替换目标文件），避免并发写交错
  Future<T> _enqueueFileOp<T>(Future<T> Function() op) {
    final next = _fileQueue.then((_) => op());
    _fileQueue = next.then<void>((_) {}).catchError((_) {});
    return next;
  }

  Future<bool> _writeAtomic(String name, String content) => _enqueueFileOp(() async {
        if (fileDir == null) return false;
        try {
          if (!await fileDir!.exists()) await fileDir!.create(recursive: true);
          final target = _file(name);
          final tmp = _file('$name.tmp');
          await tmp.writeAsString(content, flush: true);
          if (Platform.isWindows && await target.exists()) {
            await target.delete();
          }
          await tmp.rename(target.path);
          return true;
        } catch (_) {
          return false;
        }
      });

  Future<void> _deleteFile(String name) => _enqueueFileOp(() async {
        if (fileDir == null) return;
        try {
          final f = _file(name);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      });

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

  /// 异步加载配置：小配置在内存解析；外置媒体库直接在后台 isolate 读盘解码；
  /// 首次从旧版单一大 JSON 升级时自动迁移为「小配置 kv + 独立 library_index.json」。
  Future<ClientConfig> loadConfigAsync() async {
    final res = await loadConfigProgressiveAsync(allowPreview: false);
    return res.config;
  }

  /// 分阶段快速启动加载（供 10w+ 集大媒体库秒开首页）：
  /// - 若存在轻量预览快照 `library_browse.json`，先只解码去重后的数千条首页条目立即进入首页，返回 `needsFullLibrary: true`；
  /// - 调用方可在首页渲染后再调用 `loadFullLibraryAsync()` 后台合入全部剧集分集数据。
  Future<({ClientConfig config, bool needsFullLibrary})> loadConfigProgressiveAsync({bool allowPreview = true}) async {
    if (!_externalLibrary) return (config: loadConfig(), needsFullLibrary: false);

    Map<String, dynamic>? map;
    final raw = kv.getString(cfgStorageKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        map = raw.length > 200000 ? await compute(_decodeJsonMap, raw) : _decodeJsonMap(raw);
      } catch (_) {}
    }
    if (map == null) {
      final backupRaw = await _readText(_kCoreConfigFileName);
      if (backupRaw != null && backupRaw.isNotEmpty) {
        try {
          map = _decodeJsonMap(backupRaw);
        } catch (_) {}
      }
    }
    map ??= <String, dynamic>{};

    final rawLegacyLib = map['library_index'];
    final coreMap = Map<String, dynamic>.from(map)
      ..['library_index'] = const []
      ..['library_external'] = true;
    final cfg = ClientConfig.fromJson(coreMap);

    final libFile = _file(_kLibraryFileName);
    final browseFile = _file(_kLibraryBrowseFileName);
    final needsMigrationHint = map['library_external'] != true || (rawLegacyLib is List && rawLegacyLib.isNotEmpty);

    // 快速路径：已有独立库文件且存在轻量首页快照，先秒开首页，全量库留给后台 isolate 加载
    if (allowPreview && !needsMigrationHint && await libFile.exists() && await browseFile.exists()) {
      final preview = await compute(_readAndDecodeLibraryFile, browseFile.path);
      if (preview != null && preview.isNotEmpty) {
        cfg.libraryIndex = preview;
        _libraryFileReady = true;
        return (config: cfg, needsFullLibrary: true);
      }
    }

    var libValid = false;
    var migratedNow = false;
    if (await libFile.exists()) {
      final decoded = await compute(_readAndDecodeLibraryFile, libFile.path);
      if (decoded != null) {
        cfg.libraryIndex = decoded;
        libValid = true;
      }
    }
    if (!libValid && rawLegacyLib is List && rawLegacyLib.isNotEmpty) {
      // 旧版 SharedPreferences 内嵌 library_index（或独立库文件损坏但有旧版数据）→ 迁移到独立文件
      cfg.libraryIndex = [
        for (final e in rawLegacyLib)
          if (e is Map) LibraryItem.fromJson(Map<String, dynamic>.from(e)),
      ];
      migratedNow = true;
    } else if (!libValid && await libFile.exists()) {
      // 独立库文件损坏且无旧版数据可回退：内存置空并安排重写，避免一直读损坏文件
      cfg.libraryIndex = const [];
      migratedNow = true;
    }

    // 将 kv 收敛为小配置（去掉巨型 library_index），后续改偏好/令牌只写几 KB XML。
    // 安全顺序：必须先成功写盘 library_index.json，再写核心备份、最后才瘦身 kv；
    // 否则库文件写入失败时 kv 里的大库已被清掉，下次启动会丢整个媒体库。
    final needsMigration = migratedNow || needsMigrationHint;
    if (needsMigration) {
      final encoded = cfg.libraryIndex.length > 50
          ? await compute(_encodeLibraryArray, cfg.libraryIndex)
          : jsonEncode([for (final it in cfg.libraryIndex) it.toJson()]);
      final libOk = await _writeAtomic(_kLibraryFileName, encoded);
      if (libOk) {
        _libraryFileReady = true;
        final cleanRaw = jsonEncode(coreMap);
        final coreOk = await _writeAtomic(_kCoreConfigFileName, cleanRaw);
        if (coreOk) {
          await kv.setString(cfgStorageKey, cleanRaw);
        }
        // 核心备份写失败时保留旧版 kv 不动，下次启动会再次尝试迁移
      }
    } else if (libValid) {
      _libraryFileReady = true;
    }

    // 大媒体库首次升级后在后台补建轻量快照，确保下次启动秒开首页
    if (libValid && cfg.libraryIndex.length > 3000 && !await browseFile.exists()) {
      final itemsCopy = List<LibraryItem>.of(cfg.libraryIndex);
      final pbIds = cfg.playback.keys.toSet();
      compute(_encodeBrowseSnapshot, (items: itemsCopy, playbackIds: pbIds)).then((snap) {
        _writeAtomic(_kLibraryBrowseFileName, snap);
      }).catchError((_) {});
    }
    return (config: cfg, needsFullLibrary: false);
  }

  /// 在后台 isolate 读取并解码完整 `library_index.json`（用于秒开首页后的无感补全）
  Future<List<LibraryItem>?> loadFullLibraryAsync() async {
    if (!_externalLibrary) return null;
    final libFile = _file(_kLibraryFileName);
    if (!await libFile.exists()) return null;
    return compute(_readAndDecodeLibraryFile, libFile.path);
  }

  /// 保存配置：小配置（服务器/文件源/偏好/进度/版本）始终立即写 kv + 小备份文件；
  /// library_index 仅在 libraryChanged 或文件尚未就绪时重写独立原子文件（后台 isolate 编码）。
  Future<void> saveConfig(ClientConfig cfg, {bool libraryChanged = true}) async {
    if (!_externalLibrary) {
      await kv.setString(cfgStorageKey, cfg.encode());
      return;
    }
    // 手动挑选小配置字段：绝不先调 cfg.toJson() 再把 2 万条 library_index 编码一遍丢掉
    final coreMap = <String, dynamic>{
      'file_sources': cfg.fileSources.map((e) => e.toJson()).toList(),
      'media_servers': cfg.mediaServers.map((e) => e.toJson()).toList(),
      'library_index': const <dynamic>[],
      'library_external': true,
      'preferences': cfg.preferences.toJson(),
      'playback': cfg.playback.map((k, v) => MapEntry(k, v.toJson())),
      'versions': cfg.versions,
    };
    final needLib = libraryChanged || !_libraryFileReady;
    if (needLib) {
      final libRaw = cfg.libraryIndex.length > 50
          ? await compute(_encodeLibraryArray, cfg.libraryIndex)
          : jsonEncode([for (final it in cfg.libraryIndex) it.toJson()]);
      // 先落盘媒体库文件再写小配置：库文件写失败且此前尚无有效库文件时，绝不能先把 kv 瘦身成空库
      final libOk = await _writeAtomic(_kLibraryFileName, libRaw);
      if (libOk) {
        _libraryFileReady = true;
        if (cfg.libraryIndex.length > 3000) {
          final snap = await compute(
            _encodeBrowseSnapshot,
            (items: List<LibraryItem>.of(cfg.libraryIndex), playbackIds: cfg.playback.keys.toSet()),
          );
          await _writeAtomic(_kLibraryBrowseFileName, snap);
        } else {
          await _deleteFile(_kLibraryBrowseFileName);
        }
      } else if (!_libraryFileReady) {
        return;
      }
    }
    final smallRaw = jsonEncode(coreMap);
    await kv.setString(cfgStorageKey, smallRaw);
    await _writeAtomic(_kCoreConfigFileName, smallRaw);
  }

  AuthTokens? _parseTokens(String? raw) {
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

  AuthTokens? loadTokens() => _parseTokens(kv.getString(tokenStorageKey));

  /// 异步加载令牌：优先 kv，若 SharedPreferences 未及时落盘丢失则从原子备份文件恢复并回填 kv
  Future<AuthTokens?> loadTokensAsync() async {
    final fromKv = loadTokens();
    if (fromKv != null) return fromKv;
    if (_externalLibrary) {
      final backup = await _readText(_kAuthTokenFileName);
      final t = _parseTokens(backup);
      if (t != null && backup != null) {
        await kv.setString(tokenStorageKey, backup);
        return t;
      }
    }
    return null;
  }

  Future<void> saveTokens(AuthTokens? tokens) async {
    if (tokens == null) {
      await kv.remove(tokenStorageKey);
      if (_externalLibrary) await _deleteFile(_kAuthTokenFileName);
    } else {
      final raw = jsonEncode(tokens.toJson());
      await kv.setString(tokenStorageKey, raw);
      if (_externalLibrary) await _writeAtomic(_kAuthTokenFileName, raw);
    }
  }

  AuthUser? loadAuthUser() {
    final raw = kv.getString(_kAuthUserKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final j = jsonDecode(raw);
      if (j is Map) return AuthUser.fromJson(Map<String, dynamic>.from(j));
    } catch (_) {}
    return null;
  }

  Future<void> saveAuthUser(AuthUser? user) async {
    if (user == null) {
      await kv.remove(_kAuthUserKey);
    } else {
      await kv.setString(_kAuthUserKey, jsonEncode(user.toJson()));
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

  // ---------- 设备本地 UI 记忆（不参与云同步，避免跨设备互相覆盖） ----------
  String get tvSourceFilter => kv.getString(_kTvSourceFilterKey) ?? '';

  Future<void> setTvSourceFilter(String? value) async {
    if (value == null || value.isEmpty) {
      await kv.remove(_kTvSourceFilterKey);
    } else {
      await kv.setString(_kTvSourceFilterKey, value);
    }
  }

  bool get tvHomeFav => kv.getString(_kTvHomeFavKey) == '1';

  Future<void> setTvHomeFav(bool value) => kv.setString(_kTvHomeFavKey, value ? '1' : '0');

  String get mobileSourceFilter => kv.getString(_kMobileSourceFilterKey) ?? '';

  Future<void> setMobileSourceFilter(String? value) async {
    if (value == null || value.isEmpty) {
      await kv.remove(_kMobileSourceFilterKey);
    } else {
      await kv.setString(_kMobileSourceFilterKey, value);
    }
  }
}

/// 打开默认本地持久化存储（Android 上 SharedPreferences + 应用内部 filesDir 大索引文件）
Future<AppStorage> openAppStorage() async {
  final prefs = await PrefsStore.create();
  Directory? dir;
  try {
    final p = await const MethodChannel('vidnest/updater').invokeMethod<String>('filesDir');
    if (p != null && p.isNotEmpty) {
      dir = Directory(p);
      VinImageCache.configure(Directory('$p${Platform.pathSeparator}poster_cache'));
    }
  } catch (_) {
    // 非 Android / 测试环境无原生通道：退回纯 SharedPreferences 存储
  }
  return AppStorage(prefs, fileDir: dir);
}
