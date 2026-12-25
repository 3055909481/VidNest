// 客户端配置逻辑：裁剪、同步载荷、云端合并、统计（与 Web config.ts 对齐）
import 'home_sections.dart';
import 'models.dart';

const syncKeys = ['file_sources', 'media_servers', 'library_index', 'preferences', 'playback'];

/// 媒体库索引裁剪：限制条目数与简介长度，避免跨设备同步体积过大
List<LibraryItem> compactIndex(List<LibraryItem> items, {int maxItems = 4000, int maxOverview = 320}) {
  return items.take(maxItems).map((x) {
    final light = LibraryItem.fromJson(x.toJson());
    if ((light.overview ?? '').length > maxOverview) {
      light.overview = light.overview!.substring(0, maxOverview);
    }
    light.cast = null;
    light.genres = null;
    return light;
  }).toList();
}

Map<String, dynamic> syncPayload(ClientConfig cfg, String key) {
  switch (key) {
    case 'file_sources':
      return {'items': cfg.fileSources.where((s) => s.syncEnabled).map((e) => e.toJson()).toList()};
    case 'media_servers':
      return {'items': cfg.mediaServers.where((s) => s.syncEnabled).map((e) => e.toJson()).toList()};
    case 'library_index':
      return {'items': compactIndex(cfg.libraryIndex).map((e) => e.toJson()).toList()};
    case 'preferences':
      return cfg.preferences.toJson();
    case 'playback':
      return {'items': cfg.playback.map((k, v) => MapEntry(k, v.toJson()))};
    default:
      return {};
  }
}

/// 云端配置合并到本地（保留不同步的本地私有项；媒体库按 id 合并）
void applyRemoteConfig(ClientConfig cfg, Map<String, dynamic> row) {
  final key = row['key'] as String? ?? '';
  final payload = row['payload'] is Map ? Map<String, dynamic>.from(row['payload'] as Map) : <String, dynamic>{};
  final rawItems = payload['items'];
  switch (key) {
    case 'file_sources':
      if (rawItems is List) {
        final remote = rawItems.whereType<Map>().map((e) => FileSource.fromJson(Map<String, dynamic>.from(e))).toList();
        cfg.fileSources = [
          ...cfg.fileSources.where((s) => !s.syncEnabled),
          ...remote,
        ];
      }
      break;
    case 'media_servers':
      if (rawItems is List) {
        final remote = rawItems.whereType<Map>().map((e) => MediaServer.fromJson(Map<String, dynamic>.from(e))).toList();
        cfg.mediaServers = [
          ...cfg.mediaServers.where((s) => !s.syncEnabled),
          ...remote,
        ];
      }
      break;
    case 'library_index':
      if (rawItems is List) {
        final merged = <String, LibraryItem>{};
        for (final x in cfg.libraryIndex) {
          merged[x.id] = x;
        }
        for (final e in rawItems.whereType<Map>()) {
          final it = LibraryItem.fromJson(Map<String, dynamic>.from(e));
          merged[it.id] = it;
        }
        cfg.libraryIndex = merged.values.toList();
      }
      break;
    case 'preferences':
      cfg.preferences = Preferences.fromJson({...cfg.preferences.toJson(), ...payload});
      break;
    case 'playback':
      if (payload['items'] is Map) {
        final map = <String, PlaybackEntry>{};
        (payload['items'] as Map).forEach((k, v) {
          if (v is Map) map['$k'] = PlaybackEntry.fromJson(Map<String, dynamic>.from(v));
        });
        cfg.playback = map;
      }
      break;
  }
  final version = row['version'];
  if (version is num && key.isNotEmpty) cfg.versions[key] = version.toInt();
}

/// 继续观看列表：有进度且未看完，按最近更新优先（保持库中原顺序由调用方决定）
List<LibraryItem> continueWatching(ClientConfig cfg, {int limit = 12}) {
  final byId = {for (final it in cfg.libraryIndex) it.id: it};
  final entries = cfg.playback.entries
      .where((e) => e.value.positionMs > 10_000 && !e.value.played && byId.containsKey(e.key))
      .toList();
  entries.sort((a, b) => b.value.positionMs.compareTo(a.value.positionMs));
  return entries.take(limit).map((e) => byId[e.key]!).toList();
}

List<LibraryItem> watchedItems(ClientConfig cfg) =>
    cfg.libraryIndex.where((it) => cfg.playback[it.id]?.played ?? false).toList();

List<LibraryItem> favoriteItems(ClientConfig cfg) =>
    cfg.libraryIndex.where((it) => cfg.playback[it.id]?.favorite ?? false).toList();

int countBySource(ClientConfig cfg, String sourceId) =>
    cfg.libraryIndex.where((x) => x.sourceId == sourceId).length;

int countKindBySource(ClientConfig cfg, String sourceId, String kind) {
  final keys = <String>{};
  for (final x in cfg.libraryIndex) {
    if (x.sourceId == sourceId && x.kind == kind) {
      keys.add(browseKeyOf(x));
    }
  }
  return keys.length;
}

/// 本地持久化存储的键
const cfgStorageKey = 'vidnest_client_config';
const tokenStorageKey = 'vidnest_tokens';
const serverUrlStorageKey = 'vidnest_server_url';
const deviceIdStorageKey = 'vidnest_device_id';

String normalizeServerBase(String raw) {
  var v = raw.trim();
  if (v.isEmpty) return '';
  if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(v)) v = 'http://$v';
  return v.replaceAll(RegExp(r'/+$'), '');
}
