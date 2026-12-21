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

  // 浅色主题
  static const lightBg = Color(0xFFF2F2F7);
  static const lightCard = Color(0xFFFFFFFF);
  static const lightText = Color(0xFF0F1115);
  static const lightMuted = Color(0xFF6B7280);
  static const lightStroke = Color(0x14000000);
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

ThemeData buildVidTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme(
    brightness: brightness,
    primary: VidColors.accent,
    onPrimary: Colors.white,
    secondary: VidColors.accentBright,
    onSecondary: const Color(0xFF04201F),
    error: VidColors.danger,
    onError: Colors.white,
    surface: dark ? VidColors.bg : VidColors.lightBg,
    onSurface: dark ? VidColors.text : VidColors.lightText,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: dark ? VidColors.bg : VidColors.lightBg,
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
