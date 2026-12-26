// 全平台统一启动动画（对齐参考录屏）：
// 纯黑画布居中缩放渐入品牌 Logo，初始化就绪后主界面从右侧平滑滑入覆盖，Logo 同步微缩淡出；
// 动画结束后自动卸载遮罩层，不占常驻渲染开销。
import 'package:material_ui/material_ui.dart';

import 'theme.dart';

const _kLaunchIntroCurve = Cubic(0.16, 1.0, 0.3, 1.0);
const _kLaunchRevealCurve = Cubic(0.22, 1.0, 0.36, 1.0);

class VidLaunchShell extends StatefulWidget {
  final bool ready;
  final WidgetBuilder builder;
  const VidLaunchShell({super.key, required this.ready, required this.builder});

  @override
  State<VidLaunchShell> createState() => _VidLaunchShellState();
}

class _VidLaunchShellState extends State<VidLaunchShell> with TickerProviderStateMixin {
  late final AnimationController _introCtrl;
  late final AnimationController _revealCtrl;
  late final Animation<double> _introScale;
  late final Animation<double> _introOpacity;
  late final Animation<Offset> _pageSlide;
  late final Animation<double> _logoExitScale;
  late final Animation<double> _logoExitOpacity;

  bool _done = false;
  bool _revealStarted = false;

  @override
  void initState() {
    super.initState();
    _introCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 360));
    _revealCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));

    _introScale = Tween<double>(begin: 0.72, end: 1.0).animate(CurvedAnimation(parent: _introCtrl, curve: _kLaunchIntroCurve));
    _introOpacity = Tween<double>(begin: 0.0, end: 1.0).animate(CurvedAnimation(parent: _introCtrl, curve: Curves.easeOut));

    _pageSlide = Tween<Offset>(begin: const Offset(1.0, 0.0), end: Offset.zero)
        .animate(CurvedAnimation(parent: _revealCtrl, curve: _kLaunchRevealCurve));
    _logoExitScale = Tween<double>(begin: 1.0, end: 0.86)
        .animate(CurvedAnimation(parent: _revealCtrl, curve: _kLaunchRevealCurve));
    _logoExitOpacity = Tween<double>(begin: 1.0, end: 0.0)
        .animate(CurvedAnimation(parent: _revealCtrl, curve: Curves.easeOut));

    _introCtrl.addStatusListener((status) {
      if (status == AnimationStatus.completed) _tryReveal();
    });
    _revealCtrl.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        setState(() => _done = true);
      }
    });
    _introCtrl.forward();
  }

  @override
  void didUpdateWidget(covariant VidLaunchShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.ready && !oldWidget.ready) {
      _tryReveal();
    }
  }

  void _tryReveal() {
    if (_revealStarted || !mounted || !widget.ready) return;
    if (_introCtrl.status != AnimationStatus.completed) return;
    _revealStarted = true;
    setState(() {});
    _revealCtrl.forward();
  }

  @override
  void dispose() {
    _introCtrl.dispose();
    _revealCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_done) return widget.builder(context);

    final shortest = MediaQuery.sizeOf(context).shortestSide;
    final logoSize = (shortest * 0.28).clamp(96.0, 148.0);
    final showApp = _revealStarted || widget.ready;

    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 底层：纯黑画布 + 居中品牌播放图标（先弹性浮现，切入主界面时轻缩淡出）
          AnimatedBuilder(
            animation: Listenable.merge([_introCtrl, _revealCtrl]),
            builder: (_, child) {
              final scale = _introScale.value * _logoExitScale.value;
              final opacity = (_introOpacity.value * _logoExitOpacity.value).clamp(0.0, 1.0);
              return Opacity(
                opacity: opacity,
                child: Transform.scale(scale: scale, child: child),
              );
            },
            child: Center(
              child: Container(
                width: logoSize,
                height: logoSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: VidColors.accent.withValues(alpha: 0.24),
                      blurRadius: logoSize * 0.55,
                      spreadRadius: 2,
                    ),
                  ],
                ),
                alignment: Alignment.center,
                child: Image.asset(
                  'assets/brand_play.png',
                  package: 'vidnest_core',
                  width: logoSize,
                  height: logoSize,
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => Container(
                    width: logoSize * 0.72,
                    height: logoSize * 0.72,
                    decoration: BoxDecoration(
                      gradient: VidGradients.accent,
                      borderRadius: BorderRadius.circular(logoSize * 0.22),
                    ),
                    child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: logoSize * 0.44),
                  ),
                ),
              ),
            ),
          ),
          // 上层：主界面就绪后从右侧平滑滑入覆盖启动画面
          if (showApp)
            SlideTransition(
              position: _pageSlide,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.65),
                      blurRadius: 32,
                      offset: const Offset(-10, 0),
                    ),
                  ],
                ),
                child: widget.builder(context),
              ),
            ),
        ],
      ),
    );
  }
}
