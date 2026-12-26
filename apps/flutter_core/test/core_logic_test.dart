import 'dart:ffi' show Abi;
// 核心纯逻辑单测：文件名解析、服务器/存储表单、URL 构造、配置同步合并
import 'package:flutter_test/flutter_test.dart';
import 'package:vidnest_core/vidnest_core.dart';

void main() {
  group('media_utils', () {
    test('解析电影文件名：标题 / 年份 / 清理技术标签', () {
      final p = parseVideoName('Interstellar.2014.2160p.UHD.BluRay.x265.HDR.mkv');
      expect(p.title, 'Interstellar');
      expect(p.year, 2014);
      expect(p.kind, 'movie');
      expect(p.season, isNull);
    });

    test('解析剧集文件名：SxxExx 与 x 格式', () {
      final a = parseVideoName('[SubGroup] Severance S02E03 1080p WEB-DL.mkv');
      expect(a.kind, 'episode');
      expect(a.season, 2);
      expect(a.episode, 3);
      expect(a.title, 'Severance');
      final b = parseVideoName('Friends 1x05 - The One.mkv');
      expect(b.kind, 'episode');
      expect(b.season, 1);
      expect(b.episode, 5);
      final c = parseVideoName('庆余年 第12集.mp4');
      expect(c.kind, 'episode');
      expect(c.episode, 12);
    });

    test('识别视频扩展名与时钟格式', () {
      expect(isVideoFile('a.MKV'), isTrue);
      expect(isVideoFile('a.mp4'), isTrue);
      expect(isVideoFile('a.srt'), isFalse);
      expect(isVideoFile('noext'), isFalse);
      expect(formatClock(0), '00:00');
      expect(formatClock(65000), '01:05');
      expect(formatClock(3725000), '1:02:05');
    });

    test('fnv1a 稳定', () {
      expect(fnv1a('/Movies/a.mkv'), fnv1a('/Movies/a.mkv'));
      expect(fnv1a('/Movies/a.mkv'), isNot(fnv1a('/Movies/b.mkv')));
    });
  });

  group('server_form', () {
    final emby = serverSpecOf(ServerKind.emby);
    final plex = serverSpecOf(ServerKind.plex);
    final fnos = serverSpecOf(ServerKind.fnos);
    final custom = serverSpecOf(ServerKind.custom);

    test('初始表单按认证方式决定登录区', () {
      expect(initialServerForm(emby)['auth'], 'password');
      expect(initialServerForm(emby)['port'], '8096');
      expect(initialServerForm(plex)['auth'], 'token');
      expect(initialServerForm(plex)['port'], '32400');
      expect(initialServerForm(fnos)['auth'], 'password');
    });

    test('登录方式：强制类型覆盖，either 跟随切换', () {
      final jellyfin = serverSpecOf(ServerKind.jellyfin);
      expect(authChoiceOf(plex, {'auth': 'password'}), 'token');
      expect(authChoiceOf(fnos, {'auth': 'token'}), 'password');
      expect(authChoiceOf(emby, {'auth': 'token'}), 'password');
      expect(authChoiceOf(emby, const {}), 'password');
      expect(authChoiceOf(jellyfin, {'auth': 'token'}), 'token');
      expect(authChoiceOf(jellyfin, const {}), 'password');
    });

    test('草稿：仅保留当前登录方式的凭据', () {
      final t = serverFormDraft(ServerKind.jellyfin, {
        'host': '192.168.1.10', 'port': '8096', 'scheme': 'http', 'auth': 'token',
        'token': 'tk-1', 'username': 'old', 'password': 'old', 'sync': 'true',
      });
      expect(t.authMode, 'token');
      expect(t.token, 'tk-1');
      expect(t.username, '');
      expect(t.password, '');
      expect(t.name, 'Jellyfin · 192.168.1.10');
      final p = serverFormDraft(ServerKind.emby, {
        'host': 'emby.home', 'port': '8920', 'scheme': 'https', 'path': '/emby', 'auth': 'token',
        'username': 'u', 'password': 'p', 'token': 'stale', 'name': '客厅', 'sync': 'false',
      });
      expect(p.authMode, 'password');
      expect(p.token, '');
      expect(p.username, 'u');
      expect(p.password, 'p');
      expect(p.scheme, 'https');
      expect(p.path, '/emby');
      expect(p.name, '客厅');
      expect(p.syncEnabled, false);
    });

    test('粘贴完整地址解析主机/端口/协议/路径', () {
      final d = serverFormDraft(ServerKind.emby, {
        ...initialServerForm(emby), 'host': 'https://emby.example.com:8443/emby/',
      });
      expect(d.host, 'emby.example.com');
      expect(d.port, 8443);
      expect(d.scheme, 'https');
      expect(d.path, '/emby');
      final plain = serverFormDraft(ServerKind.emby, {...initialServerForm(emby), 'host': '192.168.1.10'});
      expect(plain.host, '192.168.1.10');
      expect(plain.port, 8096);
      expect(plain.scheme, 'http');
    });

    test('校验：必填、令牌模式、端口、自定义适配器', () {
      final jellyfin = serverSpecOf(ServerKind.jellyfin);
      expect(validateServerForm(ServerKind.emby, {...initialServerForm(emby), 'host': ''}), contains('服务器地址'));
      expect(validateServerForm(ServerKind.emby, {...initialServerForm(emby), 'host': '192.168.1.10'}), isNull);
      expect(validateServerForm(ServerKind.emby, {...initialServerForm(emby), 'host': '1.2.3.4', 'auth': 'token', 'token': ''}), isNull);
      expect(validateServerForm(ServerKind.jellyfin, {...initialServerForm(jellyfin), 'host': '1.2.3.4', 'auth': 'token', 'token': ''}), contains('API 密钥'));
      expect(validateServerForm(ServerKind.jellyfin, {...initialServerForm(jellyfin), 'host': '1.2.3.4', 'auth': 'token', 'token': 'tk'}), isNull);
      expect(validateServerForm(ServerKind.plex, {...initialServerForm(plex), 'host': '1.2.3.4'}), contains('X-Plex-Token'));
      expect(validateServerForm(ServerKind.plex, {...initialServerForm(plex), 'host': '1.2.3.4', 'token': 'pt'}), isNull);
      expect(validateServerForm(ServerKind.emby, {...initialServerForm(emby), 'host': '1.2.3.4', 'port': '70000'}), contains('端口'));
      expect(validateServerForm(ServerKind.emby, {...initialServerForm(emby), 'host': '1.2.3.4', 'port': 'abc'}), contains('端口'));
      expect(validateServerForm(ServerKind.custom, {...initialServerForm(custom), 'host': '1.2.3.4', 'adapter': 'bad'}), contains('适配器'));
      expect(validateServerForm(ServerKind.custom, {...initialServerForm(custom), 'host': '1.2.3.4', 'adapter': '{}'}), isNull);
    });

    test('编辑回填与连接预览', () {
      final ms = MediaServer(
        id: 'ms-1', name: '客厅 Emby', kind: ServerKind.emby, host: '192.168.1.10', port: 8920,
        scheme: 'https', username: 'alice', password: 'secret', path: '/emby', syncEnabled: false, addedAt: 1,
      );
      final form = serverFormFrom(ms);
      expect(form['auth'], 'password');
      expect(form['port'], '8920');
      expect(form['scheme'], 'https');
      final back = serverFormDraft(ServerKind.emby, form);
      expect(back.host, '192.168.1.10');
      expect(back.port, 8920);
      expect(back.username, 'alice');
      expect(connectionPreview(ServerKind.emby, {'host': '', 'port': '8096', 'scheme': 'http'}), '');
      expect(connectionPreview(ServerKind.emby, {'host': '192.168.1.10', 'port': '8096', 'scheme': 'http'}), 'http://192.168.1.10:8096');
      expect(connectionPreview(ServerKind.emby, {'host': 'https://emby.example.com', 'port': '8920', 'scheme': 'https', 'path': '/emby'}),
          'https://emby.example.com:8920/emby');
    });
  });

  group('storage_form', () {
    final webdav = kindSpecOf(SourceKind.webdav);
    final cloud = kindSpecOf(SourceKind.cloud);
    final smb = kindSpecOf(SourceKind.smb);

    test('默认值与可见字段（网盘凭据仅在手动模式显示）', () {
      expect(storageDefaults(cloud)['provider'], 'aliyun');
      expect(storageDefaults(cloud)['auth_method'], 'client');
      final clientFields = visibleFields(cloud.fields, storageDefaults(cloud)).map((f) => f.key).toSet();
      expect(clientFields.contains('refresh_token'), isFalse);
      final manual = {...storageDefaults(cloud), 'auth_method': 'manual', 'provider': 'aliyun'};
      final manualFields = visibleFields(cloud.fields, manual).map((f) => f.key).toSet();
      expect(manualFields.contains('refresh_token'), isTrue);
      final quark = visibleFields(cloud.fields, {...manual, 'provider': 'quark'}).map((f) => f.key).toSet();
      expect(quark.contains('cookie'), isTrue);
      expect(quark.contains('refresh_token'), isFalse);
    });

    test('校验与构建 FileSource', () {
      expect(validateStorageForm(webdav, {'url': ''}), contains('服务器地址'));
      expect(validateStorageForm(webdav, {'url': 'ftp://x'}), contains('http://'));
      expect(validateStorageForm(webdav, {'url': 'http://192.168.1.10:5244/dav'}), isNull);
      expect(validateStorageForm(smb, {'host': 'smb://nas', 'share': 'media'}), contains('smb://'));
      expect(validateStorageForm(smb, {'host': '192.168.1.10'}), contains('共享名'));

      final src = buildFileSource(webdav, {
        'name': '家里 NAS', 'url': 'http://192.168.1.10:5244/dav', 'username': 'u', 'password': 'p', 'path': '/Movies', 'sync': 'false',
      }, id: 'src-1', now: 123);
      expect(src.id, 'src-1');
      expect(src.name, '家里 NAS');
      expect(src.kind, SourceKind.webdav);
      expect(src.syncEnabled, false);
      expect(src.config['url'], 'http://192.168.1.10:5244/dav');
      expect(src.config['name'], isNull);
      expect(src.config['sync'], isNull);
      expect(src.createdAt, 123);
      expect(sourceKindLabel(src), 'WebDAV / AList');
      expect(sourceBrand(src).text, 'W');
    });

    test('网盘品牌与标签', () {
      final cloudSrc = buildFileSource(cloud, {'provider': 'quark', 'name': '夸克'}, id: 's2');
      expect(sourceKindLabel(cloudSrc), '网盘直连 · 夸克网盘');
      expect(sourceBrand(cloudSrc).text, 'Q');
    });
  });

  group('server_gateway 纯函数', () {
    final emby = MediaServer(id: 'ms1', name: 'Emby', kind: ServerKind.emby, host: '192.168.1.10', port: 8096, scheme: 'http', token: 'tk');
    final plex = MediaServer(id: 'ms2', name: 'Plex', kind: ServerKind.plex, host: 'plex.home', port: 32400, scheme: 'http', token: 'pt');

    test('Emby 授权头与请求头', () {
      final auth = MediaServerUrls.embyAuthorization(token: 'abc', deviceId: 'Dev1');
      expect(auth, contains('Client="VidHub"'));
      expect(auth, contains('DeviceId="Dev1"'));
      expect(auth, contains('Token="abc"'));
      expect(MediaServerUrls.embyAuthorization(), isNot(contains('Token=')));
      final headers = MediaServerUrls.headers(emby, token: 'abc');
      expect(headers['X-Emby-Token'], 'abc');
      expect(headers['Authorization'], contains('MediaBrowser'));
      expect(headers['X-Application'], 'VidHub/1.0.0');
      final ph = MediaServerUrls.headers(plex, token: 'pt');
      expect(ph['X-Plex-Token'], 'pt');
    });

    test('海报 / 播放地址 / 条目查询路径', () {
      expect(MediaServerUrls.posterUrl(emby, 'tk', 'item1'), 'http://192.168.1.10:8096/Items/item1/Images/Primary?api_key=tk&maxWidth=900&quality=92');
      final item = LibraryItem(id: 'server:ms1:item1', sourceId: 'server:ms1', path: 'item1', name: 'a.mkv', title: 'A', mediaSourceId: 'ms-1');
      expect(MediaServerUrls.streamUrl(emby, 'tk', item),
          'http://192.168.1.10:8096/Videos/item1/stream?Static=true&api_key=tk&MediaSourceId=ms-1');
      final plexItem = LibraryItem(id: 'server:ms2:10', sourceId: 'server:ms2', path: '/library/parts/9/file.mkv', name: 'a.mkv', title: 'A');
      expect(MediaServerUrls.streamUrl(plex, 'pt', plexItem), 'http://plex.home:32400/library/parts/9/file.mkv?X-Plex-Token=pt');
      expect(MediaServerUrls.itemsPath(parentId: 'lib1', start: 500, limit: 500),
          contains('ParentId=lib1'));
      expect(MediaServerUrls.itemsPath(), contains('Recursive=true'));
    });

    test('Emby 条目映射：海报带令牌、剧集季集、ID 约定', () {
      final out = MediaServerUrls.embyItemToLibraryItem(emby, 'tk', {
        'Id': 'e-9', 'Name': 'Pilot', 'Type': 'Episode', 'SeriesName': 'Severance',
        'ParentIndexNumber': 2, 'IndexNumber': 3, 'ProductionYear': 2025,
        'Overview': 'hi', 'CommunityRating': 8.7, 'MediaSources': [
          {'Id': 'src-1'},
        ],
        'BackdropImageTags': ['tag'],
        'Genres': ['动画', '动画', ' 奇幻 '],
      })!;
      expect(out.id, 'server:ms1:e-9');
      expect(out.sourceId, 'server:ms1');
      expect(out.path, 'e-9');
      expect(out.kind, 'episode');
      expect(out.title, 'Severance');
      expect(out.season, 2);
      expect(out.episode, 3);
      expect(out.year, 2025);
      expect(out.rating, 8.7);
      expect(out.mediaSourceId, 'src-1');
      expect(out.poster, contains('api_key=tk'));
      expect(out.backdrop, contains('/Images/Backdrop'));
      expect(out.showId, 'server:ms1:Severance');
      expect(out.genres, ['动画', '奇幻']);
    });

    test('Plex 条目映射：取 Part key 作为 path', () {
      final out = MediaServerUrls.plexItemToLibraryItem(plex, 'pt', {
        'ratingKey': '42', 'title': 'Dune', 'type': 'movie', 'year': 2021, 'summary': 'desert',
        'rating': 8.1, 'thumb': '/library/metadata/42/thumb/1', 'art': '/library/metadata/42/art/1',
        'Genre': [
          {'tag': 'Animation'},
          {'tag': 'Animation'},
          {'tag': 'Sci-Fi'},
        ],
        'Media': [
          {'Part': [
            {'key': '/library/parts/7/dune.mkv', 'size': 123456},
          ]},
        ],
      })!;
      expect(out.id, 'server:ms2:42');
      expect(out.path, '/library/parts/7/dune.mkv');
      expect(out.title, 'Dune');
      expect(out.year, 2021);
      expect(out.kind, 'movie');
      expect(out.poster, contains('X-Plex-Token=pt'));
      expect(out.backdrop, contains('X-Plex-Token=pt'));
      expect(out.genres, ['Animation', 'Sci-Fi']);
      expect(MediaServerUrls.plexItemToLibraryItem(plex, 'pt', {'ratingKey': '1', 'title': 'x'}), isNull);
    });
  });

  group('storage_gateway 解析', () {
    test('joinUrlPath 与路径编码', () {
      expect(joinUrlPath('http://nas:5005/dav/', '/Movies'), 'http://nas:5005/dav/Movies');
      expect(joinUrlPath('http://nas:5005/dav', '/'), 'http://nas:5005/dav');
      expect(encodePathSegments('/电影/2024/a b.mkv'), '%E7%94%B5%E5%BD%B1/2024/a%20b.mkv');
      expect(webdavHrefToUrl('http://nas:5005/dav', '/dav/Movies/'), 'http://nas:5005/dav/Movies/');
      expect(webdavHrefToUrl('http://nas:5005/dav', 'http://nas:5005/dav/a.mkv'), 'http://nas:5005/dav/a.mkv');
    });

    test('解析 WebDAV PROPFIND XML', () {
      const xml = '''<?xml version="1.0"?>
<d:multistatus xmlns:d="DAV:">
  <d:response><d:href>/dav/Movies/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat></d:response>
  <d:response><d:href>/dav/Movies/Interstellar%20(2014).mkv</d:href><d:propstat><d:prop><d:resourcetype/></d:prop></d:propstat></d:response>
  <d:response><d:href>/dav/Movies/notes.txt</d:href><d:propstat><d:prop><d:resourcetype/></d:prop></d:propstat></d:response>
</d:multistatus>''';
      final entries = parsePropfindXml(xml);
      expect(entries.length, 3);
      expect(entries[0].isDir, isTrue);
      expect(entries[1].isDir, isFalse);
      expect(entries[1].href, '/dav/Movies/Interstellar%20(2014).mkv');
    });
  });

  group('config_logic 与模型', () {
    final server = MediaServer(id: 'ms1', name: '客厅', kind: ServerKind.emby, host: '1.2.3.4', port: 8096, scheme: 'http', syncEnabled: true);
    final privateServer = MediaServer(id: 'ms2', name: '私有', kind: ServerKind.plex, host: '5.6.7.8', port: 32400, scheme: 'http', syncEnabled: false);

    test('JSON 往返与默认值', () {
      final cfg = ClientConfig(
        mediaServers: [server, privateServer],
        libraryIndex: [LibraryItem(id: 'a', sourceId: 'server:ms1', path: 'p', name: 'n.mkv', title: '片', year: 2024, overview: 'x' * 400)],
        preferences: Preferences(theme: 'light', rate: 1.25),
        playback: {'a': PlaybackEntry(positionMs: 5000, durationMs: 10000, favorite: true)},
        versions: {'media_servers': 3},
      );
      final back = ClientConfig.fromJson(cfg.toJson());
      expect(back.mediaServers.length, 2);
      expect(back.mediaServers.first.host, '1.2.3.4');
      expect(back.mediaServers.last.syncEnabled, false);
      expect(back.libraryIndex.first.year, 2024);
      expect(back.preferences.rate, 1.25);
      expect(back.playback['a']!.favorite, true);
      expect(back.versions['media_servers'], 3);
    });

    test('syncPayload 只包含开启同步的项，并裁剪索引', () {
      final big = List.generate(4100, (i) => LibraryItem(
            id: 'i$i', sourceId: 's', path: '$i', name: '$i.mkv', title: 'T$i', overview: 'x' * 500, cast: const ['c'], genres: const ['g'],
          ));
      final cfg = ClientConfig(mediaServers: [server, privateServer], libraryIndex: big);
      final serversPayload = syncPayload(cfg, 'media_servers');
      expect((serversPayload['items'] as List).length, 1);
      final libPayload = syncPayload(cfg, 'library_index');
      final list = libPayload['items'] as List;
      expect(list.length, 4000);
      final first = list.first as Map;
      expect((first['overview'] as String).length, 320);
      expect(first.containsKey('cast'), isFalse);
      expect(first.containsKey('genres'), isFalse);
    });

    test('云端合并：保留本地非同步项，媒体库按 id 合并', () {
      final cfg = ClientConfig(
        mediaServers: [server, privateServer],
        libraryIndex: [
          LibraryItem(id: 'local', sourceId: 's', path: '1', name: 'l.mkv', title: '本地'),
          LibraryItem(id: 'same', sourceId: 's', path: '2', name: 'old.mkv', title: '旧标题'),
        ],
      );
      applyRemoteConfig(cfg, {
        'key': 'media_servers', 'version': 7,
        'payload': {'items': [MediaServer(id: 'ms3', name: '远程', kind: ServerKind.jellyfin, host: '9.9.9.9', port: 8096, scheme: 'http').toJson()]},
      });
      expect(cfg.mediaServers.map((m) => m.id).toList(), ['ms2', 'ms3']);
      expect(cfg.versions['media_servers'], 7);

      applyRemoteConfig(cfg, {
        'key': 'library_index', 'version': 2,
        'payload': {'items': [LibraryItem(id: 'same', sourceId: 's', path: '2', name: 'new.mkv', title: '新标题').toJson()]},
      });
      expect(cfg.libraryIndex.map((i) => i.id).toSet(), {'local', 'same'});
      expect(cfg.libraryIndex.firstWhere((i) => i.id == 'same').title, '新标题');
    });

    test('继续观看 / 收藏 / 统计', () {
      final cfg = ClientConfig(
        libraryIndex: [
          LibraryItem(id: 'a', sourceId: 's', path: '1', name: 'a.mkv', title: 'A'),
          LibraryItem(id: 'b', sourceId: 's', path: '2', name: 'b.mkv', title: 'B', kind: 'episode'),
          LibraryItem(id: 'c', sourceId: 't', path: '3', name: 'c.mkv', title: 'C'),
        ],
        playback: {
          'a': PlaybackEntry(positionMs: 60000, durationMs: 100000, favorite: true),
          'b': PlaybackEntry(positionMs: 100, durationMs: 100000),
          'c': PlaybackEntry(positionMs: 99000, durationMs: 100000, played: true),
        },
      );
      expect(continueWatching(cfg).map((i) => i.id).toList(), ['a']);
      expect(favoriteItems(cfg).map((i) => i.id).toList(), ['a']);
      expect(watchedItems(cfg).map((i) => i.id).toList(), ['c']);
      expect(countBySource(cfg, 's'), 2);
      expect(countKindBySource(cfg, 's', 'episode'), 1);
      expect(normalizeServerBase('192.168.1.10:8080/'), 'http://192.168.1.10:8080');
    });
  });

  group('home_sections 分类聚合', () {
    LibraryItem mk(String id,
        {List<String>? genres, String kind = 'movie', String? showId, String? title, int season = 1, int episode = 0, double rating = 7, String? poster, String? libraryName, int? libraryOrder, List<String>? tags}) =>
        LibraryItem(
          id: id, sourceId: 'server:ms1', path: id, name: '$id.mkv', title: title ?? id, kind: kind,
          genres: genres, showId: showId,
          season: kind == 'episode' ? season : null, episode: kind == 'episode' ? episode : null,
          rating: rating, addedAt: 1, poster: poster ?? 'p$id',
          libraryName: libraryName, libraryOrder: libraryOrder, tags: tags,
        );

    test('dedupeBrowseItems：剧集按 showId 合并为一剧一卡，优先第一集', () {
      final eps = [
        mk('e2', genres: ['国产剧'], kind: 'episode', showId: 'server:ms1:tv1', title: '庆余年', episode: 2, rating: 8),
        mk('e1', genres: ['国产剧'], kind: 'episode', showId: 'server:ms1:tv1', title: '庆余年', episode: 1, rating: 8),
        mk('m1', genres: ['国产剧'], rating: 6),
      ];
      final out = dedupeBrowseItems(eps);
      expect(out.length, 2);
      expect(out.any((e) => e.id == 'e1'), isTrue);
      expect(out.any((e) => e.id == 'e2'), isFalse);
      expect(dedupeBrowseItems(eps, limit: 1).length, 1);
      expect(dedupeBrowseItems(const []), isEmpty);
    });

    test('buildGenreRows：按真实 genres 聚合，剧集跨集合并分类，普通类型也识别', () {
      final items = [
        mk('m1', genres: ['华语电影', '剧情'], rating: 8.5),
        mk('m2', genres: ['外语电影', '科幻'], rating: 9),
        mk('m3', genres: ['华语电影', '剧情'], rating: 7.5),
        mk('s1', kind: 'episode', showId: 'server:ms1:tv1', title: '国产剧A', episode: 1, rating: 8),
        mk('s2', genres: ['国产剧'], kind: 'episode', showId: 'server:ms1:tv1', title: '国产剧A', episode: 2, rating: 8),
        mk('s3', genres: ['国产剧'], kind: 'episode', showId: 'server:ms1:tv1', title: '国产剧A', episode: 3, rating: 8),
      ];
      final rows = buildGenreRows(items);
      final by = {for (final r in rows) r.name: r.items};
      expect(rows.first.name, '华语电影');
      expect(by['华语电影']!.length, 2);
      expect(by['国产剧']!.length, 1); // 同剧 3 集合并为一卡（s1 无 genres 但通过同剧 genre 并集归入）
      expect(by['国产剧']!.first.id, 's1');
      expect(by['剧情']!.length, 2);
      expect(by['科幻']!.length, 1);
      final rank = (String n) => rows.indexWhere((r) => r.name == n);
      expect(rank('华语电影') < rank('剧情'), isTrue);
      expect(buildGenreRows(items, maxRows: 2).length, 2);
      // 分类全量页
      expect(genreBrowseItems(items, '国产剧').length, 1);
      expect(genreBrowseItems(items, '华语电影').length, 2);
      expect(genreBrowseItems(items, '不存在'), isEmpty);
    });

    test('buildGenreRows：无任何 genres 时回退 电影 / 电视剧', () {
      final rows = buildGenreRows([
        mk('a'),
        mk('b', kind: 'episode', showId: 'server:ms1:s', title: '某剧', episode: 1),
        mk('c', kind: 'episode', showId: 'server:ms1:s', title: '某剧', episode: 2),
      ]);
      expect(rows.map((r) => r.name).toList(), ['电影', '电视剧']);
      expect(rows[1].items.length, 1);
      expect(buildGenreRows(const []), isEmpty);
    });

    test('pickHeroItems：按分类+类型轮转，剧集不重复占位', () {
      final items = [
        mk('a1', genres: ['动画', '奇幻'], rating: 9.2),
        mk('a2', genres: ['动画', '奇幻'], rating: 8.1),
        mk('b1', genres: ['剧情'], rating: 8.8),
        mk('s1', genres: ['国产剧'], kind: 'episode', showId: 'server:ms1:tv', title: '某剧', episode: 1, rating: 8.5),
        mk('s2', genres: ['国产剧'], kind: 'episode', showId: 'server:ms1:tv', title: '某剧', episode: 2, rating: 8.5),
      ];
      final heroes = pickHeroItems(items, limit: 4);
      expect(heroes.length, 4);
      expect(heroes.where((e) => e.showId == 'server:ms1:tv').length, 1);
      expect(heroes.first.id, 'a1');
    });

    test('buildCategoryRows：有 libraryName 时全部按媒体库分类，不混入剧情/动作等 genres 行', () {
      final items = [
        mk('m1', genres: ['喜剧', '动作'], libraryName: '动画电影', libraryOrder: 0),
        mk('m2', genres: ['动作'], libraryName: '动画电影', libraryOrder: 0),
        mk('m3', genres: ['剧情'], libraryName: '华语电影', libraryOrder: 1),
        mk('s1', genres: ['悬疑'], kind: 'episode', showId: 'server:ms1:tv1', title: '某剧', episode: 1, libraryName: '国产剧', libraryOrder: 2),
        mk('s2', genres: ['悬疑'], kind: 'episode', showId: 'server:ms1:tv1', title: '某剧', episode: 2, libraryName: '国产剧', libraryOrder: 2),
      ];
      final rows = buildCategoryRows(items);
      expect(rows.map((r) => r.name).toList(), ['动画电影', '华语电影', '国产剧']);
      expect(rows.every((r) => r.source == 'library'), isTrue);
      expect(rows.length, 3, reason: '不得追加 genres 类型行');
      expect(rows[2].items.length, 1);
      expect(categoryBrowseItems(items, '华语电影', source: 'library').length, 1);
      expect(categoryBrowseItems(items, '国产剧', source: 'library').length, 1);
      final single = buildCategoryRows([mk('a', genres: ['动作'], libraryName: '欧美电影')]);
      expect(single.map((r) => r.name).toList(), ['欧美电影']);
      expect(single.first.source, 'library');
    });

    test('buildCategoryRows：完全没有 libraryName 时才回退标签（过滤技术标签）或 genres', () {
      final taggedNoLib = [
        mk('a', genres: ['剧情'], tags: ['华语电影', '4K']),
        mk('b', genres: ['动作'], tags: ['华语电影', '4K']),
        mk('c', genres: ['动画'], tags: ['动画电影', '杜比']),
        mk('d', genres: ['动画'], tags: ['动画电影']),
      ];
      final rows = buildCategoryRows(taggedNoLib);
      expect(rows.map((r) => r.name).toList()..sort(), ['动画电影', '华语电影']);
      expect(rows.every((r) => r.source == 'tag'), isTrue);
      expect(categoryBrowseItems(taggedNoLib, '动画电影', source: 'tag').length, 2);
      final plainNoLib = [mk('x', genres: ['动画']), mk('y', genres: ['纪录片'])];
      final genreRows = buildCategoryRows(plainNoLib);
      expect(genreRows.map((r) => r.name).toList(), ['动画', '纪录片']);
      expect(genreRows.every((r) => r.source == 'genre'), isTrue);
    });

    test('categoryBrowseItems：按来源区分同名分类（媒体库 / 标签 / 类型）', () {
      final items = [
        mk('a', genres: ['动画'], libraryName: '电影', tags: ['动画']),
        mk('b', genres: ['动画'], libraryName: '动画', tags: ['动画']),
        mk('c', genres: ['剧情'], libraryName: '电影', tags: ['收藏']),
      ];
      expect(categoryBrowseItems(items, '动画', source: 'library').map((x) => x.id).toList(), ['b']);
      expect(categoryBrowseItems(items, '动画', source: 'tag').map((x) => x.id).toSet(), {'a', 'b'});
      expect(categoryBrowseItems(items, '动画', source: 'genre').map((x) => x.id).toSet(), {'a', 'b'});
      expect(categoryBrowseItems(items, '不存在', source: 'library'), isEmpty);
    });
  });

  group('服务器名称：特殊字符 / emoji / 旧自动名清理', () {
    test('decodeXmlEntities 还原 emoji 实体与常见转义', () {
      expect(decodeXmlEntities('&#x1F3E0; 客厅 Emby'), '🏠 客厅 Emby');
      expect(decodeXmlEntities('&#127968; 客厅 &amp; Emby &lt;4K&gt;'), '🏠 客厅 & Emby <4K>');
      expect(decodeXmlEntities('客厅 Emby 🎬'), '客厅 Emby 🎬');
      expect(decodeXmlEntities(''), '');
    });

    test('cleanServerName 保留 emoji / 特殊字符，仅清理旧自动名尾巴', () {
      expect(cleanServerName('🏠 客厅 Emby'), '🏠 客厅 Emby');
      expect(cleanServerName('客厅 · Emby'), '客厅 · Emby');
      expect(cleanServerName('Emby · https://eb.zzm.li'), 'Emby');
      expect(cleanServerName('Emby · eb.zzm.li:8096'), 'Emby');
      expect(cleanServerName('https://eb.zzm.li'), '');
      final ms = MediaServer(
        id: 'x', name: 'Emby · https://eb.zzm.li', kind: ServerKind.emby,
        host: 'eb.zzm.li', port: 8096, scheme: 'https', addedAt: 0,
      );
      expect(serverDisplayName(ms), 'Emby');
      expect(serverDisplayName(ms.copyWith(name: '🎬 家庭影院 · NAS')), '🎬 家庭影院 · NAS');
    });

    test('isStaleServerName / resolveServerName：emoji 与大小写差异更新，自定义名保留', () {
      expect(normalizeServerNameKey('这只猫🐱Emby'), '这只猫emby');
      expect(isStaleServerName('这只猫emby', '这只猫🐱Emby'), isTrue);
      expect(isStaleServerName('我的影院', '这只猫🐱Emby'), isFalse);
      expect(
        resolveServerName(currentName: '这只猫emby', kind: ServerKind.emby, latestServerName: '这只猫🐱Emby'),
        '这只猫🐱Emby',
      );
      expect(
        resolveServerName(currentName: 'Emby · eb.zzm.li', kind: ServerKind.emby, latestServerName: '客厅 Emby'),
        '客厅 Emby',
      );
      expect(
        resolveServerName(
            currentName: '旧服务器名', kind: ServerKind.emby, previousServerName: '旧服务器名', latestServerName: '新服务器名'),
        '新服务器名',
      );
      expect(
        resolveServerName(
            currentName: '我的私人影院', kind: ServerKind.emby, previousServerName: '旧服务器名', latestServerName: '新服务器名'),
        '我的私人影院',
      );
    });

    test('serverDisplayName：已保存的 serverName 可纠正旧缓存名 / 空名，自定义名仍优先', () {
      final base = MediaServer(
          id: 'x', name: '这只猫emby', kind: ServerKind.emby, host: 'h', port: 8096, scheme: 'http',
          serverName: '这只猫🐱Emby');
      expect(serverDisplayName(base), '这只猫🐱Emby');
      expect(serverDisplayName(base.copyWith(name: '')), '这只猫🐱Emby');
      expect(serverDisplayName(base.copyWith(name: '我的影院')), '我的影院');
    });

    test('pickServerName：带鉴权 Info 的友好名称优先于 Public（可能是主机名）', () {
      expect(pickServerName('这只猫emby', '这只猫🐱Emby'), '这只猫🐱Emby');
      expect(pickServerName('这只猫emby', ''), '这只猫emby');
      expect(pickServerName('', '客厅 Emby'), '客厅 Emby');
      expect(pickServerName('host', ' &#x8FD9;只猫🐱Emby '), '这只猫🐱Emby');
      expect(pickServerName('', ''), '');
      // /System/Configuration 的 ServerName 优先级最高
      expect(pickServerName('host', 'host', configName: '这只猫🐱Emby'), '这只猫🐱Emby');
      expect(pickServerName('host', '这只猫🐱Emby', configName: ''), '这只猫🐱Emby');
    });

    test('Emby Episode：优先使用 Series 海报与 SeriesId showId，并合并剧集分类', () {
      final ms = MediaServer(
        id: 'ms1', name: 'Emby', kind: ServerKind.emby,
        host: '192.168.1.10', port: 8096, scheme: 'http', addedAt: 0,
      );
      final out = MediaServerUrls.embyItemToLibraryItem(ms, 'tk', {
        'Id': 'ep1', 'Name': '第1集', 'Type': 'Episode', 'SeriesId': 's1', 'SeriesName': '测试剧',
        'SeriesPrimaryImageTag': 'tag1', 'ParentIndexNumber': 2, 'IndexNumber': 3, 'Genres': ['悬疑'],
        'Tags': ['4K', '家庭影院'],
      }, seriesGenres: ['国产剧', '悬疑'])!;
      expect(out.showId, 'server:ms1:s1');
      expect(out.title, '测试剧');
      expect(out.season, 2);
      expect(out.episode, 3);
      expect(out.poster, contains('/Items/s1/Images/Primary'));
      expect(out.poster, contains('tag=tag1'));
      expect(out.genres, containsAll(['悬疑', '国产剧']));
      expect(out.tags, ['4K', '家庭影院']);
      // 无背图时回退高清竖版海报（1280 宽），不再返回 440 小图给 Hero
      expect(out.backdrop, contains('/Items/s1/Images/Primary'));
      expect(out.backdrop, contains('maxWidth=1280'));
    });

    test('Emby 条目映射：Backdrop 2560 高清；剧集父级背图归属到 Series', () {
      final ms = MediaServer(
        id: 'ms1', name: 'Emby', kind: ServerKind.emby,
        host: '192.168.1.10', port: 8096, scheme: 'http', addedAt: 0,
      );
      final own = MediaServerUrls.embyItemToLibraryItem(ms, 'tk', {
        'Id': 'mv1', 'Name': '电影', 'Type': 'Movie', 'BackdropImageTags': ['bd'],
      })!;
      expect(own.backdrop, contains('/Items/mv1/Images/Backdrop'));
      expect(own.backdrop, contains('maxWidth=2560'));
      final ep = MediaServerUrls.embyItemToLibraryItem(ms, 'tk', {
        'Id': 'ep2', 'Name': '第2集', 'Type': 'Episode', 'SeriesId': 's2', 'SeriesName': '剧2',
        'ParentBackdropItemId': 's2', 'ParentBackdropImageTags': ['pb'],
      })!;
      expect(ep.backdrop, contains('/Items/s2/Images/Backdrop'));
      expect(ep.backdrop, contains('maxWidth=2560'));
      expect(ep.poster, contains('maxHeight=440'));
    });
  });

  test('MediaServer 自定义图标字段随配置往返保留', () {
    final ms = MediaServer(
      id: 'ms-icon', name: '客厅 Emby', kind: ServerKind.emby,
      host: '192.168.1.10', port: 8096, scheme: 'http',
      icon: 'https://example.com/emby-cat.png',
    );
    final back = MediaServer.fromJson(ms.toJson());
    expect(back.icon, 'https://example.com/emby-cat.png');
    expect(back.copyWith(serverName: '这只猫🐱Emby').icon, 'https://example.com/emby-cat.png');
  });

  group('多端在线更新：清单解析 / 版本比较 / ABI 选择', () {
    test('parseUpdateManifest：解析平台条目、镜像、版本与签名指纹', () {
      final m = parseUpdateManifest({
        'schema': 1,
        'tag': 'v1.26.22',
        'version': '1.26.22',
        'notes': '修复若干问题',
        'min_supported_version': '1.20.0',
        'partial': false,
        'platforms': {
          'android-arm64-v8a': {
            'kind': 'apk',
            'url': 'https://cdn.example.com/v1.26.22/arm64.apk',
            'mirrors': ['https://github.com/3055909481/VidNest/releases/download/v1.26.22/arm64.apk'],
            'size': 12345,
            'sha256': 'ABCDEF',
            'package': 'com.vidnest.vidnest_mobile',
            'version_code': 1026022,
            'signer_sha256': 'AA11',
          },
          'android-tv': {
            'url': 'https://github.com/3055909481/VidNest/releases/download/v1.26.22/vidnest-tv-v1.26.22-release.apk',
            'size': 54321,
            'sha256': 'ff00',
            'package': 'com.vidnest.vidnest_tv',
            'version_code': 1026022,
          },
        },
      });
      expect(m.tag, 'v1.26.22');
      expect(m.version, '1.26.22');
      expect(m.notes, '修复若干问题');
      expect(m.minSupportedVersion, '1.20.0');
      final arm = m.platforms['android-arm64-v8a']!;
      expect(arm.package, 'com.vidnest.vidnest_mobile');
      expect(arm.versionCode, 1026022);
      expect(arm.sha256, 'abcdef', reason: '哈希统一小写');
      expect(arm.signerSha256, 'aa11');
      expect(arm.downloadUrls, [
        'https://cdn.example.com/v1.26.22/arm64.apk',
        'https://github.com/3055909481/VidNest/releases/download/v1.26.22/arm64.apk',
      ]);
      final tv = m.platforms['android-tv']!;
      expect(tv.mirrors, isEmpty);
      expect(tv.downloadUrls, [tv.url]);
    });

    test('parseUpdateManifest：缺失 tag / version 抛 FormatException', () {
      expect(() => parseUpdateManifest({'version': '1.0.0', 'platforms': {}}), throwsFormatException);
      expect(() => parseUpdateManifest({'tag': 'v1.0.0', 'platforms': {}}), throwsFormatException);
      expect(() => parseUpdateManifest('oops'), throwsFormatException);
    });

    test('compareAppVersion / isNewerAppVersion：忽略 v 前缀与预发布后缀', () {
      expect(compareAppVersion('v1.26.22', '1.26.21'), 1);
      expect(compareAppVersion('1.26.21', 'v1.26.21'), 0);
      expect(compareAppVersion('1.27.0-beta.1', '1.27.0'), 0);
      expect(isNewerAppVersion('v1.26.21', '1.26.22'), isTrue);
      expect(isNewerAppVersion('v1.26.21', 'v1.26.21'), isFalse);
      expect(isNewerAppVersion('dev', 'v9.9.9'), isFalse, reason: '开发版不提示更新');
    });

    test('platformKeyForAbi：手机按 ABI 选分包，TV 使用 android-tv', () {
      expect(platformKeyForAbi(Abi.androidArm64), 'android-arm64-v8a');
      expect(platformKeyForAbi(Abi.androidArm), 'android-armeabi-v7a');
      expect(platformKeyForAbi(Abi.androidX64), 'android-x86_64');
      expect(platformKeyForAbi(Abi.linuxX64), 'android-arm64-v8a');
      expect(platformKeyForAbi(Abi.androidArm64, isTv: true), 'android-tv');
    });

    test('AppUpdateController：开发版跳过检查且不请求网络', () async {
      final c = AppUpdateController(isTv: true);
      c.currentVersion = 'dev';
      final found = await c.check(manual: true);
      expect(found, isFalse);
      expect(c.phase, UpdatePhase.idle);
      expect(c.showLayer, isFalse);
      expect(c.hasUsableVersion, isFalse);
      c.dispose();
    });
  });
}
