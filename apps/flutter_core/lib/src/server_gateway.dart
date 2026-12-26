// 影视服务器直连：Emby / Jellyfin / Plex（原生 HTTP，对应 Web connectors 的直连路径）
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'catalog.dart';
import 'media_utils.dart';
import 'models.dart';

/// 解码 XML / HTML 实体（含十进制与十六进制数字实体，可还原 emoji 如 &#x1F3E0;）
String decodeXmlEntities(String raw) {
  if (!raw.contains('&')) return raw;
  var out = raw.replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]{1,6});'), (m) {
    final v = int.tryParse(m.group(1)!, radix: 16);
    return v == null || v > 0x10FFFF ? m.group(0)! : String.fromCharCode(v);
  });
  out = out.replaceAllMapped(RegExp(r'&#(\d{1,7});'), (m) {
    final v = int.tryParse(m.group(1)!);
    return v == null || v > 0x10FFFF ? m.group(0)! : String.fromCharCode(v);
  });
  return out
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&amp;', '&');
}

/// 标签归一化：Trim、去空、去重（Emby Tags / Plex Label 共用）
List<String> _normalizeTagList(Object? raw) {
  if (raw is! List) return const [];
  final seen = <String>{};
  final out = <String>[];
  for (final e in raw) {
    final name = (e is Map ? str(e['tag'] ?? e['Tag']) : str(e)).trim();
    if (name.isNotEmpty && seen.add(name)) out.add(name);
  }
  return out;
}

/// 读取条目自带的 Genres 字段（去空去重）
List<String> _rawGenreList(Map<String, dynamic> x) {
  final raw = x['Genres'] ?? x['genres'];
  if (raw is! List) return const [];
  final seen = <String>{};
  final out = <String>[];
  for (final e in raw) {
    final name = str(e).trim();
    if (name.isNotEmpty && seen.add(name)) out.add(name);
  }
  return out;
}

/// 选择服务器展示名：带鉴权的 /System/Info 是 Dashboard 的友好名称（可含 emoji / 特殊字符）；
/// 部分 Emby 版本 / 反代的 /System/Info/Public 会回落主机名（如 这只猫emby），因此 Info 优先、Public 兜底。
String pickServerName(String publicName, String infoName, {String configName = ''}) {
  // Dashboard 的友好服务器名称真正保存在 /System/Configuration.ServerName（可含 emoji），优先它；
  // /System/Info 是派生视图（部分版本/反代只回主机名），最后用 Public 兜底。
  final cfg = decodeXmlEntities(configName).trim();
  if (cfg.isNotEmpty) return cfg;
  final info = decodeXmlEntities(infoName).trim();
  if (info.isNotEmpty) return info;
  return decodeXmlEntities(publicName).trim();
}

class ServerException implements Exception {
  final String message;
  const ServerException(this.message);
  @override
  String toString() => message;
}

class ServerProbeInfo {
  final String protocol;
  final String product;
  final String version;
  final String serverName;
  final int folders;
  final String protocolInfo;
  final String? scheme;
  final int? port;
  final String? path;
  final String? url;
  const ServerProbeInfo({
    required this.protocol,
    required this.product,
    required this.version,
    required this.serverName,
    required this.folders,
    required this.protocolInfo,
    this.scheme,
    this.port,
    this.path,
    this.url,
  });
}

class LibraryImport {
  final MediaServer server;
  final List<LibraryItem> items;
  final List<String> errors;
  /// 本轮拉取失败的媒体库名称：合并时据此保留这些库的历史条目，绝不因单次超时把整个库的分类弄没
  final List<String> failedFolderNames;
  const LibraryImport({required this.server, required this.items, this.errors = const [], this.failedFolderNames = const []});
}

class MediaFolder {
  final String id;
  final String name;
  const MediaFolder(this.id, this.name);
}

/// Emby / Jellyfin Quick Connect 免密登录：电视端展示短码，在已登录的手机/网页端输入即可授权
class QuickConnectChallenge {
  final String code;
  final String secret;
  const QuickConnectChallenge({required this.code, required this.secret});
}

abstract class QuickConnectGateway {
  Future<QuickConnectChallenge> quickConnectInitiate(MediaServer draft);
  Future<bool> quickConnectPoll(MediaServer draft, String secret);
  Future<({String token, String userId})> quickConnectAuthenticate(MediaServer draft, String secret);
}

class EmbyItemDetail {
  final List<CastMember> castMembers;
  final MediaInfo? mediaInfo;
  final int? size;
  final String? overview;
  const EmbyItemDetail({this.castMembers = const [], this.mediaInfo, this.size, this.overview});
}

abstract class MediaServerGateway {
  Future<ServerProbeInfo> test(MediaServer ms);
  Future<LibraryImport> importLibrary(MediaServer ms);
  Future<StreamTicket> streamTicket(MediaServer ms, LibraryItem item);
  Future<EmbyItemDetail?> fetchItemDetail(MediaServer ms, LibraryItem item) async => null;
  Future<List<LibraryItem>> fetchSeriesEpisodes(MediaServer ms, String seriesId, {String? libraryName, int? libraryOrder}) async => const [];
}

/// 纯函数 URL/请求头构造（方便单测）
class MediaServerUrls {
  static const clientName = 'VidHub';
  static const clientVersion = '1.0.0';
  static const defaultDeviceId = 'VidHub-Flutter';

  static String base(MediaServer ms) => serverBaseUrl(ms);

  static String embyAuthorization({String token = '', String deviceId = defaultDeviceId}) {
    final base = 'MediaBrowser Client="$clientName", Device="$clientName", DeviceId="$deviceId", Version="$clientVersion"';
    return token.isEmpty ? base : '$base, Token="$token"';
  }

  static Map<String, String> headers(MediaServer ms, {String token = '', String deviceId = defaultDeviceId}) {
    if (ms.kind == ServerKind.plex) {
      return {
        'X-Application': '$clientName/$clientVersion',
        'Accept': 'application/json',
        if (token.isNotEmpty) 'X-Plex-Token': token,
        'X-Plex-Client-Identifier': deviceId,
        'X-Plex-Product': clientName,
        'X-Plex-Version': clientVersion,
        'X-Plex-Device': clientName,
      };
    }
    return {
      'X-Application': '$clientName/$clientVersion',
      'X-Emby-Authorization': embyAuthorization(token: token, deviceId: deviceId),
      if (token.isNotEmpty) 'X-Emby-Token': token,
      if (token.isNotEmpty) 'Authorization': embyAuthorization(token: token, deviceId: deviceId),
      'Accept': 'application/json',
    };
  }

  static String posterUrl(MediaServer ms, String token, String itemId, {int maxWidth = 900}) {
    final root = base(ms);
    if (ms.kind == ServerKind.plex) {
      return '$root/Items/$itemId/Images/Primary?X-Plex-Token=${Uri.encodeQueryComponent(token)}';
    }
    return '$root/Items/${Uri.encodeComponent(itemId)}/Images/Primary'
        '?api_key=${Uri.encodeQueryComponent(token)}&maxWidth=$maxWidth&quality=92';
  }

  static String backdropUrl(MediaServer ms, String token, String itemId) {
    final root = base(ms);
    if (ms.kind == ServerKind.plex) {
      return '$root/Items/$itemId/Images/Backdrop?X-Plex-Token=${Uri.encodeQueryComponent(token)}';
    }
    return '$root/Items/${Uri.encodeComponent(itemId)}/Images/Backdrop/0'
        '?api_key=${Uri.encodeQueryComponent(token)}';
  }

  /// 直连播放地址：Emby/Jellyfin 用 /Videos/{id}/stream；Plex 用条目 path（Part key）
  static String streamUrl(MediaServer ms, String token, LibraryItem item) {
    final root = base(ms);
    if (ms.kind == ServerKind.plex) {
      final path = item.path.startsWith('/') ? item.path : '/${item.path}';
      return '$root$path?X-Plex-Token=${Uri.encodeQueryComponent(token)}';
    }
    final id = Uri.encodeComponent(item.path);
    final mediaSource = (item.mediaSourceId ?? '').isNotEmpty
        ? '&MediaSourceId=${Uri.encodeQueryComponent(item.mediaSourceId!)}'
        : '';
    return '$root/Videos/$id/stream?Static=true&api_key=${Uri.encodeQueryComponent(token)}$mediaSource';
  }

  /// Emby/Jellyfin 条目分页查询地址（优先用户作用域 /Users/{userId}/Items，兼容 Cuvee / 公益服反代）
  static String itemsPath({
    String? userId,
    String? parentId,
    int start = 0,
    int limit = 500,
    String includeItemTypes = 'Movie,Series',
  }) {
    final q = <String, String>{
      'Recursive': 'true',
      'IncludeItemTypes': includeItemTypes,
      'EnableTotalRecordCount': 'true',
      'Fields': 'Path,MediaSources,Overview,Genres,Tags,ProductionYear,ImageTags',
      'Limit': '$limit',
      'StartIndex': '$start',
      if (parentId != null && parentId.isNotEmpty) 'ParentId': parentId,
    };
    final prefix = (userId != null && userId.isNotEmpty) ? '/Users/${Uri.encodeComponent(userId)}/Items' : '/Items';
    return '$prefix?${q.entries.map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}').join('&')}';
  }

  static String? _normVideoCodec(String raw) {
    final s = raw.trim().toLowerCase();
    if (s.isEmpty) return null;
    if (s == 'hevc' || s == 'h265' || s == 'h.265' || s == 'x265') return 'HEVC';
    if (s == 'h264' || s == 'h.264' || s == 'avc' || s == 'x264') return 'H.264';
    if (s == 'av1') return 'AV1';
    if (s == 'vp9') return 'VP9';
    if (s == 'mpeg4') return 'MPEG-4';
    if (s == 'mpeg2video') return 'MPEG-2';
    return s.toUpperCase();
  }

  static String? _normVideoRange(Map v) {
    final combined = '${str(v['VideoRangeType'])} ${str(v['VideoRange'])} ${str(v['DisplayTitle'])} ${str(v['Title'])}'.toLowerCase();
    if (RegExp(r'dovi|dolby\s*vision|\bdv\b').hasMatch(combined)) return 'Dolby Vision';
    if (RegExp(r'hdr10\+|hdr10plus').hasMatch(combined)) return 'HDR10+';
    if (RegExp(r'hdr10').hasMatch(combined)) return 'HDR10';
    if (RegExp(r'\bhlg\b').hasMatch(combined)) return 'HLG';
    if (RegExp(r'\bhdr\b').hasMatch(combined)) return 'HDR';
    return null;
  }

  static String? _normAudioCodec(Map a) {
    final combined = '${str(a['DisplayTitle'])} ${str(a['Title'])} ${str(a['Profile'])} ${str(a['Codec'])}'.toLowerCase();
    if (combined.contains('atmos')) return 'Dolby Atmos';
    if (RegExp(r'dts[:\s-]*x').hasMatch(combined)) return 'DTS:X';
    if (combined.contains('truehd')) return 'TrueHD';
    if (RegExp(r'dts[-\s]?hd|dtshd').hasMatch(combined)) return 'DTS-HD MA';
    if (RegExp(r'\bdts\b').hasMatch(combined)) return 'DTS';
    if (RegExp(r'eac3|ec-3|ddp|dd\+|dolby\s*digital\s*\+|dolby\s*digital\s*plus').hasMatch(combined)) return 'DD+';
    if (RegExp(r'\bac3\b|dolby\s*digital').hasMatch(combined)) return 'AC3';
    if (combined.contains('flac')) return 'FLAC';
    if (combined.contains('opus')) return 'Opus';
    if (combined.contains('aac')) return 'AAC';
    if (RegExp(r'pcm|lpcm').hasMatch(combined)) return 'PCM';
    if (combined.contains('mp3')) return 'MP3';
    final c = str(a['Codec']).trim().toUpperCase();
    return c.isEmpty ? null : c;
  }

  static String? _normAudioChannels(Map a) {
    final layout = str(a['ChannelLayout']).trim();
    if (RegExp(r'^\d+\.\d+$').hasMatch(layout)) return layout;
    final ch = asInt(a['Channels']);
    if (ch <= 0) return null;
    if (ch >= 8) return '7.1';
    if (ch >= 6) return '5.1';
    if (ch == 2) return '2.0';
    if (ch == 1) return '1.0';
    return '${ch}ch';
  }

  static String? _resolutionFromDims(int? width, int? height) {
    final w = width ?? 0;
    final h = height ?? 0;
    if (w == 0 && h == 0) return null;
    if (h >= 4000 || w >= 7000) return '8K';
    if (h >= 1800 || w >= 3500) return '4K';
    if (h >= 1000 || w >= 1800) return '1080p';
    if (h >= 680 || w >= 1200) return '720p';
    if (h >= 400 || w >= 640) return '480p';
    return '${h > 0 ? h : w}p';
  }

  /// 从 Emby/Jellyfin Item 提取音视频流规格（清晰度/HDR/杜比视界/杜比全景声/编码/声道/码率/封装）
  static MediaInfo? embyMediaInfo(Map<String, dynamic> x) {
    final mediaSources = x['MediaSources'] ?? x['MediaSource'];
    Map? ms0;
    if (mediaSources is List && mediaSources.isNotEmpty && mediaSources.first is Map) {
      ms0 = mediaSources.first as Map;
    }
    final rawStreams = ms0?['MediaStreams'] ?? x['MediaStreams'];
    final streams = rawStreams is List ? rawStreams.whereType<Map>().toList() : const <Map>[];
    Map? video;
    Map? audio;
    for (final s in streams) {
      final t = str(s['Type']);
      if (t == 'Video' && video == null) video = s;
      if (t == 'Audio') {
        if (audio == null || asBool(s['IsDefault'])) {
          if (audio == null || !asBool(audio['IsDefault'])) audio = s;
        }
      }
    }
    final width = video != null && video['Width'] != null ? asInt(video['Width']) : null;
    final height = video != null && video['Height'] != null ? asInt(video['Height']) : null;
    final bitDepthRaw = video != null && video['BitDepth'] != null ? asInt(video['BitDepth']) : 0;
    final bitDepth = bitDepthRaw >= 10 ? bitDepthRaw : null;
    final bitrateRaw = asInt(ms0?['Bitrate']) > 0 ? asInt(ms0?['Bitrate']) : asInt(video?['BitRate']);
    final bitrate = bitrateRaw > 0 ? bitrateRaw : null;
    final rawContainer = str(ms0?['Container']).trim();
    final container = rawContainer.isEmpty ? null : rawContainer.split(',').first.trim().toUpperCase();
    final ticks = asInt(ms0?['RunTimeTicks']) > 0 ? asInt(ms0?['RunTimeTicks']) : asInt(x['RunTimeTicks']);
    final durationMs = ticks > 0 ? (ticks / 10000).round() : null;
    final info = MediaInfo(
      width: (width != null && width > 0) ? width : null,
      height: (height != null && height > 0) ? height : null,
      resolution: _resolutionFromDims(width, height),
      videoCodec: video != null ? _normVideoCodec(str(video['Codec'])) : null,
      videoRange: video != null ? _normVideoRange(video) : null,
      bitDepth: bitDepth,
      audioCodec: audio != null ? _normAudioCodec(audio) : null,
      audioChannels: audio != null ? _normAudioChannels(audio) : null,
      bitrate: bitrate,
      container: (container != null && container.isNotEmpty) ? container : null,
      durationMs: durationMs,
    );
    return info.isEmpty ? null : info;
  }

  /// 映射 Emby People 为结构化演职人员（含头像 URL 与角色）
  static List<CastMember> embyCastMembers(dynamic people, String root, String token) {
    if (people is! List || people.isEmpty) return const [];
    final seen = <String>{};
    final out = <CastMember>[];
    for (final raw in people.whereType<Map>()) {
      final name = str(raw['Name']).trim();
      if (name.isEmpty || !seen.add(name)) continue;
      final type = str(raw['Type']);
      var role = str(raw['Role']).trim();
      if (role.isEmpty) {
        if (type == 'Director') {
          role = '导演';
        } else if (type == 'Writer') {
          role = '编剧';
        }
      }
      final pid = str(raw['Id']).trim();
      final imgTag = str(raw['PrimaryImageTag']).trim();
      final image = (pid.isNotEmpty && imgTag.isNotEmpty)
          ? '$root/Items/${Uri.encodeComponent(pid)}/Images/Primary?tag=${Uri.encodeQueryComponent(imgTag)}&maxWidth=480&quality=90&api_key=${Uri.encodeQueryComponent(token)}'
          : null;
      out.add(CastMember(name: name, role: role.isEmpty ? null : role, image: image));
      if (out.length >= 20) break;
    }
    return out;
  }

  /// 从 Emby/Jellyfin Item JSON 映射为统一 LibraryItem（纯函数，可单测）
  /// [seriesGenres]：Episode 自身未带 Genres 时，用所属 Series 的分类补全（Emby 常见行为）
  static LibraryItem? embyItemToLibraryItem(MediaServer ms, String token, Map<String, dynamic> x,
      {List<String>? seriesGenres}) {
    final id = str(x['Id'] ?? x['id']);
    if (id.isEmpty) return null;
    final type = str(x['Type'] ?? x['type']);
    if (type.isNotEmpty && type != 'Movie' && type != 'Series' && type != 'Episode') return null;
    final isSeries = type == 'Series';
    final isEpisode = type == 'Episode';
    final isShow = isSeries || isEpisode;
    final name = str(x['Name'] ?? x['name']);
    final seriesName = isSeries ? name : str(x['SeriesName'] ?? x['seriesName']);
    final seriesId = isSeries ? id : str(x['SeriesId'] ?? x['seriesId']);
    final seriesTag = str(x['SeriesPrimaryImageTag'] ?? x['seriesPrimaryImageTag']);
    final episodeNo = isEpisode ? asInt(x['IndexNumber']) : 0;
    final int? seasonNo = isEpisode && x['ParentIndexNumber'] != null ? asInt(x['ParentIndexNumber']) : null;
    final mediaSources = x['MediaSources'] ?? x['MediaSource'];
    Map? firstMs;
    String? mediaSourceId;
    if (mediaSources is List && mediaSources.isNotEmpty && mediaSources.first is Map) {
      firstMs = mediaSources.first as Map;
      mediaSourceId = str(firstMs['Id']);
    }
    final fileSize = asInt(firstMs?['Size']) > 0 ? asInt(firstMs?['Size']) : asInt(x['Size']);
    final backdropTags = x['BackdropImageTags'];
    final hasBackdrop = backdropTags is List && backdropTags.isNotEmpty;
    final parentBackdropTags = x['ParentBackdropImageTags'];
    final hasParentBackdrop = parentBackdropTags is List && parentBackdropTags.isNotEmpty;
    final parentBackdropId = str(x['ParentBackdropItemId'] ?? x['parentBackdropItemId']);
    final root = base(ms);
    // 剧集优先用所属 Series 的竖版海报，而不是单集截图
    final posterId = isEpisode && seriesId.isNotEmpty ? seriesId : id;
    final posterTag = isEpisode && seriesId.isNotEmpty && seriesTag.isNotEmpty
        ? '&tag=${Uri.encodeQueryComponent(seriesTag)}'
        : '';
    final primaryPoster = '$root/Items/${Uri.encodeComponent(posterId)}/Images/Primary'
        '?api_key=${Uri.encodeQueryComponent(token)}&maxWidth=900&quality=92$posterTag';
    // 高清 Hero 图：优先条目自身 Backdrop，其次剧集父级 Backdrop（直出原图+tag）；都没有则回退高清竖版海报
    final backdropId = hasBackdrop
        ? id
        : (hasParentBackdrop ? (parentBackdropId.isNotEmpty ? parentBackdropId : seriesId) : '');
    final backdropTag = hasBackdrop
        ? str(backdropTags.first)
        : (hasParentBackdrop ? str(parentBackdropTags.first) : '');
    final bdTagParam = backdropTag.isNotEmpty ? '&tag=${Uri.encodeQueryComponent(backdropTag)}' : '';
    final backdrop = backdropId.isNotEmpty
        ? '$root/Items/${Uri.encodeComponent(backdropId)}/Images/Backdrop/0'
            '?api_key=${Uri.encodeQueryComponent(token)}$bdTagParam'
        : '$root/Items/${Uri.encodeComponent(posterId)}/Images/Primary'
            '?api_key=${Uri.encodeQueryComponent(token)}&maxWidth=2560&quality=95$posterTag';
    // 服务端明确返回了 ImageTags 且无 Primary 图时，直接用宽图兜底，避免请求必 404 的 Images/Primary
    final imageTags = x['ImageTags'];
    final explicitNoPrimary = imageTags is Map &&
        str(imageTags['Primary'] ?? imageTags['primary']).isEmpty &&
        !(isEpisode && seriesTag.isNotEmpty);
    final poster = explicitNoPrimary ? backdrop : primaryPoster;
    final overview = str(x['Overview'] ?? x['overview']).trim();
    final rawGenres = x['Genres'] ?? x['genres'];
    final ownGenres = rawGenres is List
        ? rawGenres.map((e) => str(e).trim()).where((e) => e.isNotEmpty)
        : const Iterable<String>.empty();
    final genres = <String>{
      ...ownGenres,
      if (seriesGenres != null) ...seriesGenres.map((e) => e.trim()).where((e) => e.isNotEmpty),
    }.toList();
    final tags = _normalizeTagList(x['Tags'] ?? x['tags']);
    final title = isShow && seriesName.isNotEmpty ? seriesName : (name.isNotEmpty ? name : seriesName);
    final kind = isShow ? 'episode' : 'movie';
    final rawPathName = str(x['Path'] ?? x['path']).split(RegExp(r'[/\\]')).last;
    final parsed = parseVideoName(rawPathName.isNotEmpty ? rawPathName : (name.isEmpty ? title : name));
    final showKey = seriesId.isNotEmpty ? seriesId : seriesName;
    return LibraryItem(
      id: 'server:${ms.id}:$id',
      sourceId: 'server:${ms.id}',
      path: isSeries ? 'series:$id' : id,
      name: isSeries ? (name.isNotEmpty ? name : id) : (rawPathName.isNotEmpty ? rawPathName : (name.isEmpty ? title : name)),
      size: fileSize,
      kind: kind,
      title: title.isNotEmpty ? title : parsed.title,
      year: x['ProductionYear'] == null ? null : asInt(x['ProductionYear']),
      season: isEpisode ? (seasonNo ?? parsed.season ?? 1) : (isSeries ? 1 : null),
      episode: isEpisode ? (episodeNo > 0 ? episodeNo : parsed.episode) : (isSeries ? 0 : null),
      seriesTitle: isShow && seriesName.isNotEmpty ? seriesName : null,
      episodeTitle: isEpisode && name.isNotEmpty ? name : null,
      showId: isShow && showKey.isNotEmpty ? 'server:${ms.id}:$showKey' : null,
      poster: poster,
      backdrop: backdrop,
      overview: overview.isEmpty ? null : overview,
      rating: asDouble(x['CommunityRating']),
      genres: genres.isEmpty ? null : genres,
      tags: tags.isEmpty ? null : tags,
      mediaInfo: embyMediaInfo(x),
      addedAt: DateTime.now().millisecondsSinceEpoch,
      mediaSourceId: mediaSourceId,
    );
  }

  /// Plex `/library/sections/{key}/all` 的 Metadata 映射（纯函数）
  static LibraryItem? plexItemToLibraryItem(MediaServer ms, String token, Map<String, dynamic> x) {
    final ratingKey = str(x['ratingKey'] ?? x['key']);
    final media = x['Media'];
    String? partKey;
    int size = 0;
    if (media is List && media.isNotEmpty && media.first is Map) {
      final parts = (media.first as Map)['Part'];
      if (parts is List && parts.isNotEmpty && parts.first is Map) {
        partKey = str((parts.first as Map)['key']);
        size = asInt((parts.first as Map)['size']);
      }
    }
    if (ratingKey.isEmpty || partKey == null || partKey.isEmpty) return null;
    final title = str(x['title'] ?? x['titleSort']);
    final type = str(x['type']);
    final isEpisode = type == 'episode';
    final thumb = str(x['thumb']);
    final grandThumb = str(x['grandparentThumb']);
    final posterThumb = isEpisode && grandThumb.isNotEmpty ? grandThumb : thumb;
    final art = str(x['art']);
    final grandArt = str(x['grandparentArt']);
    final backdropArt = art.isNotEmpty ? art : grandArt;
    final rawGenre = x['Genre'] ?? x['genre'];
    final pGenres = rawGenre is List
        ? rawGenre
            .map((e) => e is Map ? str(e['tag']).trim() : str(e).trim())
            .where((e) => e.isNotEmpty)
            .toSet()
            .toList()
        : <String>[];
    final tags = _normalizeTagList(x['Label'] ?? x['label']);
    final root = base(ms);
    final parsed = parseVideoName(title);
    final showKey = str(x['grandparentRatingKey']).isNotEmpty
        ? str(x['grandparentRatingKey'])
        : str(x['grandparentTitle']);
    return LibraryItem(
      id: 'server:${ms.id}:$ratingKey',
      sourceId: 'server:${ms.id}',
      path: partKey,
      name: title,
      size: size,
      kind: isEpisode ? 'episode' : 'movie',
      title: title.isNotEmpty ? title : parsed.title,
      year: x['year'] == null ? parsed.year : asInt(x['year']),
      season: isEpisode ? (asInt(x['parentIndex'], 1)) : null,
      episode: isEpisode ? (asInt(x['index']) > 0 ? asInt(x['index']) : parsed.episode) : null,
      showId: isEpisode && showKey.isNotEmpty ? 'server:${ms.id}:$showKey' : null,
      poster: posterThumb.isNotEmpty ? '$root$posterThumb?X-Plex-Token=${Uri.encodeQueryComponent(token)}' : null,
      backdrop: backdropArt.isNotEmpty ? '$root$backdropArt?X-Plex-Token=${Uri.encodeQueryComponent(token)}' : null,
      overview: str(x['summary']).trim().isEmpty ? null : str(x['summary']).trim(),
      rating: asDouble(x['rating']),
      genres: pGenres.isEmpty ? null : pGenres,
      tags: tags.isEmpty ? null : tags,
      addedAt: DateTime.now().millisecondsSinceEpoch,
    );
  }
}

class ServerImportProgress {
  final int doneFolders;
  final int totalFolders;
  final int loadedItems;
  final double partialFolders;
  final String currentFolder;
  final int folderLoaded;
  final int folderTotal;
  const ServerImportProgress({
    required this.doneFolders,
    required this.totalFolders,
    required this.loadedItems,
    this.partialFolders = 0,
    this.currentFolder = '',
    this.folderLoaded = 0,
    this.folderTotal = 0,
  });
  int get percent {
    if (totalFolders <= 0) return 5;
    return (((doneFolders + partialFolders) / totalFolders) * 100).round().clamp(5, 96);
  }
}

class _Ctx {
  MediaServer server;
  String token;
  String userId;
  String protocol;
  String product;
  String version;
  String serverName;
  List<MediaFolder> folders;
  _Ctx(this.server, this.token, this.userId, this.protocol, this.product, this.version, this.serverName, this.folders);
}

class HttpMediaServerGateway implements MediaServerGateway, QuickConnectGateway {
  final http.Client _client;
  final String deviceId;
  final Map<String, EmbyItemDetail> _detailCache = {};
  HttpMediaServerGateway({http.Client? client, this.deviceId = MediaServerUrls.defaultDeviceId}) : _client = client ?? http.Client();

  @override
  Future<EmbyItemDetail?> fetchItemDetail(MediaServer ms, LibraryItem item) async {
    if (ms.kind == ServerKind.plex || ms.kind == ServerKind.custom) return null;
    final token = (ms.token ?? '').trim();
    if (token.isEmpty || item.path.isEmpty) return null;
    final cacheKey = '${ms.id}:${item.path}';
    final cached = _detailCache[cacheKey];
    if (cached != null) return cached;
    try {
      final root = MediaServerUrls.base(ms);
      final headers = MediaServerUrls.headers(ms, token: token, deviceId: deviceId);
      final uid = (ms.userId ?? '').trim();
      Future<Map<String, dynamic>?> fetchOne(String id) async {
        const q = 'Fields=People,MediaSources,Overview';
        final urls = <String>[
          if (uid.isNotEmpty) '$root/Users/${Uri.encodeComponent(uid)}/Items/${Uri.encodeComponent(id)}?$q',
          '$root/Items?Ids=${Uri.encodeComponent(id)}&$q',
        ];
        for (final url in urls) {
          try {
            final r = await _send(url, headers: headers, timeout: const Duration(seconds: 12));
            if (r.statusCode < 200 || r.statusCode >= 300) continue;
            final j = await _json(r, '读取影片详情');
            if (j['Items'] is List && (j['Items'] as List).isNotEmpty && (j['Items'] as List).first is Map) {
              return Map<String, dynamic>.from((j['Items'] as List).first as Map);
            }
            if (str(j['Id']).isNotEmpty) return j;
          } catch (_) {}
        }
        return null;
      }

      final realPathId = item.path.startsWith('series:') ? item.path.substring('series:'.length) : item.path;
      final raw = await fetchOne(realPathId);
      if (raw == null) return null;
      var castMembers = MediaServerUrls.embyCastMembers(raw['People'], root, token);
      final rawSeriesId = str(raw['SeriesId']).trim().isNotEmpty
          ? str(raw['SeriesId']).trim()
          : ((item.showId ?? '').startsWith('${item.sourceId}:')
              ? item.showId!.substring(item.sourceId.length + 1)
              : '');
      if (castMembers.isEmpty && rawSeriesId.isNotEmpty && rawSeriesId != realPathId) {
        final parent = await fetchOne(rawSeriesId);
        if (parent != null) {
          castMembers = MediaServerUrls.embyCastMembers(parent['People'], root, token);
        }
      }
      final mediaSources = raw['MediaSources'] ?? raw['MediaSource'];
      int? size;
      if (mediaSources is List && mediaSources.isNotEmpty && mediaSources.first is Map) {
        final s = asInt((mediaSources.first as Map)['Size']);
        if (s > 0) size = s;
      }
      final overview = str(raw['Overview']).trim();
      final detail = EmbyItemDetail(
        castMembers: castMembers,
        mediaInfo: MediaServerUrls.embyMediaInfo(raw),
        size: size,
        overview: overview.isEmpty ? null : overview,
      );
      _detailCache[cacheKey] = detail;
      return detail;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<LibraryItem>> fetchSeriesEpisodes(
    MediaServer ms,
    String seriesId, {
    String? libraryName,
    int? libraryOrder,
  }) async {
    if (ms.kind == ServerKind.plex || ms.kind == ServerKind.custom) return const [];
    final cleanId = seriesId.startsWith('series:') ? seriesId.substring('series:'.length).trim() : seriesId.trim();
    final token = (ms.token ?? '').trim();
    if (cleanId.isEmpty || token.isEmpty) return const [];
    final root = MediaServerUrls.base(ms);
    final headers = MediaServerUrls.headers(ms, token: token, deviceId: deviceId);
    final uid = (ms.userId ?? '').trim();
    const fields = 'Path,MediaSources,Overview,Genres,Tags,ProductionYear,ImageTags';
    final urls = <String>[
      '$root/Shows/${Uri.encodeComponent(cleanId)}/Episodes?${uid.isNotEmpty ? 'UserId=${Uri.encodeComponent(uid)}&' : ''}Fields=$fields',
      if (uid.isNotEmpty)
        '$root/Users/${Uri.encodeComponent(uid)}/Items?ParentId=${Uri.encodeComponent(cleanId)}&Recursive=true&IncludeItemTypes=Episode&Fields=$fields&Limit=500',
      '$root/Items?ParentId=${Uri.encodeComponent(cleanId)}&Recursive=true&IncludeItemTypes=Episode&Fields=$fields&Limit=500',
    ];
    for (final url in urls) {
      try {
        final r = await _send(url, headers: headers, timeout: const Duration(seconds: 25));
        if (r.statusCode < 200 || r.statusCode >= 300) continue;
        final j = await _json(r, '读取剧集分集');
        final list = j['Items'];
        if (list is! List || list.isEmpty) continue;
        final out = <LibraryItem>[];
        for (final e in list.whereType<Map>()) {
          final map = Map<String, dynamic>.from(e);
          map['Type'] = 'Episode';
          if (str(map['SeriesId'] ?? map['seriesId']).isEmpty) map['SeriesId'] = cleanId;
          final it = MediaServerUrls.embyItemToLibraryItem(ms, token, map);
          if (it != null) {
            if (libraryName != null && libraryName.isNotEmpty) it.libraryName = libraryName;
            if (libraryOrder != null) it.libraryOrder = libraryOrder;
            out.add(it);
          }
        }
        if (out.isNotEmpty) return out;
      } catch (_) {
        continue;
      }
    }
    return const [];
  }

  @override
  Future<ServerProbeInfo> test(MediaServer ms) async {
    final ctx = await _prepare(ms);
    return ServerProbeInfo(
      protocol: ctx.protocol,
      product: ctx.product,
      version: ctx.version,
      serverName: ctx.serverName,
      folders: ctx.folders.length,
      protocolInfo: '${ctx.product}${ctx.version.isNotEmpty ? ' ${ctx.version}' : ''}'.trim(),
      scheme: ctx.server.scheme,
      port: ctx.server.port,
      path: ctx.server.path ?? '',
      url: MediaServerUrls.base(ctx.server),
    );
  }

  @override
  Future<LibraryImport> importLibrary(MediaServer ms) => importLibraryWithProgress(ms);

  /// 带实时分页与媒体库级进度回调的导入（供移动端/TV 端卡片进度条实时展示）
  Future<LibraryImport> importLibraryWithProgress(
    MediaServer ms, {
    void Function(ServerImportProgress)? onProgress,
  }) async {
    final ctx = await _prepare(ms);
    final seen = <String>{};
    final items = <LibraryItem>[];
    final errors = <String>[];
    final failedFolderNames = <String>[];
    final folders = ctx.folders.isEmpty ? [const MediaFolder('', '')] : ctx.folders;
    var doneFolders = 0;
    var completedItems = 0;
    final inFlight = <int, ({String name, int loaded, int total})>{};

    void emitProgress({String currentFolder = '', int folderLoaded = 0, int folderTotal = 0}) {
      if (onProgress == null) return;
      var inFlightItems = 0;
      var partial = 0.0;
      for (final st in inFlight.values) {
        inFlightItems += st.loaded;
        if (st.total > 0) partial += (st.loaded / st.total).clamp(0.0, 0.99);
      }
      onProgress(ServerImportProgress(
        doneFolders: doneFolders,
        totalFolders: folders.length,
        loadedItems: completedItems + inFlightItems,
        partialFolders: partial,
        currentFolder: currentFolder,
        folderLoaded: folderLoaded,
        folderTotal: folderTotal,
      ));
    }

    emitProgress();
    // 各媒体库并发拉取（上限 4 路，降低大服务器多库分页往返总时长，减少单库 15s/30s 超时的概率）
    const concurrency = 4;
    for (var base = 0; base < folders.length; base += concurrency) {
      final end = (base + concurrency < folders.length) ? base + concurrency : folders.length;
      final slice = folders.sublist(base, end);
      final batches = await Future.wait(slice.asMap().entries.map((entry) async {
        final fIdx = base + entry.key;
        final folder = entry.value;
        try {
          final batch = ctx.protocol == 'plex'
              ? await _fetchPlexItems(ctx, folder)
              : await _fetchEmbyItems(ctx, folder, onPage: (loaded, total) {
                  inFlight[fIdx] = (name: folder.name, loaded: loaded, total: total);
                  emitProgress(currentFolder: folder.name, folderLoaded: loaded, folderTotal: total);
                });
          inFlight.remove(fIdx);
          doneFolders += 1;
          completedItems += batch.length;
          emitProgress(currentFolder: folder.name);
          return (ok: true, folder: folder, batch: batch);
        } catch (e) {
          inFlight.remove(fIdx);
          doneFolders += 1;
          emitProgress(currentFolder: folder.name);
          return (ok: false, folder: folder, batch: const <LibraryItem>[]);
        }
      }));
      for (final b in batches) {
        final folder = b.folder;
        if (!b.ok) {
          // 记录失败的具体库名（存于 errors 供展示，failedFolderNames 供上层精确保留该库旧条目）
          errors.add('${folder.name.isEmpty ? '默认媒体库' : folder.name}：读取超时或暂时失败');
          failedFolderNames.add(folder.name);
          continue;
        }
        for (final it in b.batch) {
          if (folder.name.isNotEmpty) {
            it.libraryName = folder.name;
            it.libraryOrder = folders.indexOf(folder);
          }
          if (seen.add(it.id)) {
            items.add(it);
          }
        }
      }
    }
    if (items.isEmpty && errors.isNotEmpty) {
      throw ServerException('所有媒体库读取失败：${errors.first}');
    }
    final updated = ctx.server.copyWith(
      token: ctx.token,
      userId: ctx.userId,
      serverName: ctx.serverName.isNotEmpty ? ctx.serverName : ctx.server.serverName,
    );
    return LibraryImport(server: updated, items: items, errors: errors, failedFolderNames: failedFolderNames);
  }

  // ---------- Emby / Jellyfin Quick Connect 免密登录 ----------
  Map<String, String> _qcHeaders(MediaServer ms) => {
        ...MediaServerUrls.headers(ms, deviceId: deviceId),
        'Content-Type': 'application/json',
      };

  @override
  Future<QuickConnectChallenge> quickConnectInitiate(MediaServer draft) async {
    final base = MediaServerUrls.base(draft);
    final r = await _send('$base/QuickConnect/Initiate',
        method: 'POST', headers: _qcHeaders(draft), body: const <String, dynamic>{});
    if (r.statusCode == 404 || r.statusCode == 501) {
      throw const ServerException('服务器未开启 Quick Connect（Jellyfin 需在后台「常规」里启用；老版本 Emby 可能不支持）');
    }
    final j = await _json(r, '发起 Quick Connect');
    final code = str(j['Code']).trim();
    final secret = str(j['Secret']).trim();
    if (code.isEmpty || secret.isEmpty) {
      throw const ServerException('服务器未返回 Quick Connect 配对码（可能不支持该登录方式）');
    }
    return QuickConnectChallenge(code: code, secret: secret);
  }

  @override
  Future<bool> quickConnectPoll(MediaServer draft, String secret) async {
    final base = MediaServerUrls.base(draft);
    final r = await _send(
      '$base/QuickConnect/Connect?secret=${Uri.encodeQueryComponent(secret)}',
      headers: MediaServerUrls.headers(draft, deviceId: deviceId),
    );
    if (r.statusCode == 404) throw const ServerException('Quick Connect 会话已失效，请重新获取配对码');
    final j = await _json(r, '检查 Quick Connect 状态');
    return asBool(j['Authenticated']);
  }

  @override
  Future<({String token, String userId})> quickConnectAuthenticate(MediaServer draft, String secret) async {
    final base = MediaServerUrls.base(draft);
    final r = await _send('$base/Users/AuthenticateWithQuickConnect',
        method: 'POST', headers: _qcHeaders(draft), body: {'Secret': secret});
    final j = await _json(r, 'Quick Connect 登录');
    final token = str(j['AccessToken']).trim();
    final user = j['User'];
    final userId = user is Map ? str(user['Id']).trim() : '';
    if (token.isEmpty) throw const ServerException('Quick Connect 登录失败：服务器未返回访问令牌');
    return (token: token, userId: userId);
  }

  @override
  Future<StreamTicket> streamTicket(MediaServer ms, LibraryItem item) async {
    String token = ms.token ?? '';
    if (ms.kind != ServerKind.plex && token.isEmpty) {
      final ctx = await _prepare(ms);
      token = ctx.token;
    }
    if (token.isEmpty) throw const ServerException('服务器尚未登录，请到「影视服务器」页刷新一次');
    return StreamTicket(
      url: MediaServerUrls.streamUrl(ms, token, item),
      headers: {
        'X-Application': '${MediaServerUrls.clientName}/${MediaServerUrls.clientVersion}',
        if (ms.kind == ServerKind.plex) 'X-Plex-Token': token else 'X-Emby-Token': token,
      },
    );
  }

  // ---------- 内部实现 ----------
  Future<_Ctx> _prepare(MediaServer ms) async {
    if (ms.kind == ServerKind.custom) {
      throw const ServerException('自定义适配器为高级功能：请在 Windows 客户端配置后通过云端同步使用');
    }
    if (ms.kind == ServerKind.plex) return _preparePlex(ms);
    return _prepareEmby(ms);
  }

  String _rateLimitMessage(int status, http.Response res) {
    final ra = res.headers['retry-after'];
    final sec = int.tryParse(ra ?? '') ?? 10;
    if (status == 429) {
      return '请求过于频繁（HTTP 429），已进入冷却，约 ${sec.clamp(1, 600)} 秒后解除；'
          '这通常是共享库对陌生客户端的风控，请降低刷新频率或稍后再试';
    }
    return '服务器暂不可用（HTTP $status），请稍后再试';
  }

  Never _fail(http.Response res, String what) {
    final status = res.statusCode;
    if (status == 429 || status == 503) throw ServerException(_rateLimitMessage(status, res));
    if (status == 401) throw ServerException('$what：认证失败（401），用户名密码或密钥无效');
    if (status == 403) throw ServerException('$what：没有权限（403），请确认账号可访问该媒体库');
    if (status == 404) throw ServerException('$what：接口不存在（404），请检查地址、端口与反代路径');
    final body = res.body.trim();
    throw ServerException('$what：HTTP $status${body.isEmpty ? '' : ' · ${body.length > 120 ? body.substring(0, 120) : body}'}');
  }

  Future<Map<String, dynamic>> _json(http.Response res, String what) {
    if (res.statusCode < 200 || res.statusCode >= 300) _fail(res, what);
    if (res.body.isEmpty) return Future.value(<String, dynamic>{});
    try {
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      if (decoded is Map) return Future.value(Map<String, dynamic>.from(decoded));
      return Future.value(<String, dynamic>{});
    } catch (_) {
      throw ServerException('$what：服务器返回的不是 JSON（可能地址指向了网页而不是 API）');
    }
  }

  Future<http.Response> _send(String url, {String method = 'GET', Map<String, String> headers = const {}, Object? body, Duration timeout = const Duration(seconds: 15)}) async {
    try {
      final uri = Uri.parse(url);
      http.Response res;
      if (method == 'POST') {
        res = await _client.post(uri, headers: headers, body: body == null ? '{}' : jsonEncode(body)).timeout(timeout);
      } else {
        res = await _client.get(uri, headers: headers).timeout(timeout);
      }
      return res;
    } on ServerException {
      rethrow;
    } catch (e) {
      final msg = '$e';
      if (msg.contains('TimeoutException')) throw const ServerException('连接超时：请检查地址、端口与局域网连接');
      throw ServerException('无法连接服务器：请检查地址、端口与网络（$msg）');
    }
  }

  /// 生成 Emby/Jellyfin 候选地址列表：仅填域名时自动探测 HTTPS 443 / HTTP 8096 / HTTPS 8920 / HTTP 80 与 /emby 反代路径
  List<MediaServer> _embyCandidates(MediaServer ms) {
    final cleanHost = ms.host
        .trim()
        .replaceFirst(RegExp(r'^https?://', caseSensitive: false), '')
        .split('/')
        .first
        .replaceFirst(RegExp(r':\d+$'), '')
        .trim();
    if (cleanHost.isEmpty) return [ms];
    final cleanPath = (ms.path ?? '').replaceAll(RegExp(r'^/+|/+$'), '');
    final list = <MediaServer>[];
    final seen = <String>{};
    void push(String scheme, int port, String path) {
      final cand = ms.copyWith(host: cleanHost, scheme: scheme, port: port, path: path);
      final u = MediaServerUrls.base(cand);
      if (seen.add(u)) list.add(cand);
    }
    final origScheme = ms.scheme == 'https' ? 'https' : 'http';
    final origPort = ms.port > 0 ? ms.port : (origScheme == 'https' ? 443 : 8096);
    final isDomain = cleanHost.contains('.') &&
        !RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(cleanHost) &&
        !cleanHost.endsWith('.local') &&
        cleanHost != 'localhost';
    if (isDomain && origScheme == 'http' && origPort == 8096 && cleanPath.isEmpty) {
      push('https', 443, '');
      push(origScheme, origPort, cleanPath);
    } else {
      push(origScheme, origPort, cleanPath);
    }
    push('https', 443, cleanPath);
    push('http', 8096, cleanPath);
    push('https', 8920, cleanPath);
    push('http', 80, cleanPath);
    if (cleanPath.isNotEmpty) {
      push(origScheme, origPort, '');
      push('https', 443, '');
    } else if (ms.kind == ServerKind.emby || ms.kind == ServerKind.other) {
      push('https', 443, 'emby');
      push('http', 8096, 'emby');
    }
    return list;
  }

  Future<_Ctx> _prepareEmby(MediaServer ms) async {
    final kindJellyfin = ms.kind == ServerKind.jellyfin;
    String product = kindJellyfin ? 'Jellyfin Server' : 'Emby Server';
    String version = '';
    String serverName = '';

    // 并发免鉴权自动探测：识别可用协议（HTTP/HTTPS）、端口与反代路径，同时读取 ProductName / ServerName
    final candidates = _embyCandidates(ms);
    MediaServer activeMs = candidates.first;
    final probeHeaders = MediaServerUrls.headers(ms, deviceId: deviceId);
    final probeResults = await Future.wait<({MediaServer cand, Map<String, dynamic>? info})>(
      candidates.map((cand) async {
        try {
          final candBase = MediaServerUrls.base(cand);
          final r = await _send('$candBase/System/Info/Public', headers: probeHeaders, timeout: const Duration(seconds: 5));
          if (r.statusCode >= 200 && r.statusCode < 300) {
            final j = await _json(r, '探测服务器');
            if (j.containsKey('ServerName') || j.containsKey('ProductName') || j.containsKey('Version') || j.containsKey('Id')) {
              return (cand: cand, info: j);
            }
          }
        } catch (_) {}
        return (cand: cand, info: null);
      }),
    );
    for (final hit in probeResults) {
      if (hit.info != null) {
        activeMs = hit.cand;
        final j = hit.info!;
        product = str(j['ProductName'], product);
        version = str(j['Version'], version);
        serverName = decodeXmlEntities(str(j['ServerName'], serverName)).trim();
        break;
      }
    }

    final base = MediaServerUrls.base(activeMs);
    final isJellyfin = kindJellyfin || product.toLowerCase().contains('jellyfin');

    String token = (activeMs.token ?? '').trim();
    String userId = (activeMs.userId ?? '').trim();
    if (token.isEmpty) {
      final username = (activeMs.username ?? '').trim();
      final password = activeMs.password ?? '';
      if (username.isEmpty && password.isEmpty) {
        throw const ServerException('请填写用户名与密码');
      }
      final headers = {...MediaServerUrls.headers(activeMs, deviceId: deviceId), 'Content-Type': 'application/json'};
      final r = await _send('$base/Users/AuthenticateByName', method: 'POST', headers: headers,
          body: {'Username': username, 'Pw': password});
      if (r.statusCode < 200 || r.statusCode >= 300) _fail(r, '登录失败');
      final j = await _json(r, '登录失败');
      token = str(j['AccessToken']);
      final user = j['User'];
      if (user is Map) userId = str(user['Id']);
      if (token.isEmpty) throw const ServerException('登录失败：服务器未返回访问令牌');
    }

    // 用令牌读取系统信息，确认令牌有效并补全服务器名称（Info 的友好名称优先于 Public）
    var infoName = '';
    try {
      final r = await _send('$base/System/Info', headers: MediaServerUrls.headers(activeMs, token: token, deviceId: deviceId));
      if (r.statusCode >= 200 && r.statusCode < 300) {
        final j = await _json(r, '读取服务器信息');
        infoName = str(j['ServerName'], str(j['FriendlyName'])).trim();
        version = version.isNotEmpty ? version : str(j['Version']);
        product = str(j['ProductName'], product);
      } else if (r.statusCode == 401) {
        _fail(r, '验证令牌');
      }
    } catch (e) {
      if (e is ServerException && e.message.contains('401')) rethrow;
    }
    var configName = '';
    try {
      final r = await _send('$base/System/Configuration', headers: MediaServerUrls.headers(activeMs, token: token, deviceId: deviceId));
      if (r.statusCode >= 200 && r.statusCode < 300) {
        final j = await _json(r, '读取服务器配置');
        configName = str(j['ServerName']);
      }
    } catch (_) {}
    serverName = pickServerName(serverName, infoName, configName: configName);

    if (userId.isEmpty) {
      try {
        final r = await _send('$base/Users', headers: MediaServerUrls.headers(activeMs, token: token, deviceId: deviceId));
        if (r.statusCode >= 200 && r.statusCode < 300) {
          final j = await _json(r, '读取用户列表');
          final list = j['Items'] ?? j;
          if (list is List && list.isNotEmpty && list.first is Map) {
            userId = str((list.first as Map)['Id']);
          }
        }
      } catch (_) {}
    }

    final folders = <MediaFolder>[];
    final auth = MediaServerUrls.headers(activeMs, token: token, deviceId: deviceId);
    // 优先用用户实际可见的 /UserViews（与 VidHub 及用户看到的媒体库列表一致），再回退物理 /Library/MediaFolders
    final folderUrls = <String>[
      if (userId.isNotEmpty) '$base/Users/${Uri.encodeComponent(userId)}/Views',
      if (userId.isNotEmpty) '$base/UserViews?userId=${Uri.encodeQueryComponent(userId)}',
      '$base/UserViews',
      '$base/Library/MediaFolders',
    ];
    for (final url in folderUrls) {
      try {
        final r = await _send(url, headers: auth);
        if (r.statusCode != 200) continue;
        final j = await _json(r, '读取媒体库列表');
        final items = j['Items'];
        if (items is List && items.isNotEmpty) {
          for (final it in items.whereType<Map>()) {
            final ct = str(it['CollectionType'] ?? it['collectionType']).toLowerCase();
            if (ct == 'playlists') continue; // 播放列表不是媒体库
            final id = str(it['Id'] ?? it['id']);
            final name = str(it['Name'] ?? it['name']);
            if (id.isNotEmpty) folders.add(MediaFolder(id, name.isEmpty ? '媒体库' : name));
          }
          if (folders.isNotEmpty) break;
        }
      } catch (_) {
        continue;
      }
    }

    return _Ctx(
      activeMs,
      token,
      userId,
      isJellyfin ? 'jellyfin' : 'emby',
      product,
      version,
      serverName,
      folders,
    );
  }

  Future<_Ctx> _preparePlex(MediaServer ms) async {
    final base = MediaServerUrls.base(ms);
    final token = (ms.token ?? '').trim();
    if (token.isEmpty) {
      throw const ServerException('Plex 必须填写 X-Plex-Token（在 plex.tv/web 打开影片的「查看 XML」，URL 里 X-Plex-Token= 即为令牌）');
    }
    final headers = MediaServerUrls.headers(ms, token: token, deviceId: deviceId);
    String serverName = '';
    String version = '';
    try {
      final r = await _send('$base/identity', headers: headers);
      if (r.statusCode >= 200 && r.statusCode < 300) {
        final body = r.body;
        final name = RegExp(r'friendlyName="([^"]*)"').firstMatch(body)?.group(1);
        final ver = RegExp(r'version="([^"]*)"').firstMatch(body)?.group(1);
        serverName = decodeXmlEntities(name ?? '').trim();
        version = ver ?? '';
      } else if (r.statusCode == 401) {
        _fail(r, '验证 X-Plex-Token');
      }
    } catch (e) {
      if (e is ServerException && e.message.contains('401')) rethrow;
    }

    final folders = <MediaFolder>[];
    final r = await _send('$base/library/sections', headers: headers);
    if (r.statusCode < 200 || r.statusCode >= 300) _fail(r, '读取 Plex 媒体库');
    final body = utf8.decode(r.bodyBytes);
    try {
      final j = jsonDecode(body);
      final dirs = (j is Map && j['MediaContainer'] is Map) ? (j['MediaContainer'] as Map)['Directory'] : null;
      if (dirs is List) {
        for (final d in dirs.whereType<Map>()) {
          final key = str(d['key']);
          if (key.isNotEmpty) folders.add(MediaFolder(key, str(d['title'], 'Plex 媒体库')));
        }
      }
    } catch (_) {
      // XML 响应：<Directory key="1" title="Movies" ...>
      final dirs = RegExp(r'<Directory\b[^>]*>').allMatches(body);
      for (final m in dirs) {
        final tag = m.group(0)!;
        final key = RegExp(r'key="([^"]*)"').firstMatch(tag)?.group(1) ?? '';
        final title = RegExp(r'title="([^"]*)"').firstMatch(tag)?.group(1) ?? 'Plex 媒体库';
        if (key.isNotEmpty) folders.add(MediaFolder(key, title));
      }
    }
    return _Ctx(ms, token, '', 'plex', 'Plex Media Server', version, serverName, folders);
  }

  Future<List<LibraryItem>> _fetchEmbyItems(
    _Ctx ctx,
    MediaFolder folder, {
    void Function(int loaded, int total)? onPage,
  }) async {
    final ms = ctx.server;
    final base = MediaServerUrls.base(ms);
    final headers = MediaServerUrls.headers(ms, token: ctx.token, deviceId: deviceId);
    // 优先用户作用域 /Users/{userId}/Items + Movie,Series 按部拉取（兼容 Cuvee / 公益服反代）；
    // 若 /Users/{uid}/Items 返回 404/405 则自动回退 /Items；若 Movie,Series 返回空再回退 Movie,Episode。
    const pageSize = 500;
    var activeUid = ctx.userId;
    Future<Map<String, dynamic>> fetchPage(String includeTypes, int start) async {
      Object? lastErr;
      for (var attempt = 1; attempt <= 3; attempt++) {
        final path = MediaServerUrls.itemsPath(
          userId: activeUid,
          parentId: folder.id,
          start: start,
          limit: pageSize,
          includeItemTypes: includeTypes,
        );
        try {
          final r = await _send('$base$path', headers: headers, timeout: const Duration(seconds: 30));
          if ((r.statusCode == 404 || r.statusCode == 405) && activeUid.isNotEmpty) {
            activeUid = '';
            continue;
          }
          if (r.statusCode == 401 || r.statusCode == 403) _fail(r, '读取影片列表');
          return await _json(r, '读取影片列表');
        } catch (e) {
          lastErr = e;
          final msg = '$e';
          if (RegExp(r'401|403|429|未授权|令牌').hasMatch(msg)) rethrow;
          if (attempt < 3) {
            await Future<void>.delayed(Duration(milliseconds: attempt == 1 ? 1000 : 2200));
          }
        }
      }
      throw lastErr ?? const ServerException('分页读取失败');
    }

    Future<List<Map<String, dynamic>>> fetchAll(String includeTypes) async {
      final collected = <Map<String, dynamic>>[];
      final seenIds = <String>{};
      var start = 0;
      var effectiveStep = pageSize;
      var fakeTotal = false;
      for (var page = 0; page < 2000; page++) {
        final j = await fetchPage(includeTypes, start);
        final items = j['Items'];
        if (items is! List || items.isEmpty) break;
        if (page == 0 && items.length < pageSize) effectiveStep = items.length;
        var added = 0;
        for (final e in items.whereType<Map>()) {
          final m = Map<String, dynamic>.from(e);
          final id = str(m['Id'] ?? m['id']);
          if (id.isNotEmpty && !seenIds.add(id)) continue;
          collected.add(m);
          added++;
        }
        if (added == 0) break;
        start += items.length;
        final total = j['TotalRecordCount'] == null ? 0 : asInt(j['TotalRecordCount'], 0);
        if (page == 1 && total > 0 && total < start) fakeTotal = true;
        onPage?.call(collected.length, (!fakeTotal && total > collected.length) ? total : 0);
        final looksCapped = page == 0 && total == items.length && items.length >= 50 && items.length % 50 == 0 && items.length < pageSize;
        if (looksCapped) continue;
        if (!fakeTotal && total > 0 && start >= total) break;
        if ((fakeTotal || total <= 0) && items.length < effectiveStep) break;
      }
      return collected;
    }

    var rawItems = await fetchAll('Movie,Series');
    if (rawItems.isEmpty) {
      rawItems = await fetchAll('Movie,Episode');
    }
    // Emby 的 Episode 往往不带 Genres：补读该媒体库的 Series 分类，按 SeriesId 回填
    final seriesGenres = <String, List<String>>{};
    final needSeries = rawItems.any((x) =>
        str(x['Type'] ?? x['type']) == 'Episode' && _rawGenreList(x).isEmpty);
    if (needSeries) {
      try {
        var seriesStart = 0;
        for (var page = 0; page < 1000; page++) {
          final q = <String, String>{
            'Recursive': 'true',
            'IncludeItemTypes': 'Series',
            'Fields': 'Genres',
            'Limit': '500',
            'StartIndex': '$seriesStart',
            if (folder.id.isNotEmpty) 'ParentId': folder.id,
          };
          final r = await _send(
              '$base/Items?${q.entries.map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}').join('&')}',
              headers: headers);
          if (r.statusCode < 200 || r.statusCode >= 300) break;
          final j = await _json(r, '读取剧集分类');
          final list = j['Items'];
          if (list is! List || list.isEmpty) break;
          for (final e in list.whereType<Map>()) {
            final sid = str(e['Id'] ?? e['id']);
            final gs = _rawGenreList(Map<String, dynamic>.from(e));
            if (sid.isNotEmpty && gs.isNotEmpty) seriesGenres[sid] = gs;
          }
          seriesStart += list.length;
          final total = j['TotalRecordCount'] == null ? 0 : asInt(j['TotalRecordCount'], 0);
          if (total > 0 ? seriesStart >= total : list.length < pageSize) break;
        }
      } catch (_) {
        // 分类补全失败不影响剧集导入
      }
    }
    final out = <LibraryItem>[];
    for (final x in rawItems) {
      final sid = str(x['SeriesId'] ?? x['seriesId']);
      final it = MediaServerUrls.embyItemToLibraryItem(ms, ctx.token, x,
          seriesGenres: sid.isNotEmpty ? seriesGenres[sid] : null);
      if (it != null) out.add(it);
    }
    return out;
  }

  Future<List<LibraryItem>> _fetchPlexItems(_Ctx ctx, MediaFolder folder) async {
    final ms = ctx.server;
    final base = MediaServerUrls.base(ms);
    final headers = MediaServerUrls.headers(ms, token: ctx.token, deviceId: deviceId);
    final r = await _send('$base/library/sections/${Uri.encodeComponent(folder.id)}/all', headers: headers);
    final body = utf8.decode(r.bodyBytes);
    final out = <LibraryItem>[];
    if (r.statusCode < 200 || r.statusCode >= 300) _fail(r, '读取 Plex 影片');
    try {
      final j = jsonDecode(body);
      final meta = (j is Map && j['MediaContainer'] is Map) ? (j['MediaContainer'] as Map)['Metadata'] : null;
      if (meta is List) {
        for (final x in meta.whereType<Map>()) {
          final it = MediaServerUrls.plexItemToLibraryItem(ms, ctx.token, Map<String, dynamic>.from(x));
          if (it != null) out.add(it);
        }
      }
    } catch (_) {
      // 非 JSON 响应不做猜测，交由上层报错
      throw const ServerException('Plex 返回格式无法识别（请确认服务器版本与令牌）');
    }
    return out;
  }
}

/// 读取服务器真实名称（含各来源与令牌状态）：Public → 带令牌 Info → 管理员 Configuration；
/// 令牌为空 / 失效而配置了账号密码时自动重新登录后重读，避免只拿到 Public 的主机名（如「这只猫emby」）。
/// 返回的 token 非空且与配置不同时，调用方应写回以便后续请求复用。
Future<({String name, String token})> resolveRemoteServerName(
  MediaServer ms, {
  http.Client? client,
  String deviceId = MediaServerUrls.defaultDeviceId,
}) async {
  final c = client ?? http.Client();
  final own = client == null;
  try {
    final base = MediaServerUrls.base(ms);
    final headers = MediaServerUrls.headers(ms, deviceId: deviceId);
    if (ms.kind == ServerKind.plex) {
      final token = (ms.token ?? '').trim();
      if (token.isEmpty) return (name: '', token: '');
      final r = await c
          .get(Uri.parse('$base/identity'), headers: {...headers, 'X-Plex-Token': token})
          .timeout(const Duration(seconds: 8));
      if (r.statusCode < 200 || r.statusCode >= 300) return (name: '', token: token);
      final body = utf8.decode(r.bodyBytes);
      try {
        final j = jsonDecode(body);
        final mc = j is Map ? j['MediaContainer'] : null;
        if (mc is Map) {
          return (
            name: decodeXmlEntities(str(mc['friendlyName'] ?? mc['machineIdentifier'])).trim(),
            token: token,
          );
        }
      } catch (_) {}
      final m = RegExp(r'friendlyName="([^"]*)"').firstMatch(body);
      return (name: decodeXmlEntities(m?.group(1) ?? '').trim(), token: token);
    }

    var publicName = '';
    try {
      final r = await c
          .get(Uri.parse('$base/System/Info/Public'), headers: headers)
          .timeout(const Duration(seconds: 8));
      if (r.statusCode >= 200 && r.statusCode < 300) {
        final j = jsonDecode(utf8.decode(r.bodyBytes));
        publicName = j is Map ? str(j['ServerName']) : '';
      }
    } catch (_) {}

    var token = (ms.token ?? '').trim();
    var infoName = '';
    var configName = '';

    Future<void> readAuth(String tk) async {
      infoName = '';
      configName = '';
      try {
        final r = await c
            .get(Uri.parse('$base/System/Info'),
                headers: MediaServerUrls.headers(ms, token: tk, deviceId: deviceId))
            .timeout(const Duration(seconds: 8));
        if (r.statusCode >= 200 && r.statusCode < 300) {
          final j = jsonDecode(utf8.decode(r.bodyBytes));
          infoName = j is Map ? str(j['ServerName'], str(j['FriendlyName'])) : '';
        }
      } catch (_) {}
      if (tk.isNotEmpty) {
        try {
          final r = await c
              .get(Uri.parse('$base/System/Configuration'),
                  headers: MediaServerUrls.headers(ms, token: tk, deviceId: deviceId))
              .timeout(const Duration(seconds: 8));
          if (r.statusCode >= 200 && r.statusCode < 300) {
            final j = jsonDecode(utf8.decode(r.bodyBytes));
            configName = j is Map ? str(j['ServerName']) : '';
          }
        } catch (_) {}
      }
    }

    if (token.isNotEmpty) await readAuth(token);
    if (infoName.isEmpty && configName.isEmpty) {
      final username = (ms.username ?? '').trim();
      final password = ms.password ?? '';
      if (username.isNotEmpty || password.isNotEmpty) {
        try {
          final r = await c
              .post(
                Uri.parse('$base/Users/AuthenticateByName'),
                headers: {...MediaServerUrls.headers(ms, deviceId: deviceId), 'Content-Type': 'application/json'},
                body: jsonEncode({'Username': username, 'Pw': password}),
              )
              .timeout(const Duration(seconds: 8));
          if (r.statusCode >= 200 && r.statusCode < 300) {
            final j = jsonDecode(utf8.decode(r.bodyBytes));
            final fresh = j is Map ? str(j['AccessToken'], str(j['access_token'])).trim() : '';
            if (fresh.isNotEmpty) {
              token = fresh;
              await readAuth(fresh);
            }
          }
        } catch (_) {}
      }
    }
    return (name: pickServerName(publicName, infoName, configName: configName), token: token);
  } catch (_) {
    return (name: '', token: '');
  } finally {
    if (own) c.close();
  }
}

/// 启动时轻量同步服务器真实名称（不加载媒体库）；保留旧签名供测试/调用方使用
Future<String> fetchRemoteServerName(
  MediaServer ms, {
  http.Client? client,
  String deviceId = MediaServerUrls.defaultDeviceId,
}) async {
  final res = await resolveRemoteServerName(ms, client: client, deviceId: deviceId);
  return res.name;
}
