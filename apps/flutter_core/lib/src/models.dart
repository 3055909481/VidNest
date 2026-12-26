// VidNest 客户端数据模型：JSON 字段与 Web 客户端 / 云端配置同步保持一致（snake_case）。
import 'dart:convert';

String str(dynamic v, [String def = '']) => v == null ? def : '$v';
int asInt(dynamic v, [int def = 0]) => v is num ? v.toInt() : int.tryParse('$v') ?? def;
double? asDouble(dynamic v) => v is num ? v.toDouble() : double.tryParse('$v');
bool asBool(dynamic v, [bool def = false]) {
  if (v is bool) return v;
  if (v == 'true' || v == 1) return true;
  if (v == 'false' || v == 0) return false;
  return def;
}

List<String> stringList(dynamic v) =>
    v is List ? v.map((e) => '$e').where((e) => e.isNotEmpty).toList() : <String>[];

Map<String, String> stringMap(dynamic v) {
  if (v is! Map) return <String, String>{};
  final out = <String, String>{};
  v.forEach((k, val) => out['$k'] = val == null ? '' : '$val');
  return out;
}

enum SourceKind { local, webdav, alist, smb, cloud }

SourceKind sourceKindOf(String raw) {
  for (final k in SourceKind.values) {
    if (k.name == raw) return k;
  }
  return SourceKind.webdav;
}

enum ServerKind { emby, jellyfin, plex, fnos, ugnas, zspace, kinoflow, other, custom }

ServerKind serverKindOf(String raw) {
  for (final k in ServerKind.values) {
    if (k.name == raw) return k;
  }
  return ServerKind.other;
}

class FileSource {
  String id;
  String name;
  SourceKind kind;
  bool enabled;
  bool syncEnabled;
  List<String> folders;
  Map<String, String> config;
  int createdAt;

  FileSource({
    required this.id,
    required this.name,
    required this.kind,
    this.enabled = true,
    this.syncEnabled = true,
    List<String>? folders,
    Map<String, String>? config,
    int? createdAt,
  })  : folders = folders ?? <String>[],
        config = config ?? <String, String>{},
        createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch;

  factory FileSource.fromJson(Map<String, dynamic> j) => FileSource(
        id: str(j['id']),
        name: str(j['name']),
        kind: sourceKindOf(str(j['kind'], 'webdav')),
        enabled: asBool(j['enabled'], true),
        syncEnabled: asBool(j['sync_enabled'], true),
        folders: stringList(j['folders']),
        config: stringMap(j['config']),
        createdAt: asInt(j['createdAt']),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'kind': kind.name,
        'enabled': enabled,
        'sync_enabled': syncEnabled,
        'folders': folders,
        'config': config,
        'createdAt': createdAt,
      };

  FileSource copyWith({String? name, bool? enabled, bool? syncEnabled}) => FileSource(
        id: id,
        name: name ?? this.name,
        kind: kind,
        enabled: enabled ?? this.enabled,
        syncEnabled: syncEnabled ?? this.syncEnabled,
        folders: List.of(folders),
        config: Map.of(config),
        createdAt: createdAt,
      );
}

class MediaServer {
  String id;
  String name;
  ServerKind kind;
  String host;
  int port;
  String scheme;
  String? username;
  String? password;
  String? token;
  String? authMode;
  String? path;
  bool syncEnabled;
  bool enabled;
  /// Emby/Jellyfin 登录后保存的用户 ID，用于 /UserViews、/Items 请求；Web 端不持久化，Flutter 直连需要。
  String? userId;
  /// 服务器返回的展示名（如 Emby 的 ServerName）。
  String? serverName;
  /// 自定义服务器图标地址（Emby 图标库 / 自定义 URL；空则使用默认品牌图标）
  String? icon;
  Map<String, dynamic>? adapter;
  int addedAt;
  bool privacy; // 隐私服务器标记（与 Web 端 privacy 字段互通）

  MediaServer({
    required this.id,
    required this.name,
    required this.kind,
    required this.host,
    required this.port,
    required this.scheme,
    this.username,
    this.password,
    this.token,
    this.authMode,
    this.path,
    this.syncEnabled = true,
    this.enabled = true,
    this.userId,
    this.serverName,
    this.icon,
    this.adapter,
    int? addedAt,
    this.privacy = false,
  }) : addedAt = addedAt ?? DateTime.now().millisecondsSinceEpoch;

  factory MediaServer.fromJson(Map<String, dynamic> j) => MediaServer(
        id: str(j['id']),
        name: str(j['name']),
        kind: serverKindOf(str(j['kind'], 'emby')),
        host: str(j['host']),
        port: asInt(j['port'], 8096),
        scheme: str(j['scheme'], 'http') == 'https' ? 'https' : 'http',
        username: j['username'] == null ? null : str(j['username']),
        password: j['password'] == null ? null : str(j['password']),
        token: j['token'] == null ? null : str(j['token']),
        authMode: j['auth_mode'] == null ? null : str(j['auth_mode']),
        path: j['path'] == null ? null : str(j['path']),
        syncEnabled: asBool(j['sync_enabled'], true),
        enabled: asBool(j['enabled'], true),
        userId: j['user_id'] == null ? null : str(j['user_id']),
        serverName: j['server_name'] == null ? null : str(j['server_name']),
        icon: j['icon'] == null ? null : str(j['icon']),
        adapter: j['adapter'] is Map ? Map<String, dynamic>.from(j['adapter'] as Map) : null,
        addedAt: asInt(j['addedAt']),
        privacy: asBool(j['privacy'], false),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'kind': kind.name,
        'host': host,
        'port': port,
        'scheme': scheme,
        if (username != null) 'username': username,
        if (password != null) 'password': password,
        if (token != null) 'token': token,
        if (authMode != null) 'auth_mode': authMode,
        if (path != null && path!.isNotEmpty) 'path': path,
        'sync_enabled': syncEnabled,
        'enabled': enabled,
        if (userId != null) 'user_id': userId,
        if (serverName != null && serverName!.isNotEmpty) 'server_name': serverName,
        if (icon != null && icon!.isNotEmpty) 'icon': icon,
        if (adapter != null) 'adapter': adapter,
        'addedAt': addedAt,
        'privacy': privacy,
      };

  MediaServer copyWith({
    String? id,
    String? name,
    ServerKind? kind,
    String? host,
    int? port,
    String? scheme,
    String? username,
    String? password,
    String? token,
    String? authMode,
    String? path,
    bool? syncEnabled,
    bool? enabled,
    String? userId,
    String? serverName,
    String? icon,
    Map<String, dynamic>? adapter,
    int? addedAt,
    bool? privacy,
  }) =>
      MediaServer(
        id: id ?? this.id,
        name: name ?? this.name,
        kind: kind ?? this.kind,
        host: host ?? this.host,
        port: port ?? this.port,
        scheme: scheme ?? this.scheme,
        username: username ?? this.username,
        password: password ?? this.password,
        token: token ?? this.token,
        authMode: authMode ?? this.authMode,
        path: path ?? this.path,
        syncEnabled: syncEnabled ?? this.syncEnabled,
        enabled: enabled ?? this.enabled,
        userId: userId ?? this.userId,
        serverName: serverName ?? this.serverName,
        icon: icon ?? this.icon,
        adapter: adapter ?? this.adapter,
        addedAt: addedAt ?? this.addedAt,
        privacy: privacy ?? this.privacy,
      );
}

class MediaChapter {
  final double start;
  final String name;
  const MediaChapter({required this.start, required this.name});
  factory MediaChapter.fromJson(Map<String, dynamic> j) =>
      MediaChapter(start: asDouble(j['start']) ?? 0, name: str(j['name']));
  Map<String, dynamic> toJson() => {'start': start, 'name': name};
}

class SubtitleTrack {
  final int index;
  final String label;
  final String? lang;
  final bool external;
  const SubtitleTrack({required this.index, required this.label, this.lang, this.external = false});
  factory SubtitleTrack.fromJson(Map<String, dynamic> j) => SubtitleTrack(
        index: asInt(j['index']),
        label: str(j['label']),
        lang: j['lang'] == null ? null : str(j['lang']),
        external: asBool(j['external']),
      );
  Map<String, dynamic> toJson() => {
        'index': index,
        if (label.isNotEmpty) 'label': label,
        if (lang != null) 'lang': lang,
        'external': external,
      };
}

class CastMember {
  final String name;
  final String? role;
  final String? image;
  const CastMember({required this.name, this.role, this.image});

  factory CastMember.fromJson(Map<String, dynamic> j) => CastMember(
        name: str(j['name']),
        role: j['role'] == null ? null : str(j['role']),
        image: j['image'] == null ? null : str(j['image']),
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        if (role != null && role!.isNotEmpty) 'role': role,
        if (image != null && image!.isNotEmpty) 'image': image,
      };
}

class MediaInfo {
  final int? width;
  final int? height;
  final String? resolution;
  final String? videoCodec;
  final String? videoRange;
  final int? bitDepth;
  final String? audioCodec;
  final String? audioChannels;
  final int? bitrate;
  final String? container;
  final int? durationMs;

  const MediaInfo({
    this.width,
    this.height,
    this.resolution,
    this.videoCodec,
    this.videoRange,
    this.bitDepth,
    this.audioCodec,
    this.audioChannels,
    this.bitrate,
    this.container,
    this.durationMs,
  });

  bool get isEmpty =>
      width == null &&
      height == null &&
      (resolution ?? '').isEmpty &&
      (videoCodec ?? '').isEmpty &&
      (videoRange ?? '').isEmpty &&
      bitDepth == null &&
      (audioCodec ?? '').isEmpty &&
      (audioChannels ?? '').isEmpty &&
      bitrate == null &&
      (container ?? '').isEmpty &&
      durationMs == null;

  factory MediaInfo.fromJson(Map<String, dynamic> j) => MediaInfo(
        width: j['width'] == null ? null : asInt(j['width']),
        height: j['height'] == null ? null : asInt(j['height']),
        resolution: j['resolution'] == null ? null : str(j['resolution']),
        videoCodec: j['videoCodec'] == null ? null : str(j['videoCodec']),
        videoRange: j['videoRange'] == null ? null : str(j['videoRange']),
        bitDepth: j['bitDepth'] == null ? null : asInt(j['bitDepth']),
        audioCodec: j['audioCodec'] == null ? null : str(j['audioCodec']),
        audioChannels: j['audioChannels'] == null ? null : str(j['audioChannels']),
        bitrate: j['bitrate'] == null ? null : asInt(j['bitrate']),
        container: j['container'] == null ? null : str(j['container']),
        durationMs: j['durationMs'] == null ? null : asInt(j['durationMs']),
      );

  Map<String, dynamic> toJson() => {
        if (width != null) 'width': width,
        if (height != null) 'height': height,
        if (resolution != null && resolution!.isNotEmpty) 'resolution': resolution,
        if (videoCodec != null && videoCodec!.isNotEmpty) 'videoCodec': videoCodec,
        if (videoRange != null && videoRange!.isNotEmpty) 'videoRange': videoRange,
        if (bitDepth != null) 'bitDepth': bitDepth,
        if (audioCodec != null && audioCodec!.isNotEmpty) 'audioCodec': audioCodec,
        if (audioChannels != null && audioChannels!.isNotEmpty) 'audioChannels': audioChannels,
        if (bitrate != null) 'bitrate': bitrate,
        if (container != null && container!.isNotEmpty) 'container': container,
        if (durationMs != null) 'durationMs': durationMs,
      };
}

class LibraryItem {
  String id;
  String sourceId;
  String path;
  String name;
  int size;
  String kind; // movie | episode | other
  String title;
  int? year;
  int? season;
  int? episode;
  String? seriesTitle;
  String? episodeTitle;
  String? showId;
  String? poster;
  String? backdrop;
  String? overview;
  double? rating;
  List<String>? genres;
  /// 所属媒体库（Emby/Jellyfin 视图 / Plex 分区）名称与顺序，首页按库名展示分类行
  String? libraryName;
  int? libraryOrder;
  /// 服务器标签（Emby Tags / Plex Label），媒体库不足时用于补充分类行
  List<String>? tags;
  List<String>? cast;
  List<CastMember>? castMembers;
  MediaInfo? mediaInfo;
  int addedAt;
  List<MediaChapter>? chapters;
  List<SubtitleTrack>? subtitles;
  String? mediaSourceId;

  LibraryItem({
    required this.id,
    required this.sourceId,
    required this.path,
    required this.name,
    this.size = 0,
    this.kind = 'movie',
    required this.title,
    this.year,
    this.season,
    this.episode,
    this.seriesTitle,
    this.episodeTitle,
    this.showId,
    this.poster,
    this.backdrop,
    this.overview,
    this.rating,
    this.genres,
    this.libraryName,
    this.libraryOrder,
    this.tags,
    this.cast,
    this.castMembers,
    this.mediaInfo,
    int? addedAt,
    this.chapters,
    this.subtitles,
    this.mediaSourceId,
  }) : addedAt = addedAt ?? DateTime.now().millisecondsSinceEpoch;

  factory LibraryItem.fromJson(Map<String, dynamic> j) => LibraryItem(
        id: str(j['id']),
        sourceId: str(j['sourceId']),
        path: str(j['path']),
        name: str(j['name']),
        size: asInt(j['size']),
        kind: str(j['kind'], 'movie'),
        title: str(j['title'], str(j['name'])),
        year: j['year'] == null ? null : asInt(j['year']),
        season: j['season'] == null ? null : asInt(j['season']),
        episode: j['episode'] == null ? null : asInt(j['episode']),
        seriesTitle: j['seriesTitle'] == null ? null : str(j['seriesTitle']),
        episodeTitle: j['episodeTitle'] == null ? null : str(j['episodeTitle']),
        showId: j['showId'] == null ? null : str(j['showId']),
        poster: j['poster'] == null ? null : str(j['poster']),
        backdrop: j['backdrop'] == null ? null : str(j['backdrop']),
        overview: j['overview'] == null ? null : str(j['overview']),
        rating: asDouble(j['rating']),
        genres: j['genres'] == null ? null : stringList(j['genres']),
        libraryName: j['libraryName'] == null ? null : str(j['libraryName']),
        libraryOrder: j['libraryOrder'] == null ? null : asInt(j['libraryOrder']),
        tags: j['tags'] == null ? null : stringList(j['tags']),
        cast: j['cast'] == null ? null : stringList(j['cast']),
        castMembers: j['castMembers'] is List
            ? (j['castMembers'] as List)
                .whereType<Map>()
                .map((e) => CastMember.fromJson(Map<String, dynamic>.from(e)))
                .where((c) => c.name.isNotEmpty)
                .toList()
            : null,
        mediaInfo: j['mediaInfo'] is Map
            ? MediaInfo.fromJson(Map<String, dynamic>.from(j['mediaInfo'] as Map))
            : null,
        addedAt: asInt(j['addedAt']),
        chapters: j['chapters'] is List
            ? (j['chapters'] as List)
                .whereType<Map>()
                .map((e) => MediaChapter.fromJson(Map<String, dynamic>.from(e)))
                .toList()
            : null,
        subtitles: j['subtitles'] is List
            ? (j['subtitles'] as List)
                .whereType<Map>()
                .map((e) => SubtitleTrack.fromJson(Map<String, dynamic>.from(e)))
                .toList()
            : null,
        mediaSourceId: j['mediaSourceId'] == null ? null : str(j['mediaSourceId']),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'sourceId': sourceId,
        'path': path,
        'name': name,
        'size': size,
        'kind': kind,
        'title': title,
        if (year != null) 'year': year,
        if (season != null) 'season': season,
        if (episode != null) 'episode': episode,
        if (seriesTitle != null && seriesTitle!.isNotEmpty) 'seriesTitle': seriesTitle,
        if (episodeTitle != null && episodeTitle!.isNotEmpty) 'episodeTitle': episodeTitle,
        if (showId != null) 'showId': showId,
        if (poster != null && poster!.isNotEmpty) 'poster': poster,
        if (backdrop != null && backdrop!.isNotEmpty) 'backdrop': backdrop,
        if (overview != null && overview!.isNotEmpty) 'overview': overview,
        if (rating != null) 'rating': rating,
        if (genres != null) 'genres': genres,
        if (libraryName != null && libraryName!.isNotEmpty) 'libraryName': libraryName,
        if (libraryOrder != null) 'libraryOrder': libraryOrder,
        if (tags != null && tags!.isNotEmpty) 'tags': tags,
        if (cast != null) 'cast': cast,
        if (castMembers != null && castMembers!.isNotEmpty)
          'castMembers': castMembers!.map((e) => e.toJson()).toList(),
        if (mediaInfo != null && !mediaInfo!.isEmpty) 'mediaInfo': mediaInfo!.toJson(),
        'addedAt': addedAt,
        if (chapters != null && chapters!.isNotEmpty) 'chapters': chapters!.map((e) => e.toJson()).toList(),
        if (subtitles != null && subtitles!.isNotEmpty)
          'subtitles': subtitles!.map((e) => e.toJson()).toList(),
        if (mediaSourceId != null) 'mediaSourceId': mediaSourceId,
      };
}

class Preferences {
  String theme; // auto | light | dark
  double rate;
  bool autoSkipIntro;
  String backgroundStyle; // auto（跟随主题：Cuvee 横版 / 经典竖版）| landscape | portrait
  int seekSeconds;
  bool hideSpoiler;
  bool mirrorLayout; // TV 左右镜像布局：导航右上、Hero 标题右下
  List<String> hiddenGenres; // TV 媒体管理里隐藏的分类行
  // 对齐 VidHub 设置的通用/播放/界面偏好（默认值与原行为完全一致）
  bool showRatingBadge; // 显示评分角标
  bool showHeroCarousel; // 显示首页轮播图
  bool showCategoryRows; // 显示首页分类海报行
  bool searchShowRecommend; // 搜索页未输入时显示推荐观看
  String sortOrder; // added | year | rating | title
  String resumeMode; // resume | start（继续播放 / 从头开始）
  bool rememberRate; // 始终记住播放速度
  bool autoMarkPlayed; // 播放超过 95% 后自动标记为已观看
  bool showRemainingTime; // 进度条右侧显示剩余时间（false = 视频总时长）
  int controlsHideSec; // 自动隐藏播放控制面板秒数（TV）
  // 影视服务器列表界面开关（与 Web 端字段同名互通）
  bool srvViewDetail; // 详细模式（false 为简洁模式）
  bool srvHideWatchTime; // 隐藏观看时间
  bool srvHidePrivacy; // 隐藏隐私服务器
  String srvActiveServer; // 服务器卡片高亮的当前启用服务器 id（独立于桌面 Web 的首页来源过滤字段）
  bool lowMemoryMode; // 低内存模式（老旧设备：海报内存上限 32MB、磁盘上限 40MB、并发 2 路）

  Preferences({
    this.theme = 'dark',
    this.rate = 1,
    this.autoSkipIntro = true,
    this.backgroundStyle = 'auto',
    this.seekSeconds = 10,
    this.hideSpoiler = false,
    this.mirrorLayout = false,
    this.hiddenGenres = const [],
    this.showRatingBadge = true,
    this.showHeroCarousel = true,
    this.showCategoryRows = true,
    this.searchShowRecommend = true,
    this.sortOrder = 'added',
    this.resumeMode = 'resume',
    this.rememberRate = true,
    this.autoMarkPlayed = true,
    this.showRemainingTime = false,
    this.controlsHideSec = 5,
    this.srvViewDetail = true,
    this.srvHideWatchTime = false,
    this.srvHidePrivacy = false,
    this.srvActiveServer = '',
    this.lowMemoryMode = false,
  });

  factory Preferences.fromJson(Map<String, dynamic> j) => Preferences(
        theme: ['auto', 'light', 'dark', 'cuvee'].contains(str(j['theme'])) ? str(j['theme']) : 'dark',
        rate: asDouble(j['rate']) ?? 1,
        autoSkipIntro: asBool(j['autoSkipIntro'], true),
        backgroundStyle: ['auto', 'landscape', 'portrait'].contains(str(j['backgroundStyle'])) ? str(j['backgroundStyle']) : 'auto',
        seekSeconds: asInt(j['seekSeconds'], 10),
        hideSpoiler: asBool(j['hideSpoiler']),
        mirrorLayout: asBool(j['mirrorLayout'], false),
        hiddenGenres: j['hiddenGenres'] is List ? (j['hiddenGenres'] as List).map((e) => '$e').toList() : const [],
        showRatingBadge: asBool(j['showRatingBadge'], true),
        showHeroCarousel: asBool(j['showHeroCarousel'], true),
        showCategoryRows: asBool(j['showCategoryRows'], true),
        searchShowRecommend: asBool(j['searchShowRecommend'], true),
        sortOrder: ['added', 'year', 'rating', 'title'].contains(str(j['sortOrder'])) ? str(j['sortOrder']) : 'added',
        resumeMode: ['resume', 'start'].contains(str(j['resumeMode'])) ? str(j['resumeMode']) : 'resume',
        rememberRate: asBool(j['rememberRate'], true),
        autoMarkPlayed: asBool(j['autoMarkPlayed'], true),
        showRemainingTime: asBool(j['showRemainingTime'], false),
        controlsHideSec: asInt(j['controlsHideSec'], 5),
        srvViewDetail: asBool(j['srvViewDetail'], true),
        srvHideWatchTime: asBool(j['srvHideWatchTime'], false),
        srvHidePrivacy: asBool(j['srvHidePrivacy'], false),
        srvActiveServer: str(j['srvActiveServer'], ''),
        lowMemoryMode: asBool(j['lowMemoryMode'], false),
      );

  /// 封面图是否为横版（16:9）：跟随主题时 Cuvee 默认横版、经典默认竖版；显式选择横/竖版则以选择为准
  bool get isLandscapePoster => backgroundStyle == 'landscape' || (backgroundStyle != 'portrait' && theme == 'cuvee');

  Map<String, dynamic> toJson() => {
        'theme': theme,
        'rate': rate,
        'autoSkipIntro': autoSkipIntro,
        'backgroundStyle': backgroundStyle,
        'seekSeconds': seekSeconds,
        'hideSpoiler': hideSpoiler,
        'mirrorLayout': mirrorLayout,
        'hiddenGenres': hiddenGenres,
        'showRatingBadge': showRatingBadge,
        'showHeroCarousel': showHeroCarousel,
        'showCategoryRows': showCategoryRows,
        'searchShowRecommend': searchShowRecommend,
        'sortOrder': sortOrder,
        'resumeMode': resumeMode,
        'rememberRate': rememberRate,
        'autoMarkPlayed': autoMarkPlayed,
        'showRemainingTime': showRemainingTime,
        'controlsHideSec': controlsHideSec,
        'srvViewDetail': srvViewDetail,
        'srvHideWatchTime': srvHideWatchTime,
        'srvHidePrivacy': srvHidePrivacy,
        'srvActiveServer': srvActiveServer,
        'lowMemoryMode': lowMemoryMode,
      };
}

class PlaybackEntry {
  int positionMs;
  int durationMs;
  bool played;
  bool favorite;
  int updatedAt; // 最近播放/更新毫秒时间戳，用于计算「x天前」观看时间

  PlaybackEntry({
    this.positionMs = 0,
    this.durationMs = 0,
    this.played = false,
    this.favorite = false,
    this.updatedAt = 0,
  });

  factory PlaybackEntry.fromJson(Map<String, dynamic> j) => PlaybackEntry(
        positionMs: asInt(j['positionMs']),
        durationMs: asInt(j['durationMs']),
        played: asBool(j['played']),
        favorite: asBool(j['favorite']),
        updatedAt: asInt(j['updatedAt']),
      );

  Map<String, dynamic> toJson() => {
        'positionMs': positionMs,
        'durationMs': durationMs,
        'played': played,
        'favorite': favorite,
        'updatedAt': updatedAt,
      };

  PlaybackEntry copyWith({int? positionMs, int? durationMs, bool? played, bool? favorite, int? updatedAt}) => PlaybackEntry(
        positionMs: positionMs ?? this.positionMs,
        durationMs: durationMs ?? this.durationMs,
        played: played ?? this.played,
        favorite: favorite ?? this.favorite,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  double get progress => durationMs > 0 ? (positionMs / durationMs).clamp(0, 1).toDouble() : 0;
}

class ClientConfig {
  List<FileSource> fileSources;
  List<MediaServer> mediaServers;
  List<LibraryItem> libraryIndex;
  Preferences preferences;
  Map<String, PlaybackEntry> playback;
  Map<String, int> versions;

  ClientConfig({
    List<FileSource>? fileSources,
    List<MediaServer>? mediaServers,
    List<LibraryItem>? libraryIndex,
    Preferences? preferences,
    Map<String, PlaybackEntry>? playback,
    Map<String, int>? versions,
  })  : fileSources = fileSources ?? <FileSource>[],
        mediaServers = mediaServers ?? <MediaServer>[],
        libraryIndex = libraryIndex ?? <LibraryItem>[],
        preferences = preferences ?? Preferences(),
        playback = playback ?? <String, PlaybackEntry>{},
        versions = versions ?? <String, int>{};

  factory ClientConfig.fromJson(Map<String, dynamic> j) {
    final pb = <String, PlaybackEntry>{};
    if (j['playback'] is Map) {
      (j['playback'] as Map).forEach((k, v) {
        if (v is Map) pb['$k'] = PlaybackEntry.fromJson(Map<String, dynamic>.from(v));
      });
    }
    final vs = <String, int>{};
    if (j['versions'] is Map) {
      (j['versions'] as Map).forEach((k, v) => vs['$k'] = asInt(v));
    }
    return ClientConfig(
      fileSources: j['file_sources'] is List
          ? (j['file_sources'] as List)
              .whereType<Map>()
              .map((e) => FileSource.fromJson(Map<String, dynamic>.from(e)))
              .toList()
          : null,
      mediaServers: j['media_servers'] is List
          ? (j['media_servers'] as List)
              .whereType<Map>()
              .map((e) => MediaServer.fromJson(Map<String, dynamic>.from(e)))
              .toList()
          : null,
      libraryIndex: j['library_index'] is List
          ? (j['library_index'] as List)
              .whereType<Map>()
              .map((e) => LibraryItem.fromJson(Map<String, dynamic>.from(e)))
              .toList()
          : null,
      preferences: j['preferences'] is Map
          ? Preferences.fromJson(Map<String, dynamic>.from(j['preferences'] as Map))
          : null,
      playback: pb,
      versions: vs,
    );
  }

  Map<String, dynamic> toJson() => {
        'file_sources': fileSources.map((e) => e.toJson()).toList(),
        'media_servers': mediaServers.map((e) => e.toJson()).toList(),
        'library_index': libraryIndex.map((e) => e.toJson()).toList(),
        'preferences': preferences.toJson(),
        'playback': playback.map((k, v) => MapEntry(k, v.toJson())),
        'versions': versions,
      };

  String encode() => jsonEncode(toJson());

  static ClientConfig empty() => ClientConfig();
}

class AuthUser {
  final String id;
  final String username;
  final String role;
  const AuthUser({required this.id, required this.username, required this.role});
  factory AuthUser.fromJson(Map<String, dynamic> j) =>
      AuthUser(id: str(j['id']), username: str(j['username']), role: str(j['role'], 'member'));
  Map<String, dynamic> toJson() => {'id': id, 'username': username, 'role': role};
}

class AuthTokens {
  String access;
  String refresh;
  AuthTokens({required this.access, required this.refresh});
  factory AuthTokens.fromJson(Map<String, dynamic> j) =>
      AuthTokens(access: str(j['access']), refresh: str(j['refresh']));
  Map<String, dynamic> toJson() => {'access': access, 'refresh': refresh};
}

class StreamTicket {
  final String url;
  final Map<String, String> headers;
  final String? playSessionId;
  const StreamTicket({required this.url, this.headers = const {}, this.playSessionId});
}
