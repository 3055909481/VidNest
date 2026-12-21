// iOS 风格基础组件库（移动端与 TV 端共用；TV 可在此基础上叠加焦点放大）
import 'dart:ui' show ImageFilter;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoSwitch;
import 'package:material_ui/material_ui.dart';

import 'models.dart';
import 'theme.dart';

class VidPalette {
  final Color bg, card, cardHi, text, muted, stroke, accent;
  final bool dark;
  const VidPalette({
    required this.bg,
    required this.card,
    required this.cardHi,
    required this.text,
    required this.muted,
    required this.stroke,
    required this.accent,
    required this.dark,
  });

  factory VidPalette.of(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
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

/// 深色影院氛围背景：纯色底 + 两团低饱和光晕（不抢内容）
class AmbientBackground extends StatelessWidget {
  final Widget child;
  const AmbientBackground({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    return Stack(
      children: [
        Positioned.fill(child: ColoredBox(color: p.bg)),
        if (p.dark) ...[
          Positioned(
            top: -160,
            right: -120,
            child: IgnorePointer(
              child: Container(
                width: 380,
                height: 380,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(colors: [Color(0x2610B9B0), Color(0x0010B9B0)]),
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

/// 按品牌文本 + 品牌色识别品牌 key（与 Web BrandLogo 共用同一套图形语言）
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

/// 品牌图标：圆角品牌色底 + 各自辨识图形（Emby E、Jellyfin 圆/三角、Plex 双箭头、百度爪印、阿里云、网盘等）
class VinBrandIcon extends StatelessWidget {
  final String text;
  final int color;
  final double size;
  final double fontSize;
  const VinBrandIcon({super.key, required this.text, required this.color, this.size = 38, this.fontSize = 15});

  @override
  Widget build(BuildContext context) {
    final key = brandKeyOf(text, color);
    final bg = key == 'plex'
        ? const Color(0xFF1F2328)
        : key == 'google_drive'
            ? Colors.white
            : Color(color);
    final radius = size * 0.27;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(radius),
        boxShadow: [
          BoxShadow(color: Color(color).withValues(alpha: 0.30), blurRadius: 12, offset: const Offset(0, 4)),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: CustomPaint(painter: _BrandGlyphPainter(key: key, bg: bg), size: Size.square(size)),
      ),
    );
  }
}

class _BrandGlyphPainter extends CustomPainter {
  final String key;
  final Color bg;
  const _BrandGlyphPainter({required this.key, required this.bg});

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
    final white = fill(Colors.white);
    Path poly(List<List<double>> pts) {
      final p = Path()..moveTo(pts.first[0] * u, pts.first[1] * u);
      for (final q in pts.skip(1)) {
        p.lineTo(q[0] * u, q[1] * u);
      }
      return p..close();
    }
    void glyphText(String t, double fs) {
      final tp = TextPainter(
        text: TextSpan(text: t, style: TextStyle(color: Colors.white, fontSize: fs * u, fontWeight: FontWeight.w800, height: 1, fontFamily: 'sans-serif')),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset((24 * u - tp.width) / 2, (24 * u - tp.height) / 2));
    }
    void cloud(Offset c, double r) {
      final p = Paint()..color = Colors.white..style = PaintingStyle.fill;
      canvas.drawCircle(Offset(c.dx - r * 0.62, c.dy + r * 0.28), r * 0.56, p);
      canvas.drawCircle(Offset(c.dx, c.dy), r * 0.72, p);
      canvas.drawCircle(Offset(c.dx + r * 0.66, c.dy + r * 0.30), r * 0.52, p);
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(c.dx - r * 1.0, c.dy + r * 0.2, r * 2.0, r * 0.72), Radius.circular(r * 0.3)), p);
    }

    switch (key) {
      case 'emby':
        canvas.drawPath(poly([[8.2, 6.8], [16.3, 6.8], [16.3, 9.4], [11.3, 9.4], [11.3, 11.4], [15.5, 11.4], [15.5, 13.9], [11.3, 13.9], [11.3, 16.3], [16.4, 16.3], [16.4, 18.9], [8.2, 18.9]]), white);
      case 'jellyfin':
        canvas.drawCircle(Offset(12 * u, 12 * u), 6.4 * u, white);
        canvas.drawPath(poly([[10.3, 8.8], [10.3, 15.2], [15.5, 12]]), fill(bg));
      case 'plex':
        final gold = fill(const Color(0xFFE5A00D));
        canvas.drawPath(poly([[9.2, 5.2], [14.4, 12], [9.2, 18.8], [12.7, 18.8], [18, 12], [12.7, 5.2]]), gold);
        canvas.drawPath(poly([[5.9, 5.2], [11.1, 12], [5.9, 18.8], [8.6, 18.8], [13.8, 12], [8.6, 5.2]]), gold);
      case 'fnos':
        canvas.drawPath(Path()..addOval(Rect.fromCircle(center: Offset(12 * u, 12.4 * u), radius: 6.1 * u)), white);
        canvas.drawPath(poly([[10.4, 10.9], [10.4, 15.7], [14.8, 13.3]]), fill(bg));
      case 'ugnas':
        final p = Path()
          ..moveTo(7.6 * u, 6.4 * u)
          ..lineTo(7.6 * u, 11.6 * u)
          ..quadraticBezierTo(7.6 * u, 16.4 * u, 12 * u, 16.4 * u)
          ..quadraticBezierTo(16.4 * u, 16.4 * u, 16.4 * u, 11.6 * u)
          ..lineTo(16.4 * u, 6.4 * u);
        canvas.drawPath(p, line(Colors.white, 2.6));
      case 'zspace':
        canvas.drawPath(poly([[8, 6.8], [16, 6.8], [16, 9.1], [11.5, 14.8], [16, 14.8], [16, 17.2], [8, 17.2], [8, 14.9], [12.5, 9.2], [8, 9.2]]), white);
      case 'kinoflow':
        canvas.drawLine(Offset(9 * u, 6.8 * u), Offset(9 * u, 17.2 * u), line(Colors.white, 2.5));
        canvas.drawLine(Offset(9.2 * u, 11.8 * u), Offset(15.8 * u, 6.8 * u), line(Colors.white, 2.4));
        canvas.drawLine(Offset(10 * u, 11.5 * u), Offset(16 * u, 17.2 * u), line(Colors.white, 2.4));
      case 'custom':
        canvas.drawPath(Path()..moveTo(9.6 * u, 8.2 * u)..lineTo(6 * u, 12 * u)..lineTo(9.6 * u, 15.8 * u), line(Colors.white, 1.9));
        canvas.drawPath(Path()..moveTo(14.4 * u, 8.2 * u)..lineTo(18 * u, 12 * u)..lineTo(14.4 * u, 15.8 * u), line(Colors.white, 1.9));
        canvas.drawLine(Offset(13.1 * u, 6.6 * u), Offset(10.9 * u, 17.4 * u), line(Colors.white, 1.8));
      case 'local':
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(4.6 * u, 7.6 * u, 14.8 * u, 10.6 * u), Radius.circular(2.1 * u)), white);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(5.2 * u, 5.6 * u, 6.6 * u, 4.4 * u), Radius.circular(1.5 * u)), white);
      case 'smb':
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(5 * u, 5.6 * u, 14 * u, 5.4 * u), Radius.circular(1.7 * u)), white);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(5 * u, 13 * u, 14 * u, 5.4 * u), Radius.circular(1.7 * u)), white);
        canvas.drawCircle(Offset(8 * u, 8.3 * u), 1 * u, fill(bg));
        canvas.drawCircle(Offset(8 * u, 15.7 * u), 1 * u, fill(bg));
        canvas.drawLine(Offset(11.2 * u, 8.3 * u), Offset(16 * u, 8.3 * u), line(bg, 1.3));
        canvas.drawLine(Offset(11.2 * u, 15.7 * u), Offset(16 * u, 15.7 * u), line(bg, 1.3));
      case 'webdav':
        canvas.drawCircle(Offset(12 * u, 12 * u), 6.3 * u, line(Colors.white, 1.8));
        canvas.drawOval(Rect.fromCenter(center: Offset(12 * u, 12 * u), width: 5.6 * u, height: 12.6 * u), line(Colors.white, 1.5));
        canvas.drawLine(Offset(5.9 * u, 12 * u), Offset(18.1 * u, 12 * u), line(Colors.white, 1.4));
      case 'alist':
        glyphText('A', 12.5);
        canvas.drawLine(Offset(16.6 * u, 7.6 * u), Offset(18.2 * u, 7.6 * u), line(Colors.white, 1.4));
        canvas.drawLine(Offset(16.6 * u, 10 * u), Offset(18.2 * u, 10 * u), line(Colors.white, 1.4));
      case 'aliyun':
        cloud(Offset(12 * u, 11.4 * u), 5.0 * u);
        canvas.drawPath(poly([[10.7, 10.4], [10.7, 14.8], [15.1, 12.6]]), fill(const Color(0xFF4B6BFF)));
      case 'baidu':
        canvas.drawCircle(Offset(12 * u, 14.4 * u), 3.5 * u, fill(Colors.white));
        canvas.drawCircle(Offset(7.6 * u, 11.4 * u), 1.75 * u, fill(Colors.white));
        canvas.drawCircle(Offset(10.4 * u, 8.6 * u), 1.75 * u, fill(Colors.white));
        canvas.drawCircle(Offset(13.8 * u, 8.6 * u), 1.75 * u, fill(Colors.white));
        canvas.drawCircle(Offset(16.5 * u, 11.4 * u), 1.75 * u, fill(Colors.white));
      case 'quark':
        canvas.drawCircle(Offset(11.4 * u, 11.4 * u), 5.2 * u, line(Colors.white, 2.6));
        canvas.drawLine(Offset(15.4 * u, 15.4 * u), Offset(18.8 * u, 18.8 * u), line(Colors.white, 2.6));
      case '115':
        glyphText('115', 8.6);
      case '123pan':
        glyphText('123', 8.0);
      case 'tianyi':
        canvas.drawPath(poly([[5.4, 12.6], [19, 6.4], [14.7, 18], [11.5, 13.5], [7.6, 15.3]]), white);
        canvas.drawPath(poly([[11.5, 13.5], [14.6, 8.5], [8.6, 12.4]]), fill(const Color(0xFFBFE6FB)));
      case 'china_mobile':
        final p = Path()
          ..moveTo(6.6 * u, 15.6 * u)
          ..lineTo(6.6 * u, 9.2 * u)
          ..lineTo(9.6 * u, 13.2 * u)
          ..lineTo(12 * u, 9.2 * u)
          ..lineTo(14.4 * u, 13.2 * u)
          ..lineTo(17.4 * u, 9.2 * u)
          ..lineTo(17.4 * u, 15.6 * u);
        canvas.drawPath(p, line(Colors.white, 1.9));
        canvas.drawCircle(Offset(12 * u, 18.2 * u), 1.2 * u, fill(const Color(0xFF8FE3C8)));
      case 'guangya':
        canvas.drawPath(poly([[12, 5.2], [13.9, 10], [19, 10.4], [15.1, 13.7], [16.3, 18.7], [12, 16], [7.7, 18.7], [8.9, 13.7], [5, 10.4], [10.1, 10]]), white);
      case 'pikpak':
        canvas.drawPath(poly([[8, 6.6], [12.4, 6.6], [14.2, 8.2], [14.2, 11.4], [12.4, 13], [10.6, 13], [10.6, 17.4], [8, 17.4]]), white);
        canvas.drawPath(poly([[10.6, 9.2], [12.2, 9.2], [12.6, 9.6], [12.6, 10.8], [12.2, 11.2], [10.6, 11.2]]), fill(const Color(0xFF12AA8C)));
      case 'onedrive':
      case 'cloud':
        cloud(Offset(12 * u, 11.8 * u), 5.4 * u);
      case 'google_drive':
        canvas.drawPath(poly([[12, 4.5], [4, 18.3], [8.9, 18.3], [12, 10.4]]), fill(const Color(0xFF00AC47)));
        canvas.drawPath(poly([[12, 4.5], [20, 18.3], [15.1, 18.3], [12, 10.4]]), fill(const Color(0xFFFFBA00)));
        canvas.drawPath(poly([[5.1, 18.3], [18.9, 18.3], [16.7, 15], [7.3, 15]]), fill(const Color(0xFF2684FC)));
      case 'dropbox':
        canvas.drawPath(poly([[8.3, 6.4], [12, 8.8], [8.3, 11.2], [4.6, 8.8]]), white);
        canvas.drawPath(poly([[15.7, 6.4], [19.4, 8.8], [15.7, 11.2], [12, 8.8]]), white);
        canvas.drawPath(poly([[8.3, 11.8], [12, 14.2], [8.3, 16.6], [4.6, 14.2]]), white);
        canvas.drawPath(poly([[15.7, 11.8], [19.4, 14.2], [15.7, 16.6], [12, 14.2]]), white);
        canvas.drawPath(poly([[12, 14.8], [15.2, 16.8], [12, 18.8], [8.8, 16.8]]), fill(const Color(0xFFCFE0FF)));
      default:
        canvas.drawCircle(Offset(12 * u, 12 * u), 6.2 * u, line(Colors.white, 1.8));
        canvas.drawPath(poly([[10.4, 9], [10.4, 15], [15.2, 12]]), white);
    }
  }

  @override
  bool shouldRepaint(covariant _BrandGlyphPainter old) => old.key != key || old.bg != bg;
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

class VinPrimaryButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool busy;
  final bool expand;
  final bool danger;
  const VinPrimaryButton({super.key, required this.label, this.icon, this.onTap, this.busy = false, this.expand = true, this.danger = false});

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null && !busy;
    final gradient = danger
        ? const LinearGradient(colors: [Color(0xFFFF6B61), Color(0xFFE23D34)])
        : VidGradients.accent;
    return Opacity(
      opacity: enabled ? 1 : 0.55,
      child: GestureDetector(
        onTap: enabled ? onTap : null,
        child: Container(
          width: expand ? double.infinity : null,
          height: 50,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          decoration: BoxDecoration(
            gradient: gradient,
            borderRadius: BorderRadius.circular(15),
            boxShadow: [
              BoxShadow(
                color: (danger ? const Color(0xFFFF5A50) : VidColors.accent).withValues(alpha: 0.3),
                blurRadius: 18,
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
  const VinGhostButton({super.key, required this.label, this.icon, this.onTap, this.expand = true});

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: expand ? double.infinity : null,
        height: 50,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        decoration: BoxDecoration(
          color: p.cardHi,
          borderRadius: BorderRadius.circular(15),
          border: Border.all(color: p.stroke, width: 0.8),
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

/// iOS 风格输入框（带标题与底部说明）
class VinField extends StatelessWidget {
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
  });

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (label != null)
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 7),
            child: Text(label!, style: TextStyle(color: p.muted, fontSize: 12.5, fontWeight: FontWeight.w500)),
          ),
        Container(
          decoration: BoxDecoration(
            color: p.cardHi,
            borderRadius: BorderRadius.circular(13),
            border: Border.all(color: errorText != null ? VidColors.danger.withValues(alpha: 0.7) : p.stroke, width: 0.9),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: controller,
                  obscureText: obscure,
                  keyboardType: keyboardType,
                  autofocus: autofocus,
                  enabled: enabled,
                  onChanged: onChanged,
                  style: TextStyle(color: p.text, fontSize: 15.5, fontWeight: FontWeight.w500),
                  cursorColor: VidColors.accent,
                  decoration: InputDecoration(
                    hintText: placeholder,
                    hintStyle: TextStyle(color: p.muted.withValues(alpha: 0.65), fontSize: 15, fontWeight: FontWeight.w400),
                    border: InputBorder.none,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 15),
                  ),
                ),
              ),
              if (suffix != null) suffix!,
            ],
          ),
        ),
        if (errorText != null)
          Padding(
            padding: const EdgeInsets.only(left: 4, top: 6),
            child: Text(errorText!, style: const TextStyle(color: VidColors.danger, fontSize: 12)),
          )
        else if (helper != null)
          Padding(
            padding: const EdgeInsets.only(left: 4, top: 7),
            child: Text(helper!, style: TextStyle(color: p.muted, fontSize: 12, height: 1.5)),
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
            child: GestureDetector(
              onTap: () => onChanged(options[i].value),
              behavior: HitTestBehavior.opaque,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: active ? (p.dark ? const Color(0xFF283040) : Colors.white) : Colors.transparent,
                  borderRadius: BorderRadius.circular(9.5),
                  boxShadow: active && !p.dark
                      ? [const BoxShadow(color: Color(0x14000000), blurRadius: 6, offset: Offset(0, 2))]
                      : null,
                ),
                child: Text(
                  options[i].label,
                  style: TextStyle(
                    color: active ? (p.dark ? VidColors.accentBright : p.text) : p.muted,
                    fontSize: 13.5,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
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

  const PosterCard({
    super.key,
    required this.item,
    required this.onTap,
    this.heroTag,
    this.width,
    this.showTitle = true,
    this.badge,
    this.focusable = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    final url = (item.poster ?? '').isNotEmpty ? item.poster! : (item.backdrop ?? '');
    Widget poster = ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: AspectRatio(
        aspectRatio: 2 / 3,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (url.isNotEmpty)
              Image.network(
                url,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => _posterFallback(p),
                loadingBuilder: (context, child, progress) => progress == null ? child : _posterFallback(p),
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
