// 文件名解析与通用小工具（海报墙刮削的最小实现，可单测）
const videoExtensions = {
  'mp4', 'mkv', 'avi', 'mov', 'm4v', 'ts', 'm2ts', 'webm', 'flv', 'wmv', 'rmvb', 'rm', 'mpg', 'mpeg', 'iso',
};

bool isVideoFile(String name) {
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return false;
  return videoExtensions.contains(name.substring(dot + 1).toLowerCase());
}

String stripExtension(String name) {
  final dot = name.lastIndexOf('.');
  return dot > 0 ? name.substring(0, dot) : name;
}

class ParsedName {
  final String title;
  final int? year;
  final int? season;
  final int? episode;
  final String kind; // movie | episode
  const ParsedName({required this.title, this.year, this.season, this.episode, this.kind = 'movie'});
}

/// 从文件名猜标题 / 年份 / 剧集季数集数（尽力而为，不访问网络）
ParsedName parseVideoName(String rawFileName) {
  var s = stripExtension(rawFileName);
  // 常见技术标签与资源组
  s = s
      .replaceAll(RegExp(r'\[[^\]]*\]'), ' ')
      .replaceAll(RegExp(r'\([^)]*(?:1080|720|2160|4K|HEVC|x264|x265|BluRay|WEB)[^)]*\)', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'[._]+'), ' ');
  int? season;
  int? episode;
  final ep = RegExp(r'\bS(\d{1,2})\s*E(\d{1,3})\b', caseSensitive: false).firstMatch(s);
  if (ep != null) {
    season = int.tryParse(ep.group(1)!);
    episode = int.tryParse(ep.group(2)!);
    s = s.replaceRange(ep.start, ep.end, ' ');
  } else {
    final ep2 = RegExp(r'\b(\d{1,2})x(\d{1,3})\b').firstMatch(s);
    if (ep2 != null) {
      season = int.tryParse(ep2.group(1)!);
      episode = int.tryParse(ep2.group(2)!);
      s = s.replaceRange(ep2.start, ep2.end, ' ');
    } else {
      final chineseEp = RegExp(r'第\s*(\d{1,3})\s*[集话]').firstMatch(s);
      if (chineseEp != null) {
        episode = int.tryParse(chineseEp.group(1)!);
        s = s.replaceRange(chineseEp.start, chineseEp.end, ' ');
      }
    }
  }
  int? year;
  final yearMatch = RegExp(r'\b(19\d{2}|20\d{2})\b').firstMatch(s);
  if (yearMatch != null) {
    year = int.tryParse(yearMatch.group(1)!);
    s = s.substring(0, yearMatch.start);
  }
  // 去掉分辨率 / 编码 / 来源等尾部标签
  s = s.replaceAll(RegExp(
      r'\b(2160p|1080p|720p|480p|4k|uhd|hdr|hdr10|dv|dolby|vision|hevc|avc|x264|x265|h\.?264|h\.?265|10bit|hq|bd|bluray|blu-ray|web-dl|webrip|web|hdtv|remux|aac|dts|truehd|atmos|proper|repack|multi|internal|nf|amzn|dsnp|hmax)\b.*$',
      caseSensitive: false), ' ');
  final title = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  final isEp = episode != null;
  return ParsedName(
    title: title.isNotEmpty ? title : stripExtension(rawFileName),
    year: year,
    season: season,
    episode: episode,
    kind: isEp ? 'episode' : 'movie',
  );
}

/// FNV-1a 32 位哈希（稳定、跨运行一致，用于根据路径生成条目 id）
int fnv1a(String input) {
  var hash = 0x811c9dc5;
  for (final unit in input.codeUnits) {
    hash ^= unit & 0xff;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return hash;
}

/// 毫秒 → m:ss 或 h:mm:ss
String formatClock(num ms) {
  final total = (ms / 1000).floor().clamp(0, 1 << 60);
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = total % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
}

/// 季标签：第 0 季显示为「特别篇」
String seasonLabelOf(int season) => season == 0 ? '特别篇' : '第 $season 季';

/// 季排序权重：正片第 1, 2... 季排在前，特别篇（0）置后
int seasonSortWeight(int season) => season == 0 ? 1000000 : season;

/// 码率格式化（bps → Mbps / kbps）
String formatBitrate(int? bps) {
  if (bps == null || bps <= 0) return '';
  if (bps >= 1000000) return '${(bps / 1000000).toStringAsFixed(1)} Mbps';
  return '${(bps / 1000).round()} kbps';
}

class MediaSpecBadge {
  final String label;
  final String kind; // res | hdr | audio | codec | meta
  const MediaSpecBadge(this.label, this.kind);
}

/// 提取 VidHub 风格媒体规格徽章（优先真实 MediaInfo，回退文件名正则）
List<MediaSpecBadge> mediaSpecBadgesOf({
  required String name,
  required String path,
  String? resolution,
  String? videoRange,
  String? audioCodec,
  String? audioChannels,
  String? videoCodec,
  int? bitDepth,
}) {
  final n = '$name $path';
  final out = <MediaSpecBadge>[];

  final res = (resolution ?? '').isNotEmpty
      ? resolution!
      : RegExp(r'(4320p|8k)', caseSensitive: false).hasMatch(n)
          ? '8K'
          : RegExp(r'(2160p|4k|uhd)', caseSensitive: false).hasMatch(n)
              ? '4K'
              : RegExp(r'1080p', caseSensitive: false).hasMatch(n)
                  ? '1080p'
                  : RegExp(r'720p', caseSensitive: false).hasMatch(n)
                      ? '720p'
                      : '';
  if (res.isNotEmpty) out.add(MediaSpecBadge(res, 'res'));

  final hdr = (videoRange ?? '').isNotEmpty
      ? videoRange!
      : RegExp(r'(dolby[\s._-]*vision|\bdovi\b|\bdv\b)', caseSensitive: false).hasMatch(n)
          ? 'Dolby Vision'
          : RegExp(r'hdr10\+|hdr10plus', caseSensitive: false).hasMatch(n)
              ? 'HDR10+'
              : RegExp(r'hdr10', caseSensitive: false).hasMatch(n)
                  ? 'HDR10'
                  : RegExp(r'\bhlg\b', caseSensitive: false).hasMatch(n)
                      ? 'HLG'
                      : RegExp(r'\bhdr\b', caseSensitive: false).hasMatch(n)
                          ? 'HDR'
                          : '';
  if (hdr.isNotEmpty && hdr != 'SDR') out.add(MediaSpecBadge(hdr, 'hdr'));

  final audio = (audioCodec ?? '').isNotEmpty
      ? audioCodec!
      : RegExp(r'atmos', caseSensitive: false).hasMatch(n)
          ? 'Dolby Atmos'
          : RegExp(r'dts[:._-]*x', caseSensitive: false).hasMatch(n)
              ? 'DTS:X'
              : RegExp(r'truehd', caseSensitive: false).hasMatch(n)
                  ? 'TrueHD'
                  : RegExp(r'dts[\s._-]*hd', caseSensitive: false).hasMatch(n)
                      ? 'DTS-HD MA'
                      : RegExp(r'\bdts\b', caseSensitive: false).hasMatch(n)
                          ? 'DTS'
                          : RegExp(r'(eac3|ddp|dd\+)', caseSensitive: false).hasMatch(n)
                              ? 'DD+'
                              : RegExp(r'\bac3\b', caseSensitive: false).hasMatch(n)
                                  ? 'AC3'
                                  : RegExp(r'\bflac\b', caseSensitive: false).hasMatch(n)
                                      ? 'FLAC'
                                      : '';
  if (audio.isNotEmpty) out.add(MediaSpecBadge(audio, 'audio'));

  final ch = (audioChannels ?? '').isNotEmpty
      ? audioChannels!
      : RegExp(r'\b7\.1\b').hasMatch(n)
          ? '7.1'
          : RegExp(r'\b5\.1\b').hasMatch(n)
              ? '5.1'
              : '';
  if (ch.isNotEmpty) out.add(MediaSpecBadge(ch, 'meta'));

  final codec = (videoCodec ?? '').isNotEmpty
      ? videoCodec!
      : RegExp(r'(h\.?265|x265|hevc)', caseSensitive: false).hasMatch(n)
          ? 'HEVC'
          : RegExp(r'(h\.?264|x264|avc)', caseSensitive: false).hasMatch(n)
              ? 'H.264'
              : RegExp(r'\bav1\b', caseSensitive: false).hasMatch(n)
                  ? 'AV1'
                  : '';
  if (codec.isNotEmpty) out.add(MediaSpecBadge(codec, 'codec'));

  if (bitDepth != null && bitDepth >= 10) {
    out.add(MediaSpecBadge('${bitDepth}bit', 'meta'));
  } else if (RegExp(r'10bit', caseSensitive: false).hasMatch(n)) {
    out.add(MediaSpecBadge('10bit', 'meta'));
  }

  return out;
}
