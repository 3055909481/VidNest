// 应用状态：本地配置 + 直连服务器/存储 + 可选登录与跨设备同步（ChangeNotifier，供移动端与 TV 端共用）
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'api.dart';
import 'app_storage.dart';
import 'catalog.dart';
import 'config_logic.dart';
import 'home_sections.dart';
import 'icon_packs.dart';
import 'image_cache.dart';
import 'media_utils.dart';
import 'models.dart';
import 'server_gateway.dart';
import 'storage_gateway.dart';
import 'update_service.dart';

class ImportOutcome {
  final MediaServer server;
  final int imported;
  final List<String> warnings;
  const ImportOutcome({required this.server, required this.imported, this.warnings = const []});
}

class ServerRefreshStatus {
  final String status; // 'loading' | 'done' | 'error'
  final int progress; // 0..100
  final String text;
  final int updatedAt;
  const ServerRefreshStatus({required this.status, required this.progress, required this.text, required this.updatedAt});
}

class VidNestAppState extends ChangeNotifier {
  final AppStorage storage;
  final VidNestApi api;
  final MediaServerGateway servers;
  final StorageGateway storageGateway;
  /// TV 端：发现更新后无需确认，自动下载并调起安装器
  final bool isTv;
  late final AppUpdateController updater;

  ClientConfig cfg = ClientConfig();
  AuthUser? user;
  bool ready = false;
  bool syncing = false;
  bool importing = false;
  String? importStep;
  List<IconPackEntry> mergedIcons = const [];
  final Map<String, ServerRefreshStatus> serverRefreshMap = {};
  final Map<String, Timer> _refreshClearTimers = {};
  Timer? _saveTimer;
  Timer? _sessionRetryTimer;
  Completer<void>? _sessionRetryWaiter;
  Future<void>? _initFuture;
  bool _disposed = false;
  bool _fullLibraryLoading = false;
  int _libraryMutationEpoch = 0;

  // 大媒体库（10w+ 集）内存索引缓存：仅在 libraryIndex 身份或长度变化时重建一次，避免 TV 遥控器移动焦点时反复 O(N) 扫描
  int? _cacheSig;
  Map<String, LibraryItem> _byIdCache = const {};
  Map<String, List<LibraryItem>> _episodesByShowCache = const {};
  List<LibraryItem> _dedupedCache = const [];
  Map<String, ({int movies, int shows})> _sourceCountsCache = const {};

  int get librarySig => Object.hash(identityHashCode(cfg.libraryIndex), cfg.libraryIndex.length);

  void _ensureLibraryCache() {
    final sig = librarySig;
    if (_cacheSig == sig) return;
    _cacheSig = sig;
    final list = cfg.libraryIndex;
    final byId = <String, LibraryItem>{};
    final epsByShow = <String, List<LibraryItem>>{};
    final movieKeysBySrc = <String, Set<String>>{};
    final showKeysBySrc = <String, Set<String>>{};
    for (final it in list) {
      byId[it.id] = it;
      if (it.kind == 'episode') {
        final sk = (it.showId ?? '').trim().isNotEmpty ? it.showId!.trim() : it.title.trim();
        final mapKey = '${it.sourceId}\u0000$sk';
        if (!it.path.startsWith('series:')) {
          epsByShow.putIfAbsent(mapKey, () => []).add(it);
        }
        showKeysBySrc.putIfAbsent(it.sourceId, () => <String>{}).add(browseKeyOf(it));
      } else if (it.kind == 'movie') {
        movieKeysBySrc.putIfAbsent(it.sourceId, () => <String>{}).add(browseKeyOf(it));
      }
    }
    for (final eps in epsByShow.values) {
      eps.sort((a, b) {
        final sa = a.season ?? 1, sb = b.season ?? 1;
        if (sa != sb) return seasonSortWeight(sa).compareTo(seasonSortWeight(sb));
        final ea = a.episode ?? 0, eb = b.episode ?? 0;
        if (ea != eb) return ea.compareTo(eb);
        return a.name.compareTo(b.name);
      });
    }
    final srcCounts = <String, ({int movies, int shows})>{};
    final allSrc = <String>{...movieKeysBySrc.keys, ...showKeysBySrc.keys};
    for (final s in allSrc) {
      srcCounts[s] = (movies: movieKeysBySrc[s]?.length ?? 0, shows: showKeysBySrc[s]?.length ?? 0);
    }
    _byIdCache = byId;
    _episodesByShowCache = epsByShow;
    _dedupedCache = dedupeBrowseItems(list);
    _sourceCountsCache = srcCounts;
  }

  VidNestAppState({
    required this.storage,
    this.isTv = false,
    VidNestApi? api,
    MediaServerGateway? servers,
    StorageGateway? storageGateway,
  })  : api = api ?? VidNestApi(),
        servers = servers ?? HttpMediaServerGateway(),
        storageGateway = storageGateway ?? HttpStorageGateway() {
    this.api.baseUrl = storage.serverUrl.isNotEmpty ? storage.serverUrl : defaultServerBase;
    // 任意请求内部触发 refresh 换得新令牌后立即持久化，避免 refresh token 轮换后本地仍是旧令牌
    this.api.onTokensRefreshed = (t) {
      unawaited(storage.saveTokens(t));
    };
    updater = AppUpdateController(isTv: isTv);
  }

  static const defaultServerBase = 'http://127.0.0.1:8080';

  String get serverBase => api.baseUrl;

  bool get loggedIn => user != null;

  /// 幂等启动：防止测试或外层 Widget 重复调用 init 导致重复拉取/覆盖配置
  Future<void> init() => _initFuture ??= _doInit();

  Future<void> _doInit() async {
    // 大媒体库优先读取轻量首页快照立即进首页，全量分集索引在后台 isolate 无感补全，避免启动屏转圈几十秒
    final loaded = await storage.loadConfigProgressiveAsync();
    if (_disposed) return;
    cfg = loaded.config;
    if (VinImageCache.enabled) {
      VinImageCache.applyMemoryProfile(lowMemory: cfg.preferences.lowMemoryMode, isTv: isTv);
    }
    _fullLibraryLoading = loaded.needsFullLibrary;
    final tokens = await storage.loadTokensAsync();
    if (_disposed) return;
    if (tokens != null) {
      api.tokens = tokens;
      user = storage.loadAuthUser(); // 先用本地缓存账号立即恢复登录态展示，后台再校验/换新
    }
    ready = true;
    if (!_disposed) notifyListeners();

    if (loaded.needsFullLibrary) {
      unawaited(_hydrateFullLibrary(_libraryMutationEpoch));
    }
    if (tokens != null) unawaited(_restoreSessionQuietly());
    // 每次启动自动拉取并合并去重内置图标库（离歌优先），并为未设图标的 Emby 服务器自动匹配图标
    unawaited(_refreshIconPacksQuietly());
    // 直接后台异步执行（不额外创建长延迟 Timer，避免阻塞测试假时钟；内部 HTTP 均异步不阻塞首帧）
    unawaited(_refreshServerNamesQuietly());
    // 启动后台检查更新（开发版自动跳过；发现新版本由确认弹窗等待用户确认或取消）
    unawaited(updater.autoCheck());
  }

  Future<void> _hydrateFullLibrary(int startEpoch) async {
    try {
      // 真实设备上先让启动动画和首屏 Hero 海报完成渲染，再后台读入全量索引，避免刚进首页就卡顿
      if (VinImageCache.enabled) {
        await Future<void>.delayed(const Duration(milliseconds: 900));
        if (_disposed || _libraryMutationEpoch != startEpoch) return;
      }
      final full = await storage.loadFullLibraryAsync();
      if (_disposed || full == null) return;
      // 若加载期间用户主动刷新/清理/同步过媒体库，放弃旧盘面覆盖
      if (_libraryMutationEpoch != startEpoch) return;
      final wasEmpty = cfg.libraryIndex.isEmpty;
      cfg.libraryIndex = full;
      _cacheSig = null;
      // library_browse.json 已包含首页全部去重条目和继续观看项：非空时静默替换全量索引，
      // 避免刚进入首页就触发整页重建并在主线程对十万条数据重新去重导致卡顿。
      if (wasEmpty) {
        notifyListeners();
      }
    } catch (_) {
      // 忽略后台全量加载异常，保持预览可用
    } finally {
      _fullLibraryLoading = false;
    }
  }

  /// 后台校验本地登录态：
  /// - me() 内部遇到 access 过期会自动 refresh，新令牌经 onTokensRefreshed 落盘；
  /// - 只有服务端明确拒绝 refresh（硬 401/403，api.tokens 被清空）才删除本地登录态；
  /// - 网络超时/服务暂不可达保留令牌与缓存用户并稍后重试，绝不清空登录。
  Future<void> _restoreSessionQuietly() async {
    for (var attempt = 0; attempt < 2; attempt++) {
      if (_disposed || api.tokens == null) return;
      try {
        final u = await api.me();
        if (_disposed) return;
        user = u;
        final curTokens = api.tokens;
        if (curTokens != null) await storage.saveTokens(curTokens);
        await storage.saveAuthUser(u);
        if (!_disposed) notifyListeners();
        return;
      } catch (_) {
        if (api.tokens == null) {
          user = null;
          await storage.saveTokens(null);
          await storage.saveAuthUser(null);
          if (!_disposed) notifyListeners();
          return;
        }
        if (attempt == 0) {
          final c = Completer<void>();
          _sessionRetryWaiter = c;
          _sessionRetryTimer?.cancel();
          _sessionRetryTimer = Timer(const Duration(seconds: 4), () {
            if (!c.isCompleted) c.complete();
          });
          await c.future;
          if (identical(_sessionRetryWaiter, c)) _sessionRetryWaiter = null;
          if (_disposed) return;
        }
      }
    }
  }

  /// 启动时后台同步服务器真实名称（轻量：只读 Public / identity）：修正旧缓存名与表情大小写差异，不重读媒体库
  Future<void> _refreshServerNamesQuietly() async {
    final list = List<MediaServer>.of(cfg.mediaServers);
    if (list.isEmpty) return;
    var changed = false;
    for (final ms in list) {
      try {
        final res = await resolveRemoteServerName(ms);
        final latest = res.name.trim();
        final idx = cfg.mediaServers.indexWhere((m) => m.id == ms.id);
        if (idx < 0) continue;
        final cur = cfg.mediaServers[idx];
        final beforeName = cur.name;
        final beforeServer = cur.serverName;
        final beforeToken = cur.token;
        if (latest.isNotEmpty) {
          cur.name = resolveServerName(
            currentName: cur.name,
            kind: cur.kind,
            previousServerName: beforeServer,
            latestServerName: latest,
          );
          cur.serverName = latest;
        }
        if (res.token.isNotEmpty && cur.kind != ServerKind.plex) cur.token = res.token;
        final beforeIcon = cur.icon;
        if (cur.kind == ServerKind.emby && (cur.icon ?? '').trim().isEmpty) {
          final matched = _autoMatchEmbyIcon(cur);
          if (matched != null) cur.icon = matched;
        }
        if (cur.name != beforeName || cur.serverName != beforeServer || cur.token != beforeToken || cur.icon != beforeIcon) {
          changed = true;
        }
      } catch (_) {
        // 离线 / 接口受限：保留现有名称
      }
    }
    if (changed) {
      await _persist();
      notifyListeners();
      unawaited(_syncQuietly(['media_servers']));
    }
    await _refreshLegacyCategoriesQuietly();
  }

  static const _mergedIconsCacheKey = 'vidnest-merged-icons-v1';

  String? _autoMatchEmbyIcon(MediaServer ms) {
    if (ms.kind != ServerKind.emby) return null;
    if ((ms.icon ?? '').trim().isNotEmpty) return ms.icon;
    return matchServerIcon([ms.serverName, ms.name, ms.host], mergedIcons);
  }

  Future<void> _applyAutoIconsToEmbyServers() async {
    if (_disposed || mergedIcons.isEmpty) return;
    var changed = false;
    for (final cur in cfg.mediaServers) {
      if (cur.kind != ServerKind.emby) continue;
      if ((cur.icon ?? '').trim().isNotEmpty) continue;
      final matched = _autoMatchEmbyIcon(cur);
      if (matched != null) {
        cur.icon = matched;
        changed = true;
      }
    }
    if (changed && !_disposed) {
      await _persist();
      notifyListeners();
      unawaited(_syncQuietly(['media_servers']));
    }
  }

  /// 每次启动加载缓存并拉取三套内置图标库（离歌 > 白糖 > Gikerwan）合并去重，自动补齐 Emby 图标
  Future<void> _refreshIconPacksQuietly() async {
    try {
      final cachedRaw = storage.kv.getString(_mergedIconsCacheKey);
      if (cachedRaw != null && cachedRaw.trim().isNotEmpty) {
        final decoded = jsonDecode(cachedRaw);
        final list = decoded is Map ? decoded['icons'] : decoded;
        if (list is List) {
          final parsed = <IconPackEntry>[];
          for (final e in list) {
            final item = IconPackEntry.fromJson(e);
            if (item != null) parsed.add(item);
          }
          if (parsed.isNotEmpty) {
            mergedIcons = parsed;
            await _applyAutoIconsToEmbyServers();
          }
        }
      }
    } catch (_) {
      // 忽略缓存损坏
    }
    if (!VinImageCache.enabled || _disposed) return;
    try {
      final pack = await refreshMergedIconPack();
      if (_disposed || pack.icons.isEmpty) return;
      mergedIcons = pack.icons;
      try {
        await storage.kv.setString(
          _mergedIconsCacheKey,
          jsonEncode({'updatedAt': DateTime.now().millisecondsSinceEpoch, 'icons': pack.icons.map((e) => e.toJson()).toList()}),
        );
      } catch (_) {}
      await _applyAutoIconsToEmbyServers();
    } catch (_) {
      // 离线或拉取失败：沿用本地缓存
    }
  }

  static const _libMetaMigratedKey = 'vidnest-libmeta-migrated';

  /// 仅当某台服务器本地已有条目但全部缺失 libraryName（极旧版本缓存）时才自动补全；
  /// 已有正常 libraryName 的服务器绝不在启动或进剧集时擅自全量刷新，刷新完全由用户手动触发。
  Future<void> _refreshLegacyCategoriesQuietly() async {
    final migratedVer = storage.kv.getString(_libMetaMigratedKey) ?? '';
    final serverHasAny = <String>{};
    final serverHasLib = <String>{};
    for (final it in cfg.libraryIndex) {
      if (!it.sourceId.startsWith('server:')) continue;
      final sid = it.sourceId.substring('server:'.length);
      serverHasAny.add(sid);
      if ((it.libraryName ?? '').isNotEmpty) serverHasLib.add(sid);
    }
    final legacyMissingLib = serverHasAny.difference(serverHasLib);
    final targets = List<MediaServer>.of(cfg.mediaServers)
        .where((m) => m.enabled && legacyMissingLib.contains(m.id))
        .toList();
    if (targets.isEmpty) {
      if (migratedVer != '3') await storage.kv.setString(_libMetaMigratedKey, '3');
      return;
    }
    for (final ms in targets) {
      if (_disposed) return;
      try {
        await refreshServer(ms);
      } catch (_) {}
    }
    if (!_disposed) await storage.kv.setString(_libMetaMigratedKey, '3');
  }

  Future<void> setServerUrl(String raw) async {
    final normalized = normalizeServerBase(raw);
    final prev = api.baseUrl;
    api.baseUrl = normalized.isEmpty ? defaultServerBase : normalized;
    await storage.setServerUrl(normalized);
    if (normalized != storage.serverUrl && user != null) {
      // 服务端地址变化后原登录态大概率失效：退出登录但保留本地配置
      await logout(silent: true);
    }
    if (prev != api.baseUrl) notifyListeners();
  }

  Future<({bool ok, String detail})> testServerConnection([String? url]) async {
    final override = url == null ? null : normalizeServerBase(url);
    return api.health(overrideBase: override);
  }

  // ---------- 可选登录（不登录也可使用本地全部功能） ----------
  Future<void> _applyLogin(TokenResponse res, {String deviceName = 'Flutter 客户端'}) async {
    api.tokens = res.tokens;
    user = res.user;
    await storage.saveTokens(res.tokens);
    await storage.saveAuthUser(res.user);
    notifyListeners();
    try {
      await api.registerDevice(storage.deviceId, deviceName, defaultTargetPlatform.name);
    } catch (_) {}
  }

  Future<void> login(String username, String password) async {
    final res = await api.login(username.trim(), password, storage.deviceId);
    await _applyLogin(res);
    await pullCloud();
  }

  Future<void> register(String username, String password) async {
    final res = await api.register(username.trim(), password, storage.deviceId);
    api.tokens = res.tokens;
    user = res.user;
    await storage.saveTokens(res.tokens);
    await storage.saveAuthUser(res.user);
    notifyListeners();
    await pushCloud(syncKeys);
  }

  /// 扫码配对换到 token 后完成登录：保存令牌、注册设备并拉取云端配置（与账号密码登录一致）
  Future<void> completeDeviceLogin(TokenResponse res, {String deviceName = 'Flutter 客户端'}) async {
    await _applyLogin(res, deviceName: deviceName);
    await pullCloud();
  }

  /// 电视端轮询已授权的设备码并登录；仍在等待授权时抛 ApiException('authorization_pending')
  Future<void> loginWithDeviceCode(String deviceCode, {String deviceName = 'Flutter 客户端'}) async {
    final res = await api.pollDeviceToken(deviceCode);
    if (res == null) throw const ApiException(400, 'authorization_pending');
    await completeDeviceLogin(res, deviceName: deviceName);
  }

  /// 手机端批准/拒绝其他设备的配对码（需已登录）
  Future<Map<String, dynamic>> approveDeviceCode(String userCode, {bool deny = false}) =>
      api.approveDeviceCode(userCode, deny: deny);

  // ---------- Emby / Jellyfin Quick Connect 免密登录（电视端输入短码到已登录设备） ----------
  QuickConnectGateway get _quickConnect {
    final g = servers;
    if (g is QuickConnectGateway) return g as QuickConnectGateway;
    throw const ServerException('当前客户端不支持 Quick Connect');
  }

  Future<QuickConnectChallenge> quickConnectStart(MediaServer draft) => _quickConnect.quickConnectInitiate(draft);

  Future<bool> quickConnectPoll(MediaServer draft, String secret) => _quickConnect.quickConnectPoll(draft, secret);

  Future<({String token, String userId})> quickConnectFinish(MediaServer draft, String secret) =>
      _quickConnect.quickConnectAuthenticate(draft, secret);

  Future<void> logout({bool silent = false}) async {
    // 先同步发出服务端登出请求（内部已捕获网络错误），同时立即清理本地登录态，弱网/离线也不卡住退出
    final remote = api.logout();
    api.tokens = null;
    user = null;
    await storage.saveTokens(null);
    await storage.saveAuthUser(null);
    unawaited(remote);
    if (!silent && !_disposed) notifyListeners();
  }

  // ---------- 配置持久化 ----------
  Future<void> _persist({bool libraryChanged = false}) async {
    if (libraryChanged) _libraryMutationEpoch++;
    // 后台全量索引尚未加载完时，绝不拿轻量预览覆盖完整 library_index.json
    final writeLib = libraryChanged && !_fullLibraryLoading;
    try {
      await storage.saveConfig(cfg, libraryChanged: writeLib);
    } catch (_) {
      // 本地写入失败不影响内存态使用
    }
  }

  // ---------- 云端同步 ----------
  Future<bool> pullCloud() async {
    if (!loggedIn || syncing) return false;
    syncing = true;
    notifyListeners();
    try {
      final rows = await api.listConfigs();
      if (rows.isEmpty) {
        // 云端还没有配置：把本机配置推上去
        syncing = false;
        await pushCloud(syncKeys);
        return true;
      }
      for (final row in rows) {
        applyRemoteConfig(cfg, row);
      }
      await _persist(libraryChanged: true);
      // 云端旧配置可能覆盖本地已修正的服务器名 / 分类字段：拉取后再次轻量同步
      unawaited(_refreshServerNamesQuietly());
      unawaited(_refreshLegacyCategoriesQuietly());
      return true;
    } catch (_) {
      return false;
    } finally {
      syncing = false;
      notifyListeners();
    }
  }

  Future<bool> pushCloud(List<String> keys) async {
    if (!loggedIn) return false;
    var allOk = true;
    for (final key in keys) {
      final ok = await _pushKey(key, retryOnConflict: true);
      if (!ok) allOk = false;
    }
    await _persist();
    return allOk;
  }

  Future<bool> _pushKey(String key, {bool retryOnConflict = true}) async {
    if (!loggedIn) return false;
    try {
      final row = await api.putConfig(
        key,
        payload: syncPayload(cfg, key),
        version: cfg.versions[key] ?? 0,
        syncEnabled: true,
        deviceId: storage.deviceId,
      );
      final v = row['version'];
      if (v is num) cfg.versions[key] = v.toInt();
      return true;
    } on ApiException catch (e) {
      if (e.status == 409 && retryOnConflict) {
        try {
          final rows = await api.listConfigs();
          for (final r in rows) {
            applyRemoteConfig(cfg, r);
          }
          // 冲突刷新可能合入远端 library_index；拆分存储后必须显式标记库变更落盘，否则只停留在内存
          await _persist(libraryChanged: true);
          return await _pushKey(key, retryOnConflict: false);
        } catch (_) {
          return false;
        }
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<void> _syncQuietly(List<String> keys) async {
    if (!loggedIn) return;
    try {
      await pushCloud(keys);
    } catch (_) {}
  }

  // ---------- 影视服务器 ----------
  Future<ServerProbeInfo> probeServer(MediaServer draft) => servers.test(draft);

  /// 合并服务器导入结果：完整成功替换该来源全部旧条目；部分媒体库拉取失败时保留失败库的历史条目，绝不把服务器本来有的媒体库弄没
  List<LibraryItem> _mergeServerLibraryItems(String serverId, LibraryImport imported) {
    final sourceId = 'server:$serverId';
    final failed = imported.failedFolderNames.toSet();
    final freshLibs = imported.items.map((x) => (x.libraryName ?? '').trim()).toSet();
    final keptFailedOld = <LibraryItem>[];
    if (failed.isNotEmpty) {
      for (final old in cfg.libraryIndex) {
        if (old.sourceId != sourceId) continue;
        final lib = (old.libraryName ?? '').trim();
        final libFailed = failed.contains(lib) || (lib.isEmpty && failed.contains(''));
        if (libFailed && !freshLibs.contains(lib)) keptFailedOld.add(old);
      }
    }
    final oldById = <String, LibraryItem>{};
    for (final old in cfg.libraryIndex) {
      if (old.sourceId == sourceId) oldById[old.id] = old;
    }
    final freshSeen = <String>{};
    final dedupFresh = <LibraryItem>[];
    for (final it in imported.items) {
      if (it.id.isNotEmpty && freshSeen.add(it.id)) {
        final prev = oldById[it.id];
        if (prev != null) {
          if ((it.castMembers == null || it.castMembers!.isEmpty) && (prev.castMembers?.isNotEmpty ?? false)) {
            it.castMembers = prev.castMembers;
          }
          if ((it.cast == null || it.cast!.isEmpty) && (prev.cast?.isNotEmpty ?? false)) {
            it.cast = prev.cast;
          }
        }
        dedupFresh.add(it);
      }
    }
    final others = <LibraryItem>[for (final x in cfg.libraryIndex) if (x.sourceId != sourceId) x];
    return [...others, ...keptFailedOld, ...dedupFresh];
  }

  String newServerId() => 'ms-${DateTime.now().millisecondsSinceEpoch}';
  String _uniqueServerId() => newServerId();

  Future<ImportOutcome> addServer(MediaServer draft) async {
    importing = true;
    importStep = '正在连接 ${serverSpecOf(draft.kind).label}…';
    notifyListeners();
    try {
      final id = draft.id.isEmpty ? _uniqueServerId() : draft.id;
      final withId = draft.copyWith(
        id: id,
        addedAt: draft.addedAt == 0 ? DateTime.now().millisecondsSinceEpoch : draft.addedAt,
      );
      importStep = '正在登录并读取媒体库…';
      notifyListeners();
      final imported = await servers.importLibrary(withId);
      final resolvedName = _nameIfAuto(imported.server, previous: withId);
      final autoIcon = imported.server.kind == ServerKind.emby && (imported.server.icon ?? '').trim().isEmpty
          ? matchServerIcon([imported.server.serverName, resolvedName, imported.server.host], mergedIcons)
          : null;
      final saved = imported.server.copyWith(
        name: resolvedName,
        icon: autoIcon ?? imported.server.icon,
        enabled: cfg.mediaServers.any((m) => m.id == id)
            ? cfg.mediaServers.firstWhere((m) => m.id == id).enabled
            : true,
      );
      final existingIdx = cfg.mediaServers.indexWhere((m) => m.id == id);
      if (existingIdx >= 0) {
        cfg.mediaServers[existingIdx] = saved;
      } else {
        cfg.mediaServers.add(saved);
      }
      cfg.libraryIndex = _mergeServerLibraryItems(id, imported);
      await _persist(libraryChanged: true);
      importStep = null;
      notifyListeners();
      unawaited(_syncQuietly(['media_servers', 'library_index']));
      return ImportOutcome(server: saved, imported: imported.items.length, warnings: imported.errors);
    } finally {
      importing = false;
      importStep = null;
      notifyListeners();
    }
  }

  /// 用户没有自定义名称时，优先用服务器返回的真实名称（含中文 / emoji / 特殊字符）；
  /// 当前名等于上一次 serverName 或仅表情·大小写差异时同样视为自动名，持续跟随服务器改名。
  String _nameIfAuto(MediaServer latest, {MediaServer? previous}) {
    return resolveServerName(
      currentName: latest.name,
      kind: latest.kind,
      previousServerName: previous?.serverName,
      latestServerName: latest.serverName ?? '',
    );
  }

  void _setServerRefresh(String key, ServerRefreshStatus? val) {
    _refreshClearTimers.remove(key)?.cancel();
    if (val == null) {
      serverRefreshMap.remove(key);
    } else {
      serverRefreshMap[key] = val;
      if (val.status != 'loading') {
        _refreshClearTimers[key] = Timer(Duration(seconds: val.status == 'done' ? 6 : 8), () {
          if (_disposed) return;
          serverRefreshMap.remove(key);
          _refreshClearTimers.remove(key);
          notifyListeners();
        });
      }
    }
  }

  Future<ImportOutcome> refreshServer(MediaServer ms) async {
    if (importing) throw StateError('已有媒体库刷新任务正在进行，请稍候');
    final rKey = 'server:${ms.id}';
    importing = true;
    importStep = '正在刷新「${serverDisplayName(ms)}」…';
    _setServerRefresh(
      rKey,
      ServerRefreshStatus(
        status: 'loading',
        progress: 5,
        text: '正在连接服务器…',
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    notifyListeners();
    var lastPaint = 0;
    try {
      final LibraryImport imported;
      if (servers is HttpMediaServerGateway) {
        imported = await (servers as HttpMediaServerGateway).importLibraryWithProgress(
          ms,
          onProgress: (p) {
            final now = DateTime.now().millisecondsSinceEpoch;
            if (p.doneFolders < p.totalFolders && now - lastPaint < 220) return;
            lastPaint = now;
            final pct = p.percent;
            final hint = p.folderTotal > 500 && p.currentFolder.isNotEmpty
                ? ' · ${p.currentFolder} ${p.folderLoaded}/${p.folderTotal}'
                : '';
            final txt = '刷新中 $pct% · ${p.doneFolders}/${p.totalFolders} 个媒体库 · 已读 ${p.loadedItems} 部$hint';
            importStep = txt;
            _setServerRefresh(
              rKey,
              ServerRefreshStatus(status: 'loading', progress: pct, text: txt, updatedAt: now),
            );
            notifyListeners();
          },
        );
      } else {
        imported = await servers.importLibrary(ms);
      }
      final resolvedName = _nameIfAuto(imported.server, previous: ms);
      final autoIcon = imported.server.kind == ServerKind.emby && (imported.server.icon ?? '').trim().isEmpty
          ? matchServerIcon([imported.server.serverName, resolvedName, imported.server.host], mergedIcons)
          : null;
      final updated = imported.server.copyWith(
        name: resolvedName,
        icon: autoIcon ?? imported.server.icon,
      );
      final idx = cfg.mediaServers.indexWhere((m) => m.id == ms.id);
      if (idx >= 0) cfg.mediaServers[idx] = updated;
      cfg.libraryIndex = _mergeServerLibraryItems(ms.id, imported);
      await _persist(libraryChanged: true);
      unawaited(_syncQuietly(['media_servers', 'library_index']));
      _setServerRefresh(
        rKey,
        ServerRefreshStatus(
          status: imported.items.isNotEmpty ? 'done' : 'error',
          progress: 100,
          text: imported.items.isNotEmpty ? '已刷新完成 · 共 ${imported.items.length} 部影片' : '未读取到影片',
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      return ImportOutcome(server: updated, imported: imported.items.length, warnings: imported.errors);
    } catch (e) {
      _setServerRefresh(
        rKey,
        ServerRefreshStatus(
          status: 'error',
          progress: 100,
          text: '刷新失败：$e',
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      rethrow;
    } finally {
      importing = false;
      importStep = null;
      notifyListeners();
    }
  }

  Future<void> deleteServer(String id) async {
    cfg.mediaServers.removeWhere((m) => m.id == id);
    final removedIds = <String>{};
    cfg.libraryIndex.removeWhere((x) {
      if (x.sourceId == 'server:$id') {
        removedIds.add(x.id);
        return true;
      }
      return false;
    });
    for (final rid in removedIds) {
      cfg.playback.remove(rid);
    }
    if (cfg.preferences.srvActiveServer == id) cfg.preferences.srvActiveServer = '';
    await _persist(libraryChanged: true);
    notifyListeners();
    unawaited(_syncQuietly(['media_servers', 'library_index', if (removedIds.isNotEmpty) 'playback']));
  }

  Future<void> toggleServerEnabled(String id) async {
    final idx = cfg.mediaServers.indexWhere((m) => m.id == id);
    if (idx < 0) return;
    cfg.mediaServers[idx].enabled = !cfg.mediaServers[idx].enabled;
    await _persist();
    notifyListeners();
    unawaited(_syncQuietly(['media_servers']));
  }

  Future<void> toggleServerSync(String id) async {
    final idx = cfg.mediaServers.indexWhere((m) => m.id == id);
    if (idx < 0) return;
    cfg.mediaServers[idx].syncEnabled = !cfg.mediaServers[idx].syncEnabled;
    await _persist();
    notifyListeners();
    unawaited(_syncQuietly(['media_servers']));
  }

  /// 批量设置/取消隐私服务器标记
  Future<void> setServersPrivacy(List<String> ids, bool privacy) async {
    var changed = false;
    for (final m in cfg.mediaServers) {
      if (ids.contains(m.id) && m.privacy != privacy) {
        m.privacy = privacy;
        changed = true;
      }
    }
    if (!changed) return;
    await _persist();
    notifyListeners();
    unawaited(_syncQuietly(['media_servers']));
  }

  /// 批量删除服务器及其导入的影片条目（同步清理孤立播放进度）
  Future<void> deleteServers(List<String> ids) async {
    final set = ids.toSet();
    if (set.isEmpty) return;
    cfg.mediaServers.removeWhere((m) => set.contains(m.id));
    final removedIds = <String>{};
    cfg.libraryIndex.removeWhere((x) {
      if (x.sourceId.startsWith('server:') && set.contains(x.sourceId.substring(7))) {
        removedIds.add(x.id);
        return true;
      }
      return false;
    });
    for (final rid in removedIds) {
      cfg.playback.remove(rid);
    }
    if (set.contains(cfg.preferences.srvActiveServer)) {
      cfg.preferences.srvActiveServer = '';
    }
    await _persist(libraryChanged: true);
    notifyListeners();
    unawaited(_syncQuietly(['media_servers', 'library_index', 'preferences', if (removedIds.isNotEmpty) 'playback']));
  }

  /// 按目标下标移动服务器顺序（from 移至 to，范围越界忽略）
  Future<void> reorderServers(int from, int to) async {
    if (from < 0 || to < 0 || from >= cfg.mediaServers.length || to >= cfg.mediaServers.length || from == to) return;
    final item = cfg.mediaServers.removeAt(from);
    cfg.mediaServers.insert(to, item);
    await _persist();
    notifyListeners();
    unawaited(_syncQuietly(['media_servers']));
  }

  /// 批量刷新所有启用的影视服务器，返回成功台数
  Future<({int ok, int total})> refreshAllServers() async {
    if (importing) throw StateError('已有媒体库刷新任务正在进行，请稍候');
    final list = cfg.mediaServers.where((m) => m.enabled).toList();
    var ok = 0;
    for (final ms in list) {
      try {
        await refreshServer(ms);
        ok++;
      } on StateError {
        rethrow; // 外部并发刷新占用锁时中止批量，避免穿插跳过误导用户
      } catch (_) { /* 单台网络/解析失败不影响其他台 */ }
    }
    return (ok: ok, total: list.length);
  }

  // ---------- 文件源 / 网盘 ----------
  Future<({FileSource source, int scanned, bool scannedOk})> addSource(FileSource draft) async {
    var source = draft;
    var scanned = 0;
    var scannedOk = false;
    final supportsScan = source.kind == SourceKind.webdav || source.kind == SourceKind.alist;
    if (supportsScan) {
      importing = true;
      importStep = '正在连接并扫描「${source.name}」…';
      notifyListeners();
      try {
        final items = await storageGateway.scan(source);
        scanned = items.length;
        scannedOk = true;
        cfg.libraryIndex = [
          ...cfg.libraryIndex.where((x) => x.sourceId != source.id),
          ...items,
        ];
      } finally {
        importing = false;
        importStep = null;
      }
    }
    final idx = cfg.fileSources.indexWhere((s) => s.id == source.id);
    if (idx >= 0) {
      cfg.fileSources[idx] = source;
    } else {
      cfg.fileSources.add(source);
    }
    await _persist(libraryChanged: true);
    notifyListeners();
    unawaited(_syncQuietly(['file_sources', 'library_index']));
    return (source: source, scanned: scanned, scannedOk: scannedOk);
  }

  String newSourceId() => 'src-${DateTime.now().millisecondsSinceEpoch}';

  Future<int> refreshSource(FileSource s) async {
    importing = true;
    importStep = '正在扫描「${s.name}」…';
    notifyListeners();
    try {
      final items = await storageGateway.scan(s);
      cfg.libraryIndex = [
        ...cfg.libraryIndex.where((x) => x.sourceId != s.id),
        ...items,
      ];
      await _persist(libraryChanged: true);
      unawaited(_syncQuietly(['library_index']));
      return items.length;
    } finally {
      importing = false;
      importStep = null;
      notifyListeners();
    }
  }

  Future<void> deleteSource(String id) async {
    cfg.fileSources.removeWhere((s) => s.id == id);
    final removedIds = <String>{};
    cfg.libraryIndex.removeWhere((x) {
      if (x.sourceId == id) {
        removedIds.add(x.id);
        return true;
      }
      return false;
    });
    for (final rid in removedIds) {
      cfg.playback.remove(rid);
    }
    await _persist(libraryChanged: true);
    notifyListeners();
    unawaited(_syncQuietly(['file_sources', 'library_index', if (removedIds.isNotEmpty) 'playback']));
  }

  Future<void> toggleSourceEnabled(String id) async {
    final idx = cfg.fileSources.indexWhere((s) => s.id == id);
    if (idx < 0) return;
    cfg.fileSources[idx].enabled = !cfg.fileSources[idx].enabled;
    await _persist();
    notifyListeners();
    unawaited(_syncQuietly(['file_sources']));
  }

  Future<void> toggleSourceSync(String id) async {
    final idx = cfg.fileSources.indexWhere((s) => s.id == id);
    if (idx < 0) return;
    cfg.fileSources[idx].syncEnabled = !cfg.fileSources[idx].syncEnabled;
    await _persist();
    notifyListeners();
    unawaited(_syncQuietly(['file_sources']));
  }

  /// 供向导测试连接使用（不上屏）
  Future<List<LibraryItem>> scanSourcePreview(FileSource draft) => storageGateway.scan(draft);

  // ---------- 偏好 / 播放进度 ----------
  Future<void> updatePreferences(void Function(Preferences p) mutate) async {
    final prevLowMem = cfg.preferences.lowMemoryMode;
    mutate(cfg.preferences);
    if (cfg.preferences.lowMemoryMode != prevLowMem && VinImageCache.enabled) {
      VinImageCache.applyMemoryProfile(lowMemory: cfg.preferences.lowMemoryMode, isTv: isTv);
    }
    await _persist();
    notifyListeners();
    unawaited(_syncQuietly(['preferences']));
  }

  void updatePlayback(String itemId, int positionMs, int durationMs, {bool? played}) {
    final cur = cfg.playback[itemId] ?? PlaybackEntry();
    cfg.playback[itemId] = cur.copyWith(
      positionMs: positionMs < 0 ? 0 : positionMs,
      durationMs: durationMs < 0 ? 0 : durationMs,
      played: played ?? (cfg.preferences.autoMarkPlayed && durationMs > 0 && positionMs / durationMs > 0.95 ? true : cur.played),
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 1200), () {
      unawaited(_persist());
      if (loggedIn) unawaited(_syncQuietly(['playback']));
    });
  }

  Future<void> toggleFavorite(String itemId) async {
    final cur = cfg.playback[itemId] ?? PlaybackEntry();
    cfg.playback[itemId] = cur.copyWith(favorite: !cur.favorite);
    await _persist();
    notifyListeners();
    unawaited(_syncQuietly(['playback']));
  }

  Future<void> markPlayed(String itemId, bool played) async {
    final cur = cfg.playback[itemId] ?? PlaybackEntry();
    cfg.playback[itemId] = cur.copyWith(played: played);
    await _persist();
    notifyListeners();
    unawaited(_syncQuietly(['playback']));
  }

  Future<void> clearCache() async {
    cfg.libraryIndex = [];
    await _persist(libraryChanged: true);
    notifyListeners();
    unawaited(_syncQuietly(['library_index']));
  }

  /// 把某条影片解析成可直接播放的地址与请求头
  Future<StreamTicket> resolveTicket(LibraryItem item) async {
    final sourceId = item.sourceId;
    if (sourceId.startsWith('server:')) {
      final id = sourceId.substring('server:'.length);
      MediaServer? ms;
      for (final m in cfg.mediaServers) {
        if (m.id == id) ms = m;
      }
      if (ms == null) throw const ServerException('找不到该影片对应的影视服务器');
      return servers.streamTicket(ms, item);
    }
    FileSource? src;
    for (final s in cfg.fileSources) {
      if (s.id == sourceId) src = s;
    }
    if (src == null) throw const StorageException('找不到该影片对应的文件源');
    return storageGateway.streamTicket(src, item);
  }

  List<MediaServer> get enabledServers => cfg.mediaServers.where((m) => m.enabled).toList();

  LibraryItem? itemById(String id) {
    _ensureLibraryCache();
    return _byIdCache[id];
  }

  /// 按需拉取 Emby/Jellyfin Series 占位条目的真实分集并合入媒体库缓存，返回分集列表
  Future<List<LibraryItem>> loadSeriesEpisodes(LibraryItem item) async {
    if (!item.sourceId.startsWith('server:') || !item.path.startsWith('series:')) return const [];
    final sid = item.sourceId.substring('server:'.length);
    MediaServer? ms;
    for (final m in cfg.mediaServers) {
      if (m.id == sid) { ms = m; break; }
    }
    if (ms == null) return const [];
    final rawSeriesId = item.path.substring('series:'.length);
    final eps = await servers.fetchSeriesEpisodes(
      ms,
      rawSeriesId,
      libraryName: item.libraryName,
      libraryOrder: item.libraryOrder,
    );
    if (eps.isEmpty || _disposed) return eps;
    final byId = <String, LibraryItem>{};
    for (final x in cfg.libraryIndex) {
      if (x.id != item.id) byId[x.id] = x;
    }
    for (final ep in eps) {
      byId[ep.id] = ep;
    }
    cfg.libraryIndex = byId.values.toList();
    _cacheSig = null;
    notifyListeners();
    return eps;
  }

  /// 若播放目标是 Series 占位条目，先按需拉取并返回第一集可播放条目
  Future<LibraryItem?> resolvePlayableItem(LibraryItem item) async {
    if (!item.path.startsWith('series:')) return item;
    final eps = await loadSeriesEpisodes(item);
    return eps.isNotEmpty ? eps.first : null;
  }

  /// 打开影片详情页时按需补全 Emby/Jellyfin 剧集分集、演职人员与完整音视频流规格
  Future<void> enrichItemDetail(LibraryItem item) async {
    if (!item.sourceId.startsWith('server:')) return;
    if (item.path.startsWith('series:')) {
      unawaited(loadSeriesEpisodes(item));
    }
    final needCast = item.castMembers == null || item.castMembers!.isEmpty;
    final needSpec = item.mediaInfo == null || item.size <= 0;
    if (!needCast && !needSpec) return;
    final sid = item.sourceId.substring('server:'.length);
    MediaServer? ms;
    for (final m in cfg.mediaServers) {
      if (m.id == sid) { ms = m; break; }
    }
    if (ms == null) return;
    final detail = await servers.fetchItemDetail(ms, item);
    if (detail == null || _disposed) return;
    final target = itemById(item.id) ?? item;
    var changed = false;
    if (detail.castMembers.isNotEmpty) {
      target.castMembers = detail.castMembers;
      target.cast = detail.castMembers.map((c) => c.name).toList();
      changed = true;
    }
    if (detail.mediaInfo != null && !detail.mediaInfo!.isEmpty) {
      target.mediaInfo = detail.mediaInfo;
      changed = true;
    }
    if (detail.size != null && detail.size! > 0 && target.size <= 0) {
      target.size = detail.size!;
      changed = true;
    }
    if (detail.overview != null && detail.overview!.isNotEmpty && (target.overview ?? '').isEmpty) {
      target.overview = detail.overview;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  /// 去重后的全库剧集/电影列表（每部剧只保留 1 条代表项），已缓存
  List<LibraryItem> get dedupedLibrary {
    _ensureLibraryCache();
    return _dedupedCache;
  }

  /// O(1) 获取同剧全部剧集（已按季/集排序）
  List<LibraryItem> siblingEpisodes(LibraryItem live) {
    if (live.kind != 'episode') return const [];
    _ensureLibraryCache();
    final sk = (live.showId ?? '').trim().isNotEmpty ? live.showId!.trim() : live.title.trim();
    final list = _episodesByShowCache['${live.sourceId}\u0000$sk'];
    if (list == null || list.isEmpty) return [live];
    return list;
  }

  /// O(1) 获取某来源的去重电影/剧集数量
  int countKindForSource(String sourceId, String kind) {
    _ensureLibraryCache();
    final c = _sourceCountsCache[sourceId];
    if (c == null) return 0;
    return kind == 'episode' ? c.shows : c.movies;
  }

  /// O(playback.length) 快速获取继续观看列表，避免每次 build 重建 10w+ 哈希表
  List<LibraryItem> continueWatchingFast({int limit = 12}) {
    if (cfg.playback.isEmpty) return const [];
    _ensureLibraryCache();
    final entries = cfg.playback.entries
        .where((e) => e.value.positionMs > 10000 && !e.value.played && _byIdCache.containsKey(e.key))
        .toList();
    entries.sort((a, b) => b.value.positionMs.compareTo(a.value.positionMs));
    return entries.take(limit).map((e) => _byIdCache[e.key]!).toList();
  }

  Future<void> saveNow() async {
    final pending = _saveTimer != null;
    _saveTimer?.cancel();
    _saveTimer = null;
    // 仅存在防抖待落盘的播放进度时才写盘；避免刚进应用立刻退出时无意义地等待磁盘 IO
    if (pending) {
      await _persist();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _saveTimer?.cancel();
    _sessionRetryTimer?.cancel();
    for (final t in _refreshClearTimers.values) {
      t.cancel();
    }
    _refreshClearTimers.clear();
    final waiter = _sessionRetryWaiter;
    if (waiter != null && !waiter.isCompleted) waiter.complete();
    updater.dispose();
    super.dispose();
  }
}
