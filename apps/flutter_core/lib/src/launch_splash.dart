// 全平台统一灵动启动动画（Android / Android TV / Windows 桌面端完全一致）：
// 1. 等首帧上屏并预解码品牌图标后（延迟 80ms 避开 TV 着色器首帧编译），播放 780ms 灵动入场：
//    - 品牌播放图标弹性缩放弹出（0.42 -> 1.08 -> 1.0）伴随轻盈微旋落位（-12° -> 0°）与青绿光晕呼吸；
//    - 中心向外扩散一道青绿脉冲光环；
//    - 下方 VidRidge 字标与「个人媒体中心」副标柔和上浮淡入；
// 2. 入场完成且数据就绪后，先在右侧屏幕外预挂载主界面完成首帧布局，短暂驻留 180ms，
//    再以 500ms 右→左平滑滑入覆盖，Logo 舞台同步轻缩淡出并卸载。
import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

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

  late final Animation<double> _logoScale;
  late final Animation<double> _logoRotate;
  late final Animation<double> _logoOpacity;
  late final Animation<double> _ringScale;
  late final Animation<double> _ringOpacity;
  late final Animation<double> _titleOpacity;
  late final Animation<double> _titleOffsetY;

  late final Animation<Offset> _pageSlide;
  late final Animation<double> _stageExitScale;
  late final Animation<double> _stageExitOpacity;

  bool _done = false;
  bool _mountApp = false;
  bool _revealScheduled = false;
  Timer? _startTimer;
  Timer? _holdTimer;

  @override
  void initState() {
    super.initState();
    _introCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 780));
    _revealCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 500));

    _logoScale = Tween<double>(begin: 0.42, end: 1.0).animate(
      CurvedAnimation(parent: _introCtrl, curve: const Interval(0.0, 0.78, curve: Curves.easeOutBack)),
    );
    _logoRotate = Tween<double>(begin: -12 * math.pi / 180, end: 0.0).animate(
      CurvedAnimation(parent: _introCtrl, curve: const Interval(0.0, 0.76, curve: Curves.easeOutCubic)),
    );
    _logoOpacity = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _introCtrl, curve: const Interval(0.0, 0.42, curve: Curves.easeOut)),
    );
    _ringScale = Tween<double>(begin: 0.65, end: 2.15).animate(
      CurvedAnimation(parent: _introCtrl, curve: const Interval(0.08, 1.0, curve: Curves.easeOutCubic)),
    );
    _ringOpacity = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 0.0, end: 0.62).chain(CurveTween(curve: Curves.easeOut)), weight: 22),
      TweenSequenceItem(tween: Tween(begin: 0.62, end: 0.0).chain(CurveTween(curve: Curves.easeOutCubic)), weight: 78),
    ]).animate(CurvedAnimation(parent: _introCtrl, curve: const Interval(0.08, 1.0)));

    _titleOpacity = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _introCtrl, curve: const Interval(0.24, 0.86, curve: Curves.easeOutCubic)),
    );
    _titleOffsetY = Tween<double>(begin: 16.0, end: 0.0).animate(
      CurvedAnimation(parent: _introCtrl, curve: const Interval(0.24, 0.88, curve: Curves.easeOutCubic)),
    );

    _pageSlide = Tween<Offset>(begin: const Offset(1.0, 0.0), end: Offset.zero)
        .animate(CurvedAnimation(parent: _revealCtrl, curve: _kLaunchRevealCurve));
    _stageExitScale = Tween<double>(begin: 1.0, end: 0.86)
        .animate(CurvedAnimation(parent: _revealCtrl, curve: _kLaunchRevealCurve));
    _stageExitOpacity = Tween<double>(begin: 1.0, end: 0.0)
        .animate(CurvedAnimation(parent: _revealCtrl, curve: Curves.easeOut));

    _introCtrl.addStatusListener((status) {
      if (status == AnimationStatus.completed) _tryReveal();
    });
    _revealCtrl.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        setState(() => _done = true);
      }
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_beginIntro());
    });
  }

  Future<void> _beginIntro() async {
    try {
      await precacheImage(const AssetImage('assets/brand_play.png', package: 'vidnest_core'), context)
          .timeout(const Duration(milliseconds: 220));
    } catch (_) {}
    if (!mounted) return;
    _startTimer = Timer(const Duration(milliseconds: 80), () {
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
    setState(() => _mountApp = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _holdTimer = Timer(const Duration(milliseconds: 180), () {
        if (mounted) _revealCtrl.forward();
      });
    });
  }

  @override
  void dispose() {
    _startTimer?.cancel();
    _holdTimer?.cancel();
    _introCtrl.dispose();
    _revealCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_done) return widget.builder(context);

    final shortest = MediaQuery.sizeOf(context).shortestSide;
    final logoSize = (shortest * 0.24).clamp(92.0, 136.0);

    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Material(
            type: MaterialType.transparency,
            child: AnimatedBuilder(
              animation: Listenable.merge([_introCtrl, _revealCtrl]),
              builder: (_, logoChild) {
                final exitScale = _stageExitScale.value;
                final exitOpacity = _stageExitOpacity.value.clamp(0.0, 1.0);
                return Opacity(
                  opacity: exitOpacity,
                  child: Transform.scale(
                    scale: exitScale,
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: logoSize * 1.4,
                            height: logoSize * 1.4,
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                if (_ringOpacity.value > 0.005)
                                  Opacity(
                                    opacity: _ringOpacity.value.clamp(0.0, 1.0),
                                    child: Transform.scale(
                                      scale: _ringScale.value,
                                      child: Container(
                                        width: logoSize,
                                        height: logoSize,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: const Color(0xFF16C7BC),
                                            width: 2.2,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                Opacity(
                                  opacity: _logoOpacity.value.clamp(0.0, 1.0),
                                  child: Transform.rotate(
                                    angle: _logoRotate.value,
                                    child: Transform.scale(
                                      scale: _logoScale.value,
                                      child: logoChild,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 8),
                          Opacity(
                            opacity: _titleOpacity.value.clamp(0.0, 1.0),
                            child: Transform.translate(
                              offset: Offset(0, _titleOffsetY.value),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Text(
                                    'VidRidge',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 28,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 1.6,
                                      decoration: TextDecoration.none,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    '个人媒体中心',
                                    style: TextStyle(
                                      color: Colors.white.withValues(alpha: 0.56),
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w500,
                                      letterSpacing: 3.4,
                                      decoration: TextDecoration.none,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
              child: Container(
                width: logoSize,
                height: logoSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: VidColors.accent.withValues(alpha: 0.34),
                      blurRadius: logoSize * 0.58,
                      spreadRadius: 4,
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
