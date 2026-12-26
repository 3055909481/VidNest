// iOS 风格基础组件库（移动端与 TV 端共用；TV 可在此基础上叠加焦点放大）
import 'dart:ui' show ImageFilter;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoSwitch;
import 'package:flutter/services.dart' show KeyDownEvent, LogicalKeyboardKey, MethodChannel, SystemChannels;
import 'package:material_ui/material_ui.dart';

import 'image_cache.dart';
import 'models.dart';
import 'theme.dart';

class VidPalette {
  final Color bg, card, cardHi, text, muted, stroke, accent;
  final bool dark;
  final bool cuvee;
  const VidPalette({
    required this.bg,
    required this.card,
    required this.cardHi,
    required this.text,
    required this.muted,
    required this.stroke,
    required this.accent,
    required this.dark,
    this.cuvee = false,
  });

  factory VidPalette.of(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final isCuvee = dark && theme.colorScheme.primary == VidColors.cuveeAccent;
    if (isCuvee) {
      return const VidPalette(
        bg: VidColors.cuveeBg,
        card: VidColors.cuveeCard,
        cardHi: VidColors.cuveeCardHi,
        text: VidColors.text,
        muted: VidColors.muted,
        stroke: VidColors.stroke,
        accent: VidColors.cuveeAccent,
        dark: true,
        cuvee: true,
      );
    }
    return dark
        ? const VidPalette(
            bg: VidColors.bg,
            card: VidColors.card,
            cardHi: VidColors.cardHi,
            text: VidColors.text,
            muted: VidColors.muted,
            stroke: VidColors.stroke,
            accent: VidColors.accent,
            dark: true,
          )
        : const VidPalette(
            bg: VidColors.lightBg,
            card: VidColors.lightCard,
            cardHi: Color(0xFFE9EBF0),
            text: VidColors.lightText,
            muted: VidColors.lightMuted,
            stroke: VidColors.lightStroke,
            accent: VidColors.accent,
            dark: false,
          );
  }
}

/// 深色影院氛围背景：整页底色 = 当前海报取色压暗后的 base（见 AmbientColor），
/// 与 Hero 底部渐变终点同色，交界零接缝。切海报时约 0.9s 平滑过渡；
/// 未传 [baseColor]（非首页 / 取色失败）时回退固定底色 + 两团低饱和光晕。
/// 不再用模糊海报铺底 + 黑罩：那会让渐变终点与整页底色不一致，
/// 形成黑带与局部光斑（2026-12-23 实机截图问题）。
class AmbientBackground extends StatelessWidget {
  final Widget child;
  final Color? baseColor;
  const AmbientBackground({super.key, required this.child, this.baseColor});

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    final base = (p.dark ? baseColor : null) ?? p.bg;
    return Stack(
      children: [
        Positioned.fill(
          child: AnimatedContainer(
            // 有取色底色时颜色由轮播偏移逐帧驱动，不再叠加动画滞后（否则与 Hero 渐变终点错位出横条）
            duration: baseColor != null ? Duration.zero : const Duration(milliseconds: 900),
            curve: Curves.easeOut,
            color: base,
          ),
        ),
        if (p.dark && baseColor == null) ...[
          Positioned(
            top: -160,
            right: -120,
            child: IgnorePointer(
              child: Container(
                width: 380,
                height: 380,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(colors: [
                    (p.cuvee ? VidColors.cuveeAccent : VidColors.accent).withValues(alpha: 0.15),
                    (p.cuvee ? VidColors.cuveeAccent : VidColors.accent).withValues(alpha: 0.0),
                  ]),
                ),
              ),
            ),
          ),
          Positioned(
            bottom: -220,
            left: -140,
            child: IgnorePointer(
              child: Container(
                width: 420,
                height: 420,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(colors: [Color(0x1F3B5BDB), Color(0x003B5BDB)]),
                ),
              ),
            ),
          ),
        ],
        child,
      ],
    );
  }
}

/// Hero 底部环境色渐变：终点 = 整页底色 base，与 AmbientBackground 同为
/// 0.9s easeOut 过渡，切海报时两者同步变色，交界不出现接缝线。
class AmbientScrim extends StatelessWidget {
  final Color base;
  final bool animate;
  const AmbientScrim({super.key, required this.base, this.animate = true});

  @override
  Widget build(BuildContext context) {
    if (!animate) {
      return DecoratedBox(decoration: BoxDecoration(gradient: VidAmbient.scrimTo(base)));
    }
    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: base),
      duration: const Duration(milliseconds: 900),
      curve: Curves.easeOut,
      builder: (context, color, _) => DecoratedBox(
        decoration: BoxDecoration(gradient: VidAmbient.scrimTo(color ?? base)),
      ),
    );
  }
}

/// 毛玻璃容器（iOS 材质感）
class GlassBox extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final double blur;
  final Color? color;
  final Color? borderColor;
  final VoidCallback? onTap;
  const GlassBox({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.radius = VidRadius.lg,
    this.blur = 24,
    this.color,
    this.borderColor,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    final content = ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            color: color ?? (p.dark ? const Color(0xB3141820) : const Color(0xD9FFFFFF)),
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(color: borderColor ?? p.stroke, width: 0.8),
          ),
          child: child,
        ),
      ),
    );
    if (onTap == null) return content;
    return GestureDetector(onTap: onTap, behavior: HitTestBehavior.opaque, child: content);
  }
}

/// 按品牌文本 + 品牌色识别品牌 key（与 Web BrandLogo 共用的品牌图形语言）
String brandKeyOf(String text, int color) {
  switch (color.toRadixString(16)) {
    case 'ff52b54b': return 'emby';
    case 'ff00a4dc': return 'jellyfin';
    case 'ffe5a00d': return 'plex';
    case 'ffff7a45': return 'fnos';
    case 'ff2f7cf6': return 'ugnas';
    case 'ff7c5cff': return 'zspace';
    case 'ffe64980': return 'kinoflow';
    case 'ff0ea5a0': return 'custom';
    case 'ff6b7280': return 'other';
    case 'ff6b5bd6': return 'aliyun';
    case 'ff2b6ef2': return 'baidu';
    case 'ff1d9bf0': return 'quark';
    case 'ff3b5bdb': return '115';
    case 'ff0e8fd6': return 'tianyi';
    case 'ffff7a00': return 'unicom';
    case 'ff1a86d0': return 'china_mobile';
    case 'fff08c1a': return 'guangya';
    case 'ff3b6ef5': return '123pan';
    case 'ff12aa8c': return text == 'A' ? 'alist' : 'pikpak';
    case 'ff0364b8': return 'onedrive';
    case 'ffe0a026': return 'google_drive';
    case 'ff0061ff': return 'dropbox';
    case 'ff5a5a5e': return 'cloud';
    case 'fff5c451': return 'local';
    case 'ff2563eb': return text == 'S' ? 'smb' : 'other';
    case 'ff0e9ca5': return 'webdav';
  }
  return 'other';
}

/// 拥有真实官方图标的品牌 key（packages/vidnest_core/assets/brands/<key>.png）
/// 素材来自 App Store 官方应用图标 / simple-icons，本地打包，无运行时外网依赖。
const Set<String> _brandAssetKeys = {
  'emby', 'jellyfin', 'plex', 'fnos', 'ugnas', 'zspace',
  'aliyun', 'baidu', 'quark', '115', 'tianyi', 'china_mobile', 'unicom', 'guangya', '123pan', 'pikpak',
  'onedrive', 'google_drive', 'dropbox', 'synology', 'alist',
};

/// 品牌图标：官方真实应用图标（圆角方形 App 图标）；非品牌类目或资源缺失时回退手绘图形。
class VinBrandIcon extends StatelessWidget {
  final String text;
  final int color;
  final double size;
  final double fontSize;
  /// 自定义服务器图标地址（Emby 图标库 / 自定义 URL）；加载失败自动回退品牌图标
  final String? iconUrl;
  const VinBrandIcon({super.key, required this.text, required this.color, this.size = 38, this.fontSize = 15, this.iconUrl});

  @override
  Widget build(BuildContext context) {
    final key = brandKeyOf(text, color);
    final radius = BorderRadius.circular(size * 0.24);
    final fallback = Container(
      color: Colors.white,
      alignment: Alignment.center,
      child: CustomPaint(painter: _BrandGlyphPainter(key: key, brand: Color(color)), size: Size.square(size)),
    );
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.26), blurRadius: size * 0.22, offset: Offset(0, size * 0.06)),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: () {
          final base = _brandAssetKeys.contains(key)
              ? Image.asset(
                  'packages/vidnest_core/assets/brands/$key.png',
                  fit: BoxFit.cover,
                  filterQuality: FilterQuality.medium,
                  errorBuilder: (_, __, ___) => fallback,
                )
              : fallback;
          final custom = (iconUrl ?? '').trim();
          if (custom.isEmpty) return base;
          return VinCachedImage(
            url: custom,
            fit: BoxFit.cover,
            cacheWidth: 128,
            filterQuality: FilterQuality.medium,
            placeholder: base,
            errorBuilder: (_, __, ___) => base,
          );
        }(),
      ),
    );
  }
}

class _BrandGlyphPainter extends CustomPainter {
  final String key;
  final Color brand;
  const _BrandGlyphPainter({required this.key, required this.brand});

  @override
  void paint(Canvas canvas, Size size) {
    final u = size.width / 24;
    Paint fill(Color c) => Paint()..color = c..style = PaintingStyle.fill;
    Paint line(Color c, double w) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * u
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    RRect rr(double l, double t, double w, double h, double r) =>
        RRect.fromRectAndRadius(Rect.fromLTWH(l * u, t * u, w * u, h * u), Radius.circular(r * u));
    Path poly(List<List<double>> pts) {
      final p = Path()..moveTo(pts.first[0] * u, pts.first[1] * u);
      for (final q in pts.skip(1)) {
        p.lineTo(q[0] * u, q[1] * u);
      }
      return p..close();
    }
    void txt(String s, double fs, Color c, {double dy = 0}) {
      final tp = TextPainter(
        text: TextSpan(text: s, style: TextStyle(color: c, fontSize: fs * u, fontWeight: FontWeight.w800, height: 1, fontFamily: 'sans-serif')),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset((24 * u - tp.width) / 2, (24 * u - tp.height) / 2 + dy * u));
    }
    void cloud(double cx, double cy, double r, Color c) {
      final p = fill(c);
      canvas.drawCircle(Offset((cx - r * 0.6) * u, (cy + r * 0.25) * u), r * 0.52 * u, p);
      canvas.drawCircle(Offset(cx * u, cy * u), r * 0.7 * u, p);
      canvas.drawCircle(Offset((cx + r * 0.65) * u, (cy + r * 0.28) * u), r * 0.5 * u, p);
      canvas.drawRRect(RRect.fromRectAndRadius(
          Rect.fromLTWH((cx - r) * u, (cy + r * 0.16) * u, r * 2 * u, r * 0.72 * u), Radius.circular(r * 0.3 * u)), p);
    }

    switch (key) {
      case 'emby':
        canvas.drawPath(poly([[12, 5.4], [18.6, 12], [12, 18.6], [5.4, 12]]), fill(const Color(0xFF52B54B)));
        canvas.drawPath(poly([[9.6, 8.8], [9.6, 15.2], [15.2, 12]]), fill(Colors.white));
      case 'jellyfin':
        final ring = Path()
          ..fillType = PathFillType.evenOdd
          ..addPath(poly([[12, 4.2], [4.4, 17.2], [19.6, 17.2]]), Offset.zero)
          ..addPath(poly([[12, 9.8], [8.4, 15.4], [15.6, 15.4]]), Offset.zero);
        canvas.drawPath(ring, fill(const Color(0xFF4F7CFF)));
      case 'plex':
        canvas.drawRRect(rr(5.4, 5.4, 13.2, 13.2, 3.6), fill(const Color(0xFF1F2328)));
        final gold = fill(const Color(0xFFE5A00D));
        canvas.drawPath(poly([[10.4, 7.2], [14.6, 12], [10.4, 16.8], [12.6, 16.8], [16.6, 12], [12.6, 7.2]]), gold);
        canvas.drawPath(poly([[7.2, 7.2], [11.4, 12], [7.2, 16.8], [9.4, 16.8], [13.4, 12], [9.4, 7.2]]), gold);
      case 'fnos':
        canvas.drawCircle(Offset(12 * u, 12 * u), 7.6 * u, fill(const Color(0xFF2F7CFF)));
        canvas.drawPath(Path()..moveTo(8.2 * u, 8.8 * u)..lineTo(12 * u, 13.2 * u)..lineTo(15.8 * u, 8.8 * u), line(Colors.white, 1.9));
        canvas.drawPath(poly([[10.4, 12.4], [13.6, 12.4], [12, 16.2]]), fill(Colors.white));
      case 'ugnas':
        canvas.drawCircle(Offset(12 * u, 12 * u), 7.6 * u, fill(const Color(0xFF2B3038)));
        canvas.drawRRect(rr(6.8, 7.0, 10.4, 3.4, 1.2), fill(Colors.white));
        canvas.drawRRect(rr(6.8, 12.9, 10.4, 3.4, 1.2), fill(Colors.white));
        canvas.drawCircle(Offset(8.6 * u, 8.7 * u), 0.7 * u, fill(const Color(0xFF2B3038)));
        canvas.drawCircle(Offset(8.6 * u, 14.6 * u), 0.7 * u, fill(const Color(0xFF2B3038)));
        canvas.drawLine(Offset(10 * u, 8.7 * u), Offset(15.4 * u, 8.7 * u), line(const Color(0xFF2B3038), 0.9));
        canvas.drawLine(Offset(10 * u, 14.6 * u), Offset(15.4 * u, 14.6 * u), line(const Color(0xFF2B3038), 0.9));
      case 'zspace':
        canvas.drawCircle(Offset(12 * u, 12 * u), 7.6 * u, fill(const Color(0xFF4356FF)));
        canvas.drawPath(poly([[7.6, 7.2], [16.4, 7.2], [16.4, 9.3], [10.9, 13.9], [16.4, 13.9], [16.4, 16.6], [7.6, 16.6], [7.6, 14.5], [13.1, 9.9], [7.6, 9.9]]), fill(Colors.white));
      case 'kinoflow':
        canvas.drawRRect(rr(5.4, 5.4, 13.2, 13.2, 3.8), fill(const Color(0xFFE64980)));
        canvas.drawPath(poly([[9.1, 7.3], [10.8, 7.3], [10.8, 10.3], [13.2, 7.3], [15.3, 7.3], [12.4, 10.8], [15.6, 16.6], [13.4, 16.6], [11.2, 12.4], [10.8, 12.8], [10.8, 16.6], [9.1, 16.6]]), fill(Colors.white));
      case 'custom':
        canvas.drawRRect(rr(5.4, 5.4, 13.2, 13.2, 3.8), fill(const Color(0xFF0EA5A0)));
        canvas.drawPath(Path()..moveTo(10.2 * u, 8.9 * u)..lineTo(7.4 * u, 12 * u)..lineTo(10.2 * u, 15.1 * u), line(Colors.white, 1.3));
        canvas.drawPath(Path()..moveTo(13.8 * u, 8.9 * u)..lineTo(16.6 * u, 12 * u)..lineTo(13.8 * u, 15.1 * u), line(Colors.white, 1.3));
        canvas.drawLine(Offset(13.0 * u, 8.0 * u), Offset(11.0 * u, 16.0 * u), line(Colors.white, 1.2));
      case 'local':
        canvas.drawRRect(rr(5.0, 6.2, 14.0, 11.6, 2.6), fill(const Color(0xFF3B8EF5)));
        canvas.drawRRect(rr(5.0, 6.2, 14.0, 6.2, 2.6), fill(const Color(0xFF6FB2FF)));
        canvas.drawRRect(rr(7.0, 8.5, 10.0, 1.7, 0.85), fill(Colors.white.withValues(alpha: 0.86)));
        canvas.drawCircle(Offset(16.1 * u, 15.2 * u), 0.85 * u, fill(const Color(0xFFD8FBE8)));
      case 'smb':
        canvas.drawCircle(Offset(12 * u, 12 * u), 10.2 * u, line(const Color(0xFF1A8CFF), 1.3));
        txt('SMB', 4.7, const Color(0xFF1A8CFF));
      case 'webdav':
        canvas.drawCircle(Offset(12 * u, 12 * u), 10.2 * u, line(const Color(0xFF1A8CFF), 1.3));
        txt('DAV', 5.1, const Color(0xFF1A8CFF));
      case 'synology':
        canvas.drawRRect(rr(4.3, 6.3, 15.4, 11.4, 3), fill(const Color(0xFFF1F5F9)));
        txt('Synology', 3.1, const Color(0xFF1F2A37));
        canvas.drawCircle(Offset(6.3 * u, 8.0 * u), 0.5 * u, fill(const Color(0xFF2B7FFF)));
      case 'alist':
        txt('A', 12.0, const Color(0xFF12AA8C));
        canvas.drawLine(Offset(16.6 * u, 7.6 * u), Offset(18.8 * u, 7.6 * u), line(const Color(0xFF12AA8C), 1.1));
        canvas.drawLine(Offset(16.6 * u, 10.2 * u), Offset(18.8 * u, 10.2 * u), line(const Color(0xFF12AA8C), 1.1));
      case 'aliyun':
        canvas.drawCircle(Offset(12 * u, 12 * u), 5.6 * u, line(const Color(0xFF5568FF), 2.4));
        canvas.drawCircle(Offset(16.9 * u, 16.9 * u), 1.9 * u, fill(Colors.white));
        canvas.drawCircle(Offset(12 * u, 12 * u), 2.0 * u, fill(const Color(0xFF5B6CFF)));
      case 'baidu':
        final body = Paint()..color = Colors.white..style = PaintingStyle.fill;
        final rim = line(const Color(0xFF2B7FFF), 1.7);
        for (final c in const [[10.1, 10.2], [13.9, 10.2], [12.0, 13.9]]) {
          canvas.drawCircle(Offset(c[0] * u, c[1] * u), 3.2 * u, body);
          canvas.drawCircle(Offset(c[0] * u, c[1] * u), 3.2 * u, rim);
        }
        canvas.drawCircle(Offset(12 * u, 12 * u), 1.55 * u, fill(const Color(0xFFFF4D4F)));
      case 'quark':
        canvas.drawCircle(Offset(11.4 * u, 11.4 * u), 5.1 * u, line(const Color(0xFF4D6BFF), 2.3));
        canvas.drawLine(Offset(15.2 * u, 15.2 * u), Offset(17.6 * u, 17.6 * u), line(const Color(0xFF4D6BFF), 2.3));
      case '115':
        txt('5', 13.5, const Color(0xFF1769F0));
      case 'tianyi':
        cloud(12, 11.6, 6.0, const Color(0xFF20A0FF));
        canvas.drawCircle(Offset(15.8 * u, 14.4 * u), 1.45 * u, fill(const Color(0xFFFF4D6A)));
      case 'china_mobile':
        canvas.drawArc(Rect.fromCircle(center: Offset(12 * u, 12 * u), radius: 5.2 * u), 0.55, 5.15, false, line(const Color(0xFF1F8BFF), 2.3));
        canvas.drawCircle(Offset(15.2 * u, 14.8 * u), 1.6 * u, fill(const Color(0xFF22C36B)));
      case 'unicom':
        canvas.drawCircle(Offset(9.9 * u, 12 * u), 3.3 * u, line(const Color(0xFFFF7A00), 1.7));
        canvas.drawCircle(Offset(14.1 * u, 12 * u), 3.3 * u, line(const Color(0xFFFF7A00), 1.7));
        canvas.drawCircle(Offset(12 * u, 12 * u), 1.5 * u, fill(const Color(0xFFFF7A00)));
      case 'guangya':
        canvas.drawRRect(rr(5.4, 5.4, 13.2, 13.2, 3.8), fill(const Color(0xFFFF8A1A)));
        canvas.drawArc(Rect.fromCircle(center: Offset(12 * u, 12 * u), radius: 4.1 * u), 2.6, 3.5, false, line(Colors.white, 1.6));
        canvas.drawPath(poly([[14.3, 12.0], [15.6, 14.2], [17.0, 12.0]]), fill(Colors.white));
      case '123pan':
        canvas.drawRRect(rr(5.4, 5.4, 13.2, 13.2, 3.8), fill(const Color(0xFF2F6BFF)));
        txt('123', 6.0, Colors.white);
      case 'pikpak':
        canvas.drawRRect(rr(5.4, 5.4, 13.2, 13.2, 3.8), fill(const Color(0xFF12AA8C)));
        canvas.drawRRect(rr(8.4, 7.3, 2.3, 9.5, 1.1), fill(Colors.white));
        canvas.drawRRect(rr(8.4, 7.3, 6.4, 5.1, 2.4), fill(Colors.white));
        canvas.drawRRect(rr(10.7, 9.2, 2.9, 1.6, 0.8), fill(const Color(0xFF12AA8C)));
      case 'onedrive':
        cloud(12, 11.8, 6.2, const Color(0xFF1A86FF));
      case 'cloud':
        cloud(12, 11.8, 6.2, const Color(0xFF4A9DF7));
      case 'google_drive':
        canvas.drawPath(poly([[12, 4.2], [4.7, 17], [8.6, 14.5], [12, 8.8]]), fill(const Color(0xFF00AC47)));
        canvas.drawPath(poly([[12, 4.2], [19.3, 17], [15.4, 14.5], [12, 8.8]]), fill(const Color(0xFFFFBA00)));
        canvas.drawPath(poly([[4.7, 17], [19.3, 17], [15.4, 14.5], [8.6, 14.5]]), fill(const Color(0xFF2684FC)));
      case 'dropbox':
        final blue = fill(const Color(0xFF0061FF));
        canvas.drawPath(poly([[8.2, 6.4], [11.9, 8.8], [8.2, 11.2], [4.5, 8.8]]), blue);
        canvas.drawPath(poly([[15.8, 6.4], [19.5, 8.8], [15.8, 11.2], [12.1, 8.8]]), blue);
        canvas.drawPath(poly([[8.2, 11.8], [11.9, 14.2], [8.2, 16.6], [4.5, 14.2]]), blue);
        canvas.drawPath(poly([[15.8, 11.8], [19.5, 14.2], [15.8, 16.6], [12.1, 14.2]]), blue);
        canvas.drawPath(poly([[12, 14.8], [15.2, 16.8], [12, 18.8], [8.8, 16.8]]), fill(const Color(0xFF7FB3FF)));
      default:
        canvas.drawCircle(Offset(12 * u, 12 * u), 7.6 * u, fill(const Color(0xFF6B7280)));
        canvas.drawCircle(Offset(12 * u, 12 * u), 3.8 * u, line(Colors.white, 1.4));
        canvas.drawPath(poly([[10.8, 10], [10.8, 14], [14.4, 12]]), fill(Colors.white));
    }
  }

  @override
  bool shouldRepaint(covariant _BrandGlyphPainter old) => old.key != key || old.brand != brand;
}

class VinSectionTitle extends StatelessWidget {
  final String title;
  final String? subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;
  const VinSectionTitle(this.title, {super.key, this.subtitle, this.actionLabel, this.onAction});

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(color: p.text, fontSize: 19, fontWeight: FontWeight.w700, letterSpacing: -0.2)),
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(subtitle!, style: TextStyle(color: p.muted, fontSize: 12.5)),
                  ),
              ],
            ),
          ),
          if (actionLabel != null && onAction != null)
            GestureDetector(
              onTap: onAction,
              behavior: HitTestBehavior.opaque,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                child: Text(actionLabel!, style: const TextStyle(color: VidColors.accent, fontSize: 13.5, fontWeight: FontWeight.w600)),
              ),
            ),
        ],
      ),
    );
  }
}

/// 通用圆角卡片分组（列表项之间带分隔线）
class VinListCard extends StatelessWidget {
  final List<Widget> children;
  final EdgeInsetsGeometry? margin;
  const VinListCard({super.key, required this.children, this.margin});

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      rows.add(children[i]);
      if (i != children.length - 1) {
        rows.add(Padding(
          padding: const EdgeInsets.only(left: 64),
          child: Divider(height: 1, thickness: 0.7, color: p.stroke),
        ));
      }
    }
    return Container(
      margin: margin ?? const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: p.card,
        borderRadius: BorderRadius.circular(VidRadius.lg),
        border: Border.all(color: p.dark ? const Color(0x0FFFFFFF) : const Color(0x0D000000), width: 0.8),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: rows),
    );
  }
}

/// 类型选择行：彩色图标 + 名称 + 一句说明 + 右箭头
class VinTypeRow extends StatelessWidget {
  final String brandText;
  final int brandColor;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final Widget? trailing;
  const VinTypeRow({
    super.key,
    required this.brandText,
    required this.brandColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(
          children: [
            VinBrandIcon(text: brandText, color: brandColor, size: 40),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: TextStyle(color: p.text, fontSize: 15.5, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.muted, fontSize: 12.5)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            trailing ?? Icon(Icons.chevron_right_rounded, color: p.muted, size: 22),
          ],
        ),
      ),
    );
  }
}

/// 遥控器/键盘可聚焦容器：D-pad OK / Enter / Space 触发 onTap，聚焦时高亮，
/// 并可自动滚动到可视区域（TV 10 尺界面通用）
const MethodChannel _vinUpdaterChannel = MethodChannel('vidnest/updater');

/// 强制弹出系统软键盘：Android TV 常把遥控器识别成物理键盘导致 TextField 聚焦也不弹键盘。
/// 先用原生 SHOW_FORCED 对 FlutterView 强弹（带延迟补弹兜底），再触发 Flutter TextInput.show 绑定输入连接。
Future<void> forceShowSoftKeyboard() async {
  try {
    await _vinUpdaterChannel.invokeMethod<void>('showSoftKeyboard');
  } catch (_) {}
  try {
    await SystemChannels.textInput.invokeMethod<void>('TextInput.show');
  } catch (_) {}
}

bool vinActivateKey(LogicalKeyboardKey k) =>
    k == LogicalKeyboardKey.select ||
    k == LogicalKeyboardKey.enter ||
    k == LogicalKeyboardKey.numpadEnter ||
    k == LogicalKeyboardKey.space ||
    k == LogicalKeyboardKey.gameButtonA;

class VinFocusable extends StatefulWidget {
  final Widget Function(BuildContext context, bool focused) builder;
  final VoidCallback? onTap;
  final bool autofocus;
  final bool enabled;
  final bool ensureVisibleOnFocus;
  final FocusNode? focusNode;
  final ValueChanged<bool>? onFocusChange;
  final KeyEventResult Function(FocusNode node, KeyEvent event)? onKeyEvent;
  const VinFocusable({
    super.key,
    required this.builder,
    this.onTap,
    this.autofocus = false,
    this.enabled = true,
    this.ensureVisibleOnFocus = true,
    this.focusNode,
    this.onFocusChange,
    this.onKeyEvent,
  });

  @override
  State<VinFocusable> createState() => _VinFocusableState();
}

class _VinFocusableState extends State<VinFocusable> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      canRequestFocus: widget.enabled,
      onFocusChange: (f) {
        if (mounted) setState(() => _focused = f);
        widget.onFocusChange?.call(f);
        if (f && widget.ensureVisibleOnFocus) {
          Scrollable.ensureVisible(context,
              alignment: 0.5, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic);
        }
      },
      onKeyEvent: (node, e) {
        final custom = widget.onKeyEvent?.call(node, e);
        if (custom != null && custom != KeyEventResult.ignored) return custom;
        if (!widget.enabled) return KeyEventResult.ignored;
        if (e is KeyDownEvent && vinActivateKey(e.logicalKey)) {
          widget.onTap?.call();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: widget.enabled ? widget.onTap : null,
        behavior: HitTestBehavior.opaque,
        child: widget.builder(context, _focused),
      ),
    );
  }
}

class VinPrimaryButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool busy;
  final bool expand;
  final bool danger;
  final FocusNode? focusNode;
  final bool autofocus;
  final KeyEventResult Function(FocusNode node, KeyEvent event)? onKeyEvent;
  const VinPrimaryButton({
    super.key,
    required this.label,
    this.icon,
    this.onTap,
    this.busy = false,
    this.expand = true,
    this.danger = false,
    this.focusNode,
    this.autofocus = false,
    this.onKeyEvent,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null && !busy;
    final gradient = danger
        ? const LinearGradient(colors: [Color(0xFFFF6B61), Color(0xFFE23D34)])
        : VidGradients.accent;
    return VinFocusable(
      onTap: enabled ? onTap : null,
      enabled: enabled,
      focusNode: focusNode,
      autofocus: autofocus,
      onKeyEvent: onKeyEvent,
      builder: (context, focused) => Opacity(
        opacity: enabled ? 1 : 0.55,
        child: Container(
          width: expand ? double.infinity : null,
          height: 50,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          foregroundDecoration: focused
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(color: Colors.white, width: 2.5),
                )
              : null,
          decoration: BoxDecoration(
            gradient: gradient,
            borderRadius: BorderRadius.circular(15),
            boxShadow: [
              BoxShadow(
                color: (danger ? const Color(0xFFFF5A50) : VidColors.accent).withValues(alpha: focused ? 0.55 : 0.3),
                blurRadius: focused ? 24 : 18,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
            children: [
              if (busy) ...[
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                ),
                const SizedBox(width: 8),
              ] else if (icon != null) ...[
                Icon(icon, color: Colors.white, size: 19),
                const SizedBox(width: 7),
              ],
              Flexible(
                child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false,
                    style: const TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w700, letterSpacing: 0.1)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class VinGhostButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool expand;
  final FocusNode? focusNode;
  final bool autofocus;
  final KeyEventResult Function(FocusNode node, KeyEvent event)? onKeyEvent;
  const VinGhostButton({
    super.key,
    required this.label,
    this.icon,
    this.onTap,
    this.expand = true,
    this.focusNode,
    this.autofocus = false,
    this.onKeyEvent,
  });

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    return VinFocusable(
      onTap: onTap,
      enabled: onTap != null,
      focusNode: focusNode,
      autofocus: autofocus,
      onKeyEvent: onKeyEvent,
      builder: (context, focused) => Container(
        width: expand ? double.infinity : null,
        height: 50,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        decoration: BoxDecoration(
          color: focused ? (p.dark ? const Color(0xFF2B3444) : Colors.white) : p.cardHi,
          borderRadius: BorderRadius.circular(15),
          border: Border.all(color: focused ? VidColors.accentBright : p.stroke, width: focused ? 2.2 : 0.8),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
          children: [
            if (icon != null) ...[Icon(icon, color: p.text, size: 18), const SizedBox(width: 6)],
            Flexible(
              child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false,
                  style: TextStyle(color: p.text, fontSize: 15, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      ),
    );
  }
}

/// iOS 风格输入框（带标题与底部说明；支持遥控器焦点高亮、方向键显式离开与 TV 强制软键盘）
class VinField extends StatefulWidget {
  final String? label;
  final TextEditingController controller;
  final String placeholder;
  final bool obscure;
  final TextInputType? keyboardType;
  final String? helper;
  final ValueChanged<String>? onChanged;
  final bool autofocus;
  final bool enabled;
  final String? errorText;
  final Widget? suffix;
  final FocusNode? focusNode;
  final VoidCallback? onArrowUp;
  final VoidCallback? onArrowDown;
  final bool tvKeyboardOnOk;
  final Future<void> Function()? keyboardShower;
  const VinField({
    super.key,
    this.label,
    required this.controller,
    this.placeholder = '',
    this.obscure = false,
    this.keyboardType,
    this.helper,
    this.onChanged,
    this.autofocus = false,
    this.enabled = true,
    this.errorText,
    this.suffix,
    this.focusNode,
    this.onArrowUp,
    this.onArrowDown,
    this.tvKeyboardOnOk = false,
    this.keyboardShower,
  });

  @override
  State<VinField> createState() => _VinFieldState();
}

class _VinFieldState extends State<VinField> {
  FocusNode? _ownedNode;
  FocusNode get _node => widget.focusNode ?? (_ownedNode ??= FocusNode());
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _node.addListener(_onNodeChanged);
  }

  @override
  void didUpdateWidget(covariant VinField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      (oldWidget.focusNode ?? _ownedNode)?.removeListener(_onNodeChanged);
      _node.addListener(_onNodeChanged);
    }
  }

  void _onNodeChanged() {
    if (mounted && _focused != _node.hasFocus) setState(() => _focused = _node.hasFocus);
  }

  @override
  void dispose() {
    _node.removeListener(_onNodeChanged);
    _ownedNode?.dispose();
    super.dispose();
  }

  void _selectAllText() {
    widget.controller.selection = TextSelection(baseOffset: 0, extentOffset: widget.controller.text.length);
  }

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    final borderColor = widget.errorText != null
        ? VidColors.danger.withValues(alpha: 0.7)
        : (_focused ? VidColors.accentBright : p.stroke);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.label != null)
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 7),
            child: Text(widget.label!, style: TextStyle(color: p.muted, fontSize: 12.5, fontWeight: FontWeight.w500)),
          ),
        Focus(
          canRequestFocus: false,
          onKeyEvent: (node, event) {
            if (event is! KeyDownEvent) return KeyEventResult.ignored;
            if (event.logicalKey == LogicalKeyboardKey.arrowDown || event.logicalKey == LogicalKeyboardKey.arrowUp) {
              final up = event.logicalKey == LogicalKeyboardKey.arrowUp;
              if (up && widget.onArrowUp != null) {
                widget.onArrowUp!.call();
                return KeyEventResult.handled;
              } else if (!up && widget.onArrowDown != null) {
                widget.onArrowDown!.call();
                return KeyEventResult.handled;
              } else if (widget.tvKeyboardOnOk) {
                // TV 统一外层焦点链接管上下移动，这里放行让事件冒泡
                return KeyEventResult.ignored;
              } else {
                final dir = up ? TraversalDirection.up : TraversalDirection.down;
                FocusScope.of(context).focusInDirection(dir);
                return KeyEventResult.handled;
              }
            }
            // TV 遥控器在地址输入框上按 OK/Select：强制弹出系统软键盘并全选当前文本便于直接覆盖输入
            if (widget.tvKeyboardOnOk &&
                (event.logicalKey == LogicalKeyboardKey.select ||
                    event.logicalKey == LogicalKeyboardKey.gameButtonA ||
                    event.logicalKey == LogicalKeyboardKey.numpadEnter ||
                    event.logicalKey == LogicalKeyboardKey.enter)) {
              if (!_node.hasFocus) _node.requestFocus();
              _selectAllText();
              (widget.keyboardShower ?? forceShowSoftKeyboard)();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Container(
            decoration: BoxDecoration(
              color: _focused ? p.cardHi.withValues(alpha: 1) : p.cardHi,
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: borderColor, width: _focused ? 2.2 : 0.9),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    focusNode: _node,
                    controller: widget.controller,
                    obscureText: widget.obscure,
                    keyboardType: widget.keyboardType,
                    autofocus: widget.autofocus,
                    enabled: widget.enabled,
                    onChanged: widget.onChanged,
                    onTap: () {
                      if (widget.tvKeyboardOnOk) {
                        _selectAllText();
                        (widget.keyboardShower ?? forceShowSoftKeyboard)();
                      }
                    },
                    style: TextStyle(color: p.text, fontSize: 15.5, fontWeight: FontWeight.w500),
                    cursorColor: VidColors.accent,
                    decoration: InputDecoration(
                      hintText: widget.placeholder,
                      hintStyle: TextStyle(color: p.muted.withValues(alpha: 0.65), fontSize: 15, fontWeight: FontWeight.w400),
                      border: InputBorder.none,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 15),
                    ),
                  ),
                ),
                if (widget.suffix != null) widget.suffix!,
              ],
            ),
          ),
        ),
        if (widget.errorText != null)
          Padding(
            padding: const EdgeInsets.only(left: 4, top: 6),
            child: Text(widget.errorText!, style: const TextStyle(color: VidColors.danger, fontSize: 12)),
          )
        else if (widget.helper != null)
          Padding(
            padding: const EdgeInsets.only(left: 4, top: 7),
            child: Text(widget.helper!, style: TextStyle(color: p.muted, fontSize: 12, height: 1.5)),
          ),
      ],
    );
  }
}

class VinSegmentedOption<T> {
  final T value;
  final String label;
  const VinSegmentedOption(this.value, this.label);
}

/// 分段控件（iOS 风胶囊切换）
class VinSegmented<T> extends StatelessWidget {
  final List<VinSegmentedOption<T>> options;
  final T value;
  final ValueChanged<T> onChanged;
  const VinSegmented({super.key, required this.options, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    final index = options.indexWhere((o) => o.value == value).clamp(0, options.length - 1);
    return Container(
      height: 40,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: p.dark ? const Color(0xFF181D27) : const Color(0xFFE4E7EE),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: List.generate(options.length, (i) {
          final active = i == index;
          return Expanded(
            child: VinFocusable(
              onTap: () => onChanged(options[i].value),
              ensureVisibleOnFocus: false,
              builder: (context, focused) => AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: focused
                      ? (p.dark ? const Color(0xFF33405A) : const Color(0xFFF6FFFC))
                      : (active ? (p.dark ? const Color(0xFF283040) : Colors.white) : Colors.transparent),
                  borderRadius: BorderRadius.circular(9.5),
                  border: focused ? Border.all(color: VidColors.accentBright, width: 1.8) : null,
                  boxShadow: active && !p.dark
                      ? [const BoxShadow(color: Color(0x14000000), blurRadius: 6, offset: Offset(0, 2))]
                      : null,
                ),
                child: Text(
                  options[i].label,
                  style: TextStyle(
                    color: active || focused ? (p.dark ? VidColors.accentBright : p.text) : p.muted,
                    fontSize: 13.5,
                    fontWeight: active || focused ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}

class VinSwitchRow extends StatelessWidget {
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  const VinSwitchRow({super.key, required this.title, this.subtitle, required this.value, this.onChanged});

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(color: p.text, fontSize: 15, fontWeight: FontWeight.w500)),
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(subtitle!, style: TextStyle(color: p.muted, fontSize: 12, height: 1.45)),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Transform.scale(
            scale: 0.86,
            child: CupertinoSwitch(
              value: value,
              activeTrackColor: VidColors.accent,
              onChanged: onChanged == null ? null : (v) => onChanged!(v),
            ),
          ),
        ],
      ),
    );
  }
}

/// 折叠面板（高级设置 / 帮助说明）
class VinExpandable extends StatelessWidget {
  final String title;
  final String? subtitle;
  final bool expanded;
  final VoidCallback onToggle;
  final Widget child;
  const VinExpandable({
    super.key,
    required this.title,
    this.subtitle,
    required this.expanded,
    required this.onToggle,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    return Container(
      decoration: BoxDecoration(
        color: p.card,
        borderRadius: BorderRadius.circular(VidRadius.lg),
        border: Border.all(color: p.dark ? const Color(0x0FFFFFFF) : const Color(0x0D000000), width: 0.8),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          GestureDetector(
            onTap: onToggle,
            behavior: HitTestBehavior.opaque,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: TextStyle(color: p.text, fontSize: 15, fontWeight: FontWeight.w600)),
                        if (subtitle != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.muted, fontSize: 12)),
                          ),
                      ],
                    ),
                  ),
                  AnimatedRotation(
                    turns: expanded ? 0.25 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: Icon(Icons.chevron_right_rounded, color: p.muted, size: 22),
                  ),
                ],
              ),
            ),
          ),
          AnimatedCrossFade(
            firstChild: const SizedBox(width: double.infinity),
            secondChild: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: child,
            ),
            crossFadeState: expanded ? CrossFadeState.showSecond : CrossFadeState.showFirst,
            duration: const Duration(milliseconds: 200),
          ),
        ],
      ),
    );
  }
}

class VinEmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final List<Widget> actions;
  final EdgeInsetsGeometry padding;
  const VinEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.actions = const [],
    this.padding = const EdgeInsets.fromLTRB(28, 48, 28, 24),
  });

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    return Padding(
      padding: padding,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: p.card,
              border: Border.all(color: p.stroke, width: 0.8),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [VidColors.accent.withValues(alpha: 0.22), VidColors.accent.withValues(alpha: 0.04)],
              ),
            ),
            child: Icon(icon, size: 34, color: VidColors.accentBright),
          ),
          const SizedBox(height: 18),
          Text(title, style: TextStyle(color: p.text, fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text(message, textAlign: TextAlign.center, style: TextStyle(color: p.muted, fontSize: 13.5, height: 1.65)),
          const SizedBox(height: 22),
          ...actions,
        ],
      ),
    );
  }
}

class PosterCard extends StatelessWidget {
  final LibraryItem item;
  final VoidCallback onTap;
  final String? heroTag;
  final double? width;
  final bool showTitle;
  final String? badge;
  final bool focusable;
  final bool landscape;

  const PosterCard({
    super.key,
    required this.item,
    required this.onTap,
    this.heroTag,
    this.width,
    this.showTitle = true,
    this.badge,
    this.focusable = false,
    this.landscape = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    final url = landscape
        ? ((item.backdrop ?? '').isNotEmpty ? item.backdrop! : (item.poster ?? ''))
        : ((item.poster ?? '').isNotEmpty ? item.poster! : (item.backdrop ?? ''));
    Widget poster = ClipRRect(
      borderRadius: BorderRadius.circular(landscape ? 13 : 14),
      child: AspectRatio(
        aspectRatio: landscape ? 16 / 9 : 2 / 3,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (url.isNotEmpty)
              VinCachedImage(
                url: url,
                fit: BoxFit.cover,
                cacheWidth: landscape ? 480 : 320,
                placeholder: _posterFallback(p),
                errorBuilder: (_, __, ___) => _posterFallback(p),
              )
            else
              _posterFallback(p),
            // 底部轻微渐变压暗便于阅读标题
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 54,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Colors.black.withValues(alpha: 0.62)],
                  ),
                ),
              ),
            ),
            if (badge != null)
              Positioned(
                left: 8,
                top: 8,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.58),
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Text(badge!, style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w700)),
                ),
              ),
            if (item.rating != null && item.rating! > 0)
              Positioned(
                right: 8,
                bottom: 7,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(item.rating!.toStringAsFixed(1),
                      style: const TextStyle(color: VidColors.gold, fontSize: 10.5, fontWeight: FontWeight.w700)),
                ),
              ),
          ],
        ),
      ),
    );
    if (heroTag != null) poster = Hero(tag: heroTag!, child: poster);

    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        poster,
        if (showTitle) ...[
          const SizedBox(height: 7),
          Text(
            item.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: p.text, fontSize: 13, fontWeight: FontWeight.w600),
          ),
          if (item.year != null)
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Text('${item.year}', style: TextStyle(color: p.muted, fontSize: 11.5)),
            ),
        ],
      ],
    );

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: width == null ? column : SizedBox(width: width, child: column),
    );
  }

  Widget _posterFallback(VidPalette p) {
    final seed = item.title.isEmpty ? 1 : item.title.codeUnitAt(0);
    final colors = p.dark
        ? [Color.lerp(const Color(0xFF1A2233), VidColors.accent, 0.16)!, const Color(0xFF10141D)]
        : [const Color(0xFFDDE3EC), const Color(0xFFC8D0DD)];
    return Container(
      decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colors)),
      alignment: Alignment.center,
      child: Text(
        item.title.isNotEmpty ? item.title.substring(0, 1) : 'V',
        style: TextStyle(color: (p.dark ? Colors.white : Colors.black54).withValues(alpha: 0.72), fontSize: 34 + (seed % 6), fontWeight: FontWeight.w800),
      ),
    );
  }
}

void showVinToast(BuildContext context, String message, {bool error = false}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      content: Text(message, style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w500)),
      behavior: SnackBarBehavior.floating,
      backgroundColor: error ? const Color(0xE6B3261E) : const Color(0xE61C222D),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
      ),
      margin: const EdgeInsets.fromLTRB(20, 0, 20, 22),
      duration: Duration(seconds: error ? 4 : 2),
    ),
  );
}

/// 顶部大标题页头（iOS Large Title 风格）
class VinPageHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Widget> trailing;
  const VinPageHeader({super.key, required this.title, this.subtitle, this.trailing = const []});

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 16, 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(color: p.text, fontSize: 30, fontWeight: FontWeight.w800, letterSpacing: -0.6)),
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(subtitle!, style: TextStyle(color: p.muted, fontSize: 13)),
                  ),
              ],
            ),
          ),
          ...trailing,
        ],
      ),
    );
  }
}

/// 圆形图标按钮（毛玻璃）
class VinCircleButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  final String? tooltip;
  const VinCircleButton({super.key, required this.icon, this.onTap, this.tooltip});

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    return Tooltip(
      message: tooltip ?? '',
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: p.card,
            shape: BoxShape.circle,
            border: Border.all(color: p.stroke, width: 0.8),
          ),
          child: Icon(icon, color: p.text, size: 21),
        ),
      ),
    );
  }
}

/// 标签（年份 / 类型 / 评分等元信息）
class VinMetaTag extends StatelessWidget {
  final String label;
  final Color? color;
  const VinMetaTag(this.label, {super.key, this.color});

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: p.dark ? const Color(0x14FFFFFF) : const Color(0x0D000000),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(label, style: TextStyle(color: color ?? p.muted, fontSize: 11.5, fontWeight: FontWeight.w600)),
    );
  }
}
