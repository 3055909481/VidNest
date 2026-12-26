// VidNest 设计系统：iOS 风格深色玻璃 + 青色强调色，桌面级排版与间距
import 'package:material_ui/material_ui.dart';

class VidColors {
  static const bg = Color(0xFF07080C);
  static const bgSoft = Color(0xFF0D1017);
  static const card = Color(0xFF12161F);
  static const cardHi = Color(0xFF1B2130);
  static const stroke = Color(0x14FFFFFF);
  static const strokeStrong = Color(0x24FFFFFF);
  static const text = Color(0xFFF5F7FB);
  static const muted = Color(0xFF8E97A6);
  static const accent = Color(0xFF10B9B0);
  static const accentBright = Color(0xFF2EE0D6);
  static const gold = Color(0xFFF5C451);
  static const danger = Color(0xFFFF5A50);

  // Cuvee 灵动深蓝主题
  static const cuveeBg = Color(0xFF090E17);
  static const cuveeCard = Color(0xFF131C2B);
  static const cuveeCardHi = Color(0xFF1B283C);
  static const cuveeAccent = Color(0xFF5CAEFF);
  static const cuveeAccentBright = Color(0xFF7CC2FF);

  // 浅色主题
  static const lightBg = Color(0xFFF2F2F7);
  static const lightCard = Color(0xFFFFFFFF);
  static const lightText = Color(0xFF0F1115);
  static const lightMuted = Color(0xFF6B7280);
  static const lightStroke = Color(0x14000000);
}

/// 三端共用间距 token（TV 端在此基础上放大使用）
class VidSpace {
  static const xs = 6.0;
  static const sm = 10.0;
  static const md = 16.0;
  static const lg = 24.0;
  static const xl = 36.0;
  static const pageMobile = 16.0;
  static const pageTv = 56.0; // TV 安全边距（防过扫描裁切）
}

/// 环境色过渡：Hero 海报下缘溶入整页底色的多段 smoothstep 渐变。
/// 终点色与页面背景一致，交界零接缝；与桌面端 desktop.css v1.23 同参数。
class VidAmbient {
  /// 底色渐变（透明 → base）：stops 对应 smoothstep 透明度曲线
  static LinearGradient scrimTo(Color base) => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          base.withValues(alpha: 0),
          base.withValues(alpha: 0),
          base.withValues(alpha: 0.10),
          base.withValues(alpha: 0.28),
          base.withValues(alpha: 0.52),
          base.withValues(alpha: 0.76),
          base.withValues(alpha: 0.93),
          base,
        ],
        stops: const [0, 0.36, 0.48, 0.60, 0.72, 0.84, 0.93, 1],
      );

  /// 左侧文字压暗（底部前淡出，避免残余暗色压暗渐变终点形成接缝线）
  static const leftShade = LinearGradient(
    begin: Alignment.centerLeft,
    end: Alignment.centerRight,
    colors: [Color(0xB305080C), Color(0x4205080C), Color(0x0005080C)],
    stops: [0, 0.34, 0.62],
  );

  /// 顶部导航压暗
  static const topShade = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0x6105080C), Color(0x0F05080C), Color(0x0005080C)],
    stops: [0, 0.16, 0.30],
  );
}

class VidRadius {
  static const sm = 10.0;
  static const md = 14.0;
  static const lg = 20.0;
  static const xl = 28.0;
}

class VidGradients {
  static const accent = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF16C7BC), Color(0xFF0E8F9E)],
  );
  static const surface = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xFF0C1018), VidColors.bg],
  );
  static const cardSheen = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0x1FFFFFFF), Color(0x00FFFFFF)],
  );
}

ThemeData buildVidTheme(Brightness brightness, {bool cuvee = false}) {
  final dark = brightness == Brightness.dark;
  final isCuvee = dark && cuvee;
  final bg = isCuvee ? VidColors.cuveeBg : (dark ? VidColors.bg : VidColors.lightBg);
  final scheme = ColorScheme(
    brightness: brightness,
    primary: isCuvee ? VidColors.cuveeAccent : VidColors.accent,
    onPrimary: Colors.white,
    secondary: isCuvee ? VidColors.cuveeAccentBright : VidColors.accentBright,
    onSecondary: const Color(0xFF04201F),
    error: VidColors.danger,
    onError: Colors.white,
    surface: bg,
    onSurface: dark ? VidColors.text : VidColors.lightText,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: bg,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    hoverColor: Colors.transparent,
    dividerColor: dark ? VidColors.stroke : VidColors.lightStroke,
    textTheme: Typography.whiteMountainView.apply(
      bodyColor: dark ? VidColors.text : VidColors.lightText,
      displayColor: dark ? VidColors.text : VidColors.lightText,
    ),
  );
}
