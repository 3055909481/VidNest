// 海报环境色取色（移动端 / TV 端共用，与桌面端 ambientColor.ts 同思路）
// ------------------------------------------------------------------
// 从当前轮播海报提取主色调，压暗降饱和成整页底色 base：
// Hero 底部渐变终点与整页背景同为 base，交界零接缝、无黑带无光斑。
// - 取色在 128px 宽缩略图解码上完成，开销极小；结果按 URL 缓存。
// - 跳过近黑 / 近白 / 低饱和像素，按色相分桶加权，下半部像素加权更高
//   （底色要与海报下缘衔接）。
// - 失败（网络 / 解码 / 纯灰海报）返回 null，调用方回退固定底色，绝不抛错。
import 'dart:async';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

class AmbientColor {
  static final _cache = <String, Color?>{};
  static final _pending = <String, Future<Color?>>{};

  /// 同步读取已缓存结果：null 表示未取过或取色失败（用 [hasCached] 区分）
  static Color? peek(String? url) => url == null ? null : _cache[url];

  static bool hasCached(String? url) => url != null && _cache.containsKey(url);

  /// 取海报的整页底色（压暗降饱和后的主色）；失败返回 null
  static Future<Color?> baseFor(String? url) {
    if (url == null || url.isEmpty) return Future.value(null);
    if (_cache.containsKey(url)) return Future.value(_cache[url]);
    return _pending.putIfAbsent(url, () async {
      Color? result;
      try {
        result = await _extract(url);
      } catch (_) {
        result = null;
      }
      _cache[url] = result;
      _pending.remove(url);
      return result;
    });
  }

  static Future<Color?> _extract(String url) async {
    // 48px 宽缩略图 + 步长 2 采样（约 600 像素）：与 128px 全量遍历视觉一致但主线程耗时降 30 倍，消除 TV 切焦点卡顿
    final provider = ResizeImage(NetworkImage(url), width: 48);
    final stream = provider.resolve(ImageConfiguration.empty);
    final completer = Completer<ui.Image?>();
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        if (!completer.isCompleted) completer.complete(info.image);
      },
      onError: (_, __) {
        if (!completer.isCompleted) completer.complete(null);
      },
    );
    stream.addListener(listener);
    ui.Image? image;
    try {
      image = await completer.future.timeout(const Duration(seconds: 6), onTimeout: () => null);
    } finally {
      stream.removeListener(listener);
    }
    if (image == null) return null;

    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) return null;
    final bytes = data.buffer.asUint8List();
    final w = image.width;
    final h = image.height;
    if (w == 0 || h == 0) return null;

    // 12 个色相桶，按「饱和度 × 亮度适中度 × 下半部加权」取权重最高的桶
    final buckets = List<double>.filled(12, 0);
    final bucketRgb = List.generate(12, (_) => <double>[0, 0, 0]);
    for (var y = 0; y < h; y += 2) {
      final lowerWeight = 0.55 + (h <= 1 ? 0 : y / (h - 1)) * 1.15;
      for (var x = 0; x < w; x += 2) {
        final i = (y * w + x) * 4;
        if (i + 3 >= bytes.length) break;
        if (bytes[i + 3] < 200) continue;
        final hsl = HSLColor.fromColor(Color.fromARGB(255, bytes[i], bytes[i + 1], bytes[i + 2]));
        if (hsl.lightness < 0.14 || hsl.lightness > 0.9 || hsl.saturation < 0.16) continue;
        final bi = (hsl.hue / 30).floor().clamp(0, 11).toInt();
        final brightWeight = 1 - (hsl.lightness - 0.48).abs() * 1.4;
        final weight = (brightWeight < 0.05 ? 0.05 : brightWeight) * (0.4 + hsl.saturation) * lowerWeight;
        buckets[bi] += weight;
        bucketRgb[bi][0] += bytes[i] * weight;
        bucketRgb[bi][1] += bytes[i + 1] * weight;
        bucketRgb[bi][2] += bytes[i + 2] * weight;
      }
    }

    var best = -1;
    var bestWeight = 0.0;
    for (var i = 0; i < 12; i++) {
      if (buckets[i] > bestWeight) {
        bestWeight = buckets[i];
        best = i;
      }
    }
    // 有效像素太少（近乎纯色 / 纯灰海报）→ 视为取色失败
    if (best < 0 || bestWeight <= 0.5) return null;

    final sum = bucketRgb[best];
    final avg = Color.fromARGB(
      255,
      (sum[0] / bestWeight).round().clamp(0, 255).toInt(),
      (sum[1] / bestWeight).round().clamp(0, 255).toInt(),
      (sum[2] / bestWeight).round().clamp(0, 255).toInt(),
    );
    final hsl = HSLColor.fromColor(avg);
    // 整页底色：保留海报色相，饱和度封顶、明度压到 0.15–0.22（与桌面端同钳制）
    final s = (hsl.saturation * 0.34).clamp(0.07, 0.24).toDouble();
    final l = (0.07 + hsl.lightness * 0.26).clamp(0.15, 0.22).toDouble();
    return HSLColor.fromAHSL(1, hsl.hue, s, l).toColor();
  }
}
