// 全平台统一启动动画（Android / Android TV / Windows 桌面端完全一致）：
// 1. 首帧绘制完成后启动 520ms 弹性浮现（scale 0.68 -> 1.0 + 淡入 + 柔和青绿光晕），绝不在黑屏期间空跑完动画；
// 2. 初始化就绪后先在屏幕右侧预挂载主界面完成首帧布局，短暂驻留 120ms 后再执行 480ms 平滑右→左滑入覆盖，Logo 同步微缩淡出并卸载。
import 'dart:async';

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
  bool _mountApp = false;
  bool _revealScheduled = false;
  Timer? _holdTimer;

  @override
  void initState() {
    super.initState();
    _introCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 520));
    _revealCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 480));

    _introScale = Tween<double>(begin: 0.68, end: 1.0).animate(CurvedAnimation(parent: _introCtrl, curve: _kLaunchIntroCurve));
    _introOpacity = Tween<double>(begin: 0.0, end: 1.0).animate(CurvedAnimation(parent: _introCtrl, curve: Curves.easeOut));

    _pageSlide = Tween<Offset>(begin: const Offset(1.0, 0.0), end: Offset.zero)
        .animate(CurvedAnimation(parent: _revealCtrl, curve: _kLaunchRevealCurve));
    _logoExitScale = Tween<double>(begin: 1.0, end: 0.84)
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
    // 等第一帧真正上屏后再启动入场动画，避免 TV / 低配机首帧初始化耗时把 520ms 动画直接吃掉导致“静态显示”
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _introCtrl.forward();
    });
  }

  @override
  void didUpdateWidget(covariant VidLaunchShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.ready && !oldWidget.ready) {
      _tryReveal();
    }
  }

  void _tryReveal() {
    if (_revealScheduled || !mounted || !widget.ready) return;
    if (_introCtrl.status != AnimationStatus.completed) return;
    _revealScheduled = true;
    // 先把主界面预挂载到右侧屏幕外（Offset(1, 0)），等主界面完成首帧布局后再滑入，确保 60fps 丝滑无掉帧
    setState(() => _mountApp = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _holdTimer = Timer(const Duration(milliseconds: 120), () {
        if (mounted) _revealCtrl.forward();
      });
    });
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    _introCtrl.dispose();
    _revealCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_done) return widget.builder(context);

    final shortest = MediaQuery.sizeOf(context).shortestSide;
    final logoSize = (shortest * 0.28).clamp(96.0, 148.0);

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
                      color: VidColors.accent.withValues(alpha: 0.26),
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
          // 上层：主界面预挂载就绪后从右侧平滑滑入覆盖启动画面
          if (_mountApp)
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
