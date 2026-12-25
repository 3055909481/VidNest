// VidNest Android TV：10 尺大屏界面，遥控器焦点导航 + 聚焦海报电影感背景
import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show OrderedTraversalPolicy, StatefulElement, TraversalRequestFocusCallback;
import 'package:material_ui/material_ui.dart';
import 'package:vidnest_core/vidnest_core.dart';

/// 应用版本：CI 构建时通过 `--dart-define=APP_VERSION=<tag>` 注入（如 1.26.5）；本地开发默认 dev
const tvAppVersion = String.fromEnvironment('APP_VERSION', defaultValue: 'dev');

/// VidHub / Windows 同步的 TV 品牌祖母绿（替代旧青色 VidColors.accent）
const kTvBrand = Color(0xFF00B574);
const kTvPill = Color(0xFF008B56); // VidHub TV 实测选中胶囊绿
const kTvPillFocus = Color(0xFF00A468);
const kTvBrandBright = Color(0xFF00C67B);
const kTvPageBg = Color(0xFF060708);
const kTvPageX = 34.0; // 逻辑页边距（1080p ratio=2 时物理 68px，防过扫描且视觉对齐 VidHub）

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final storage = await openAppStorage();
  runApp(VidNestTvApp(state: VidNestAppState(storage: storage, isTv: true)));
  // libmpv 原生库体积大，加载耗时可达秒级：放到首帧渲染完成后再预热；用户若立即点开播放，播放器内部也会兜底初始化
  Timer(const Duration(milliseconds: 1500), initVidPlayer);
}

bool _activateKey(LogicalKeyboardKey k) =>
    k == LogicalKeyboardKey.select ||
    k == LogicalKeyboardKey.enter ||
    k == LogicalKeyboardKey.numpadEnter ||
    k == LogicalKeyboardKey.space ||
    k == LogicalKeyboardKey.gameButtonA;

/// 查找最近的竖向滚动容器（忽略横向海报行 ListView）
ScrollableState? _verticalScrollableOf(BuildContext ctx) {
  ScrollableState? found;
  ctx.visitAncestorElements((el) {
    if (el is StatefulElement && el.state is ScrollableState) {
      final st = el.state as ScrollableState;
      if (st.axisDirection == AxisDirection.down || st.axisDirection == AxisDirection.up) {
        found = st;
        return false;
      }
    }
    return true;
  });
  return found;
}

const _smoothCurve = Cubic(0.25, 0.8, 0.25, 1.0);

/// 仅当焦点项超出安全可视边界时才对竖向容器做平滑减速滚动（保留舒适边距避免每次只挪一点点造成碎步顿挫）
void _smoothVerticalReveal(BuildContext ctx, {double Function()? topInset, double bottomInset = 84}) {
  final st = _verticalScrollableOf(ctx);
  final itemRO = ctx.findRenderObject();
  final vpRO = st?.context.findRenderObject();
  if (st == null || itemRO is! RenderBox || vpRO is! RenderBox) return;
  if (!itemRO.attached || !vpRO.attached || !itemRO.hasSize || !vpRO.hasSize || vpRO.size.height <= 0) return;

  final vpTop = vpRO.localToGlobal(Offset.zero).dy;
  final vpBottom = vpTop + vpRO.size.height;
  final itemTop = itemRO.localToGlobal(Offset.zero).dy;
  final itemBottom = itemTop + itemRO.size.height;
  final safeTop = vpTop + (topInset?.call() ?? 24.0);
  final safeBottom = vpBottom - bottomInset;

  final pos = st.position;
  double? target;
  if (itemTop < safeTop) {
    target = pos.pixels - (safeTop - itemTop);
  } else if (itemBottom > safeBottom) {
    target = pos.pixels + (itemBottom - safeBottom);
  }
  if (target == null) return;
  final clamped = target.clamp(pos.minScrollExtent, pos.maxScrollExtent).toDouble();
  if ((clamped - pos.pixels).abs() > 1.5) {
    pos.animateTo(clamped, duration: const Duration(milliseconds: 260), curve: _smoothCurve);
  }
}

/// 横向海报行聚焦时的平滑跟随：仅在越出左右可视边界时滚动最小距离，不强行居中
void _smoothHorizontalReveal(BuildContext ctx) {
  final st = Scrollable.maybeOf(ctx, axis: Axis.horizontal);
  final itemRO = ctx.findRenderObject();
  final vpRO = st?.context.findRenderObject();
  if (st == null || itemRO is! RenderBox || vpRO is! RenderBox) return;
  if (!itemRO.attached || !vpRO.attached || !itemRO.hasSize || !vpRO.hasSize) return;

  final vpLeft = vpRO.localToGlobal(Offset.zero).dx;
  final vpRight = vpLeft + vpRO.size.width;
  final itemLeft = itemRO.localToGlobal(Offset.zero).dx;
  final itemRight = itemLeft + itemRO.size.width;

  final pos = st.position;
  double? target;
  if (itemLeft < vpLeft + 12) {
    target = pos.pixels - (vpLeft + 12 - itemLeft);
  } else if (itemRight > vpRight - 12) {
    target = pos.pixels + (itemRight - (vpRight - 12));
  }
  if (target == null) return;
  final clamped = target.clamp(pos.minScrollExtent, pos.maxScrollExtent).toDouble();
  if ((clamped - pos.pixels).abs() > 1.5) {
    pos.animateTo(clamped, duration: const Duration(milliseconds: 280), curve: _smoothCurve);
  }
}

/// 自定义焦点遍历回调：替代 Flutter 默认 `Duration.zero` 瞬时 ensureVisible，
/// 焦点移动后统一以缓动曲线平滑滚动到舒适可视区域，消除方向键一顿一顿的跳变。
TraversalRequestFocusCallback _makeSmoothFocusRequest({
  double Function()? topInset,
  double bottomInset = 84,
}) {
  return (node, {alignmentPolicy, alignment, duration, curve}) {
    node.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = node.context;
      if (ctx == null || !ctx.mounted || !node.hasFocus) return;
      _smoothVerticalReveal(ctx, topInset: topInset, bottomInset: bottomInset);
    });
  };
}

Route<T> _fade<T>(Widget page) => PageRouteBuilder<T>(
      transitionDuration: const Duration(milliseconds: 260),
      reverseTransitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (_, __, ___) => page,
      transitionsBuilder: (_, anim, __, child) =>
          FadeTransition(opacity: CurvedAnimation(parent: anim, curve: Curves.easeOut), child: child),
    );

/// 通用焦点容器：方向键选中放大/高亮由 builder 决定，OK / 确认键触发
class TvFocusable extends StatefulWidget {
  final Widget Function(BuildContext context, bool focused) builder;
  final VoidCallback? onTap;
  final ValueChanged<bool>? onFocusChange;
  final bool autofocus;
  final VoidCallback? onArrowLeft; // 焦点在本组件时左右键（Hero 切海报用），返回即消费按键
  final VoidCallback? onArrowRight;
  final bool ensureVisibleOnFocus; // 横排行卡片：聚焦时滚动跟随
  const TvFocusable({super.key, required this.builder, this.onTap, this.onFocusChange, this.autofocus = false, this.onArrowLeft, this.onArrowRight, this.ensureVisibleOnFocus = false});

  @override
  State<TvFocusable> createState() => _TvFocusableState();
}

class _TvFocusableState extends State<TvFocusable> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: widget.autofocus,
      onFocusChange: (f) {
        if (mounted) setState(() => _focused = f);
        widget.onFocusChange?.call(f);
        if (f && widget.ensureVisibleOnFocus) {
          // 竖向滚动由外层平滑 focus 回调统一处理，这里只补横向行平滑跟随，避免双轴动画互相争抢
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!context.mounted) return;
            _smoothHorizontalReveal(context);
          });
        }
      },
      onKeyEvent: (node, e) {
        if (e is KeyDownEvent && _activateKey(e.logicalKey)) {
          widget.onTap?.call();
          return KeyEventResult.handled;
        }
        if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.arrowLeft && widget.onArrowLeft != null) {
          widget.onArrowLeft!.call();
          return KeyEventResult.handled;
        }
        if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.arrowRight && widget.onArrowRight != null) {
          widget.onArrowRight!.call();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: widget.onTap,
        behavior: HitTestBehavior.opaque,
        child: widget.builder(context, _focused),
      ),
    );
  }
}

class VidNestTvApp extends StatefulWidget {
  final VidNestAppState state;
  const VidNestTvApp({super.key, required this.state});

  @override
  State<VidNestTvApp> createState() => _VidNestTvAppState();
}

class _VidNestTvAppState extends State<VidNestTvApp> {
  @override
  void initState() {
    super.initState();
    widget.state.init();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.state,
      builder: (context, _) => MaterialApp(
        title: 'VidRidge TV',
        debugShowCheckedModeBanner: false,
        theme: () {
          final base = buildVidTheme(Brightness.dark);
          return base.copyWith(
            scaffoldBackgroundColor: kTvPageBg,
            colorScheme: base.colorScheme.copyWith(
              primary: kTvBrand,
              secondary: kTvBrandBright,
              onPrimary: Colors.white,
              surface: kTvPageBg,
            ),
          );
        }(),
        builder: (context, child) => VinUpdateLayer(
          controller: widget.state.updater,
          child: child ?? const SizedBox.shrink(),
        ),
        home: widget.state.ready ? TvShell(state: widget.state) : const _TvSplash(),
      ),
    );
  }
}

class _TvSplash extends StatelessWidget {
  const _TvSplash();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: VidColors.bg,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('VidRidge', style: TextStyle(color: Colors.white, fontSize: 44, fontWeight: FontWeight.w800, letterSpacing: 1)),
            SizedBox(height: 10),
            Text('家庭影院', style: TextStyle(color: VidColors.muted, fontSize: 16, letterSpacing: 6)),
            SizedBox(height: 26),
            SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2.6, color: kTvBrand)),
          ],
        ),
      ),
    );
  }
}

class TvShell extends StatefulWidget {
  final VidNestAppState state;
  const TvShell({super.key, required this.state});

  @override
  State<TvShell> createState() => _TvShellState();
}

class _TvShellState extends State<TvShell> with WidgetsBindingObserver {
  int _tab = 0; // 0 媒体库 1 文件源 2 影视服务器 3 发现 4 设置
  int _lastMainTab = 0; // 打开左侧同侧设置面板前所在的页面，设置面板叠在该页之上
  bool _homeFav = false; // 首页/收藏子页签（设备本地持久化）
  String? _sourceFilter; // 切换来源过滤：null 全部 / 'files' 文件源 / 'server:<id>'（设备本地持久化）
  String? _ambient;
  Color? _ambientBase; // 海报取色压暗后的整页底色（Hero 渐变终点与整页背景同色）
  // 顶栏与内容区独立焦点作用域：互相记忆各自上次聚焦的子按钮/卡片，保证遥控器上下键双向精准切换
  final FocusScopeNode _topBarScope = FocusScopeNode(debugLabel: 'TvTopBarScope');
  final FocusScopeNode _contentScope = FocusScopeNode(debugLabel: 'TvContentScope');
  bool _exitDialogOpen = false;
  bool _topBarHidden = false; // 首页下滚后顶栏整组收起（对齐 VidHub TV / Windows），回顶才唤回
  double _lastScrollY = 0;
  double _scrollAccum = 0;
  Timer? _ambientDebounceTimer;
  bool _focusRedirectGuard = false;
  FocusNode? _returnFocusBeforeSettings;
  final GlobalKey<_TvSettingsPanelState> _settingsKey = GlobalKey<_TvSettingsPanelState>();
  Timer? _toastTimer;
  OverlayEntry? _toastEntry;

  VidNestAppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 恢复上次选中的影视服务器/来源过滤与「收藏」视图（仅存本机，不参与云同步）
    final savedSource = state.storage.tvSourceFilter;
    if (savedSource == 'files' ||
        (savedSource.startsWith('server:') && state.cfg.mediaServers.any((m) => 'server:${m.id}' == savedSource))) {
      _sourceFilter = savedSource;
    }
    _homeFav = state.storage.tvHomeFav;
    FocusManager.instance.addListener(_onGlobalFocusGuard);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final pf = FocusManager.instance.primaryFocus;
      if (pf == null || pf is FocusScopeNode) {
        // 刚进入软件焦点落在首页 Hero/首行内容，而不是全屏 Scope 中心导致首按方向键跳到很靠下的卡片
        _focusScope(_contentScope);
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance.removeListener(_onGlobalFocusGuard);
    _ambientDebounceTimer?.cancel();
    _toastTimer?.cancel();
    if (_toastEntry?.mounted ?? false) _toastEntry!.remove();
    _toastEntry = null;
    _topBarScope.dispose();
    _contentScope.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      // 退到后台/准备退出时立即落盘播放进度等延迟写入，防电视关机或清理后台丢配置
      unawaited(widget.state.saveNow());
    }
  }

  /// 兜底防止焦点掉回整屏 FocusScopeNode（例如聚焦项被懒加载卸载）：自动拉回该作用域内首个可用子控件
  void _onGlobalFocusGuard() {
    if (!mounted || _focusRedirectGuard || _tab == 4 || _exitDialogOpen || state.updater.promptVisible) return;
    final pf = FocusManager.instance.primaryFocus;
    if (pf == null || (pf is FocusScopeNode && (identical(pf, _contentScope) || identical(pf, _topBarScope)))) {
      final targetScope = identical(pf, _topBarScope) ? _topBarScope : _contentScope;
      _focusRedirectGuard = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _focusRedirectGuard = false;
        if (!mounted || _tab == 4 || _exitDialogOpen || state.updater.promptVisible) return;
        // 期间若有新路由（详情页 / 登录页 / 弹窗）入栈，绝不能再把焦点抢回底下的内容/顶栏作用域
        if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
        final cur = FocusManager.instance.primaryFocus;
        final stillOurs = cur == null || identical(cur, _contentScope) || identical(cur, _topBarScope);
        if (stillOurs) _focusScope(targetScope);
      });
    }
  }

  void _collectLeafFocus(FocusNode node, List<FocusNode> out) {
    for (final child in node.children) {
      if (child is FocusScopeNode || child.children.isNotEmpty) {
        _collectLeafFocus(child, out);
      } else if (_isUsableFocus(child)) {
        out.add(child);
      }
    }
  }

  // 顶栏内上下键按「视觉行」导航：第 1 行动作 ↔ 第 2 行主 tab ↔ 第 3 行首页/收藏，末行向下进内容区。
  // 不依赖斜向几何猜测（避免最右 tab 下方子页签较窄时按上/下找不到目标卡住），保证所有按钮都能用遥控器到达。
  KeyEventResult _onTopBarKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent || _tab == 4) return KeyEventResult.ignored;
    final isDown = e.logicalKey == LogicalKeyboardKey.arrowDown;
    final isUp = e.logicalKey == LogicalKeyboardKey.arrowUp;
    if (!isDown && !isUp) return KeyEventResult.ignored;

    final leaves = <FocusNode>[];
    _collectLeafFocus(_topBarScope, leaves);
    if (leaves.isEmpty) return KeyEventResult.ignored;

    double centerYOf(FocusNode n) {
      final ro = n.context?.findRenderObject();
      return ro is RenderBox && ro.hasSize ? ro.localToGlobal(Offset.zero).dy + ro.size.height / 2 : 0;
    }

    double centerXOf(FocusNode n) {
      final ro = n.context?.findRenderObject();
      return ro is RenderBox && ro.hasSize ? ro.localToGlobal(Offset.zero).dx + ro.size.width / 2 : 0;
    }

    leaves.sort((a, b) => centerYOf(a).compareTo(centerYOf(b)));
    final rows = <List<FocusNode>>[];
    for (final leaf in leaves) {
      final cy = centerYOf(leaf);
      if (rows.isEmpty || (cy - centerYOf(rows.last.first)).abs() > 14) {
        rows.add([leaf]);
      } else {
        rows.last.add(leaf);
      }
    }

    final pf = FocusManager.instance.primaryFocus;
    if (pf == null || identical(pf, _topBarScope)) {
      if (isDown) {
        _focusContent();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    var rowIdx = 0;
    var bestDist = double.infinity;
    final pfY = centerYOf(pf);
    for (var i = 0; i < rows.length; i++) {
      final d = (centerYOf(rows[i].first) - pfY).abs();
      if (d < bestDist) {
        bestDist = d;
        rowIdx = i;
      }
    }

    if (isDown && rowIdx >= rows.length - 1) {
      _focusContent();
      return KeyEventResult.handled;
    }
    if (isUp && rowIdx <= 0) return KeyEventResult.ignored; // 已在第一行，上键不处理

    final targetRow = rows[isDown ? rowIdx + 1 : rowIdx - 1];
    final pfX = centerXOf(pf);
    targetRow.sort((a, b) => (centerXOf(a) - pfX).abs().compareTo((centerXOf(b) - pfX).abs()));
    targetRow.first.requestFocus();
    return KeyEventResult.handled;
  }

  /// 焦点节点当前是否真正可用：排除掉隐藏 IndexedStack 页、被 ExcludeFocus 禁用或未挂载/零尺寸的节点。
  /// 注意：普通父级 Focus/FocusScope 容器自身的 canRequestFocus 常为 false（不代表禁止后代聚焦），
  /// 因此祖先只检查 descendantsAreFocusable，仅对候选叶子节点检查 canRequestFocus。
  bool _isUsableFocus(FocusNode? node) {
    if (node == null || node is FocusScopeNode) return false;
    if (!node.canRequestFocus || node.skipTraversal) return false;
    final ctx = node.context;
    if (ctx == null || !ctx.mounted) return false;
    for (final a in [node, ...node.ancestors]) {
      if (!a.descendantsAreFocusable) return false;
    }
    final ro = ctx.findRenderObject();
    if (ro is! RenderBox || !ro.attached || !ro.hasSize || ro.size.isEmpty) return false;
    return true;
  }

  FocusNode? _firstLeafFocus(FocusNode node) {
    for (final child in node.children) {
      if (child is FocusScopeNode || child.children.isNotEmpty) {
        final deep = _firstLeafFocus(child);
        if (deep != null) return deep;
        if (child is! FocusScopeNode && _isUsableFocus(child)) return child;
        continue;
      }
      if (_isUsableFocus(child)) return child;
    }
    return null;
  }

  FocusNode? _resolveRemembered(FocusNode? node) {
    if (node == null) return null;
    if (node is FocusScopeNode) return _resolveRemembered(node.focusedChild);
    return _isUsableFocus(node) ? node : null;
  }

  void _focusScope(FocusScopeNode scope) {
    if (_tab == 4) return;
    final target = _resolveRemembered(scope.focusedChild) ?? _firstLeafFocus(scope);
    (target ?? scope).requestFocus();
  }

  void _focusTopBar() {
    if (_topBarHidden || _tab == 4) return;
    _focusScope(_topBarScope);
  }

  void _focusContent() => _focusScope(_contentScope);

  /// 查找焦点所在的竖向滚动容器（忽略横向海报行的 Scrollable，避免滚动中误判已回顶）
  ScrollableState? _verticalScrollOf(BuildContext ctx) => _verticalScrollableOf(ctx);

  void _setTopBarHidden(bool next) {
    if (_topBarHidden == next || !mounted) return;
    if (next) {
      final pf = FocusManager.instance.primaryFocus;
      if (pf != null && (pf == _topBarScope || pf.ancestors.contains(_topBarScope))) {
        _focusContent();
      }
    }
    setState(() {
      _topBarHidden = next;
      _scrollAccum = 0;
    });
  }

  /// 首页竖向滚动驱动顶栏显隐：下滚累计超过阈值收起，仅回到顶部附近（<=72dp）才唤回，
  /// 中途上滚只移动内容焦点、不弹出顶栏抢焦点；横向海报行滚动不影响顶栏。
  bool _onShellScrollNotification(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    final y = n.metrics.pixels;
    final dy = n is ScrollUpdateNotification ? (n.scrollDelta ?? (y - _lastScrollY)) : 0.0;
    _lastScrollY = y;
    if (_tab != 0) {
      if (_topBarHidden) _setTopBarHidden(false);
      return false;
    }
    if (y <= 72) {
      if (_topBarHidden) _setTopBarHidden(false);
      return false;
    }
    if (dy == 0) return false;
    _scrollAccum = (_scrollAccum != 0 && _scrollAccum.sign == dy.sign) ? _scrollAccum + dy : dy;
    if (!_topBarHidden && y > 180 && _scrollAccum > 56) {
      _setTopBarHidden(true);
    }
    return false;
  }

  bool _hasContentLeafAbove(FocusNode current, double currentTop) {
    final leaves = <FocusNode>[];
    _collectLeafFocus(_contentScope, leaves);
    for (final leaf in leaves) {
      if (identical(leaf, current)) continue;
      final ro = leaf.context?.findRenderObject();
      if (ro is RenderBox && ro.hasSize) {
        final leafBottom = ro.localToGlobal(Offset.zero).dy + ro.size.height;
        if (leafBottom <= currentTop + 4) return true;
      }
    }
    return false;
  }

  KeyEventResult _onContentKey(KeyEvent e) {
    if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.arrowUp && _tab != 4) {
      final node = FocusManager.instance.primaryFocus;
      final ctx = node?.context;
      final ro = ctx?.findRenderObject();
      if (node != null && ro is RenderBox && ro.hasSize) {
        final top = ro.localToGlobal(Offset.zero).dy;
        final scroll = ctx == null ? null : _verticalScrollOf(ctx);
        final atTop = scroll == null || scroll.position.pixels <= 24;
        // 已到顶且位于顶部区域，或内容区上方已无其他可聚焦控件（例如空态引导页/无 Hero 首行）时，按上键切回顶栏
        if (atTop && (top <= 200 || !_hasContentLeafAbove(node, top))) {
          if (_topBarHidden && _tab == 0) {
            setState(() {
              _topBarHidden = false;
              _scrollAccum = 0;
            });
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _focusTopBar();
            });
          } else {
            _focusTopBar();
          }
          return KeyEventResult.handled;
        }
        // 焦点在大 Hero 上但列表尚未回顶：先把 Hero 平滑滚回顶部，顶栏随回顶自动唤回
        // （Hero 高度 clamp 在 330~600dp，普通海报行卡片 <240dp，用 >=300 严格区分避免误判海报卡）
        if (!atTop && ro.size.height >= 300) {
          scroll.position.animateTo(0, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
          return KeyEventResult.handled;
        }
      }
    }
    return KeyEventResult.ignored;
  }

  void _handleSystemBack() {
    // 更新确认弹窗打开时，物理返回键等同「取消」：只关闭弹窗，不切页也不弹退出确认
    if (state.updater.promptVisible) {
      state.updater.dismiss();
      return;
    }
    // Android TV 物理返回键走系统 popRoute，不经过键盘 goBack 监听：统一在这里分层处理
    if (_tab == 4) {
      // 设置面板开着：与键盘返回键一致，先在面板内逐级返回（展开项→子页→关闭面板），绝不退出程序
      final panel = _settingsKey.currentState;
      if (panel != null) {
        panel.handleSystemBack();
      } else {
        _closeSettings();
      }
      return;
    }
    if (_tab != 0) {
      setState(() { _tab = 0; _topBarHidden = false; _scrollAccum = 0; _ambient = null; _ambientBase = null; });
      return;
    }
    // 已在媒体库首页 → 弹确认退出弹窗，确认后才真正退出
    _showExitConfirm();
  }

  Future<void> _showExitConfirm() async {
    if (_exitDialogOpen || !mounted) return;
    _exitDialogOpen = true;
    int? choice;
    try {
      choice = await showDialog<int>(
        context: context,
        barrierColor: Colors.black.withValues(alpha: 0.58),
        builder: (_) => const _ExitConfirmDialog(),
      );
    } finally {
      _exitDialogOpen = false;
    }
    // 1 = 确认退出；0 / null（取消、点遮罩、返回键）均留在应用内
    if (choice == 1 && mounted) {
      await state.saveNow();
      if (mounted) SystemNavigator.pop();
    }
  }

  /// 环境取色做 150ms 防抖：遥控器连续快速划过海报时不会每按一次键就触发一次整棵 TvShell 重建，
  /// 只在焦点短暂停留时更新一次底色；底色未变化时不触发 setState。
  void _setAmbient(String? url) {
    if (url == _ambient) return;
    _ambient = url;
    _ambientDebounceTimer?.cancel();
    _ambientDebounceTimer = Timer(const Duration(milliseconds: 150), () {
      if (!mounted || _ambient != url) return;
      if (url != null && AmbientColor.hasCached(url)) {
        final next = AmbientColor.peek(url);
        if (_ambientBase != next) setState(() => _ambientBase = next);
        return;
      }
      AmbientColor.baseFor(url).then((base) {
        if (mounted && _ambient == url && _ambientBase != base) setState(() => _ambientBase = base);
      });
    });
  }

  void _openSettings() {
    if (_tab != 4) _returnFocusBeforeSettings = FocusManager.instance.primaryFocus;
    setState(() {
      if (_tab != 4) _lastMainTab = _tab;
      _tab = 4;
    });
  }

  void _closeSettings() {
    if (_tab != 4) return;
    setState(() => _tab = _lastMainTab);
    final back = _returnFocusBeforeSettings;
    _returnFocusBeforeSettings = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (back != null && back.context != null && _isUsableFocus(back)) {
        back.requestFocus();
      } else if (!_topBarHidden) {
        _focusTopBar();
      } else {
        _focusContent();
      }
    });
  }

  void _toggleSettings() {
    if (_tab == 4) {
      _closeSettings();
    } else {
      _openSettings();
    }
  }

  Widget _buildSettingsOverlay() {
    return Positioned.fill(
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              onTap: _closeSettings,
              child: ColoredBox(color: Colors.black.withValues(alpha: 0.2)),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: _TvSettingsPanel(
              key: _settingsKey,
              state: state,
              onClose: _closeSettings,
              onToast: _toast,
              onMediaManage: _mediaManage,
              onRefresh: _refreshAll,
              onSwitchSource: _switchSource,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openDetail(LibraryItem item) async {
    await Navigator.of(context).push(_fade(DetailScreen(state: state, item: item, tvMode: true)));
    if (mounted) setState(() {});
  }

  Future<void> _openAddServer({MediaServer? existing}) async {
    final outcome = await Navigator.of(context).push<ImportOutcome>(_fade(AddServerPage(state: state, existing: existing)));
    if (!mounted) return;
    if (outcome != null) {
      _toast(existing != null ? '已更新并读取 ${outcome.imported} 部影片' : '已添加「${serverDisplayName(outcome.server)}」· 共 ${outcome.imported} 部影片');
    }
    setState(() {});
  }

  Future<void> _openAddStorage() async {
    int scanned = 0;
    FileSource? added;
    await Navigator.of(context).push(_fade(AddStoragePage(state: state, onDone: (s, n, ok) {
      added = s;
      scanned = n;
    })));
    if (!mounted) return;
    if (added != null) _toast(scanned > 0 ? '已扫描「${added!.name}」· 共 $scanned 部影片' : '配置已保存');
    setState(() {});
  }

  void _toast(String msg) {
    if (!mounted) return;
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;
    _toastTimer?.cancel();
    if (_toastEntry?.mounted ?? false) _toastEntry!.remove();
    final entry = OverlayEntry(
      builder: (_) => Positioned(
        bottom: 46,
        left: 0,
        right: 0,
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 13),
            decoration: BoxDecoration(
              color: const Color(0xE61C222D),
              borderRadius: BorderRadius.circular(99),
              border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
            ),
            child: Text(msg, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
          ),
        ),
      ),
    );
    _toastEntry = entry;
    overlay.insert(entry);
    _toastTimer = Timer(const Duration(seconds: 2), () {
      if (entry.mounted) entry.remove();
      if (identical(_toastEntry, entry)) _toastEntry = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final bodyTab = _tab == 4 ? _lastMainTab : _tab;
    return AnimatedBuilder(
      animation: state,
      builder: (context, _) => FocusTraversalGroup(
        policy: OrderedTraversalPolicy(
          requestFocusCallback: _makeSmoothFocusRequest(
            topInset: () => (_tab == 0 && !_topBarHidden) ? 142.0 : 24.0,
          ),
        ),
        child: PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, result) {
            if (didPop) return;
            _handleSystemBack();
          },
          child: Scaffold(
          backgroundColor: bodyTab == 0 ? kTvPageBg : Colors.black,
          body: Stack(
            fit: StackFit.expand,
            children: [
              // 媒体库底色跟随当前海报取色 base；非媒体库页统一纯黑底（与 Windows 端一致）
              Positioned.fill(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 700),
                  curve: Curves.easeOut,
                  color: bodyTab == 0 ? (_ambientBase ?? kTvPageBg) : Colors.black,
                ),
              ),
              // 内容区在顶栏之下：包独立 FocusScope 记忆内容焦点，上键到顶行/Hero 时回到顶栏作用域
              SafeArea(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: NotificationListener<ScrollNotification>(
                        onNotification: _onShellScrollNotification,
                        child: ExcludeFocus(
                          excluding: _tab == 4,
                          child: FocusScope(
                            node: _contentScope,
                            onKeyEvent: (node, e) => _onContentKey(e),
                            child: Padding(
                              padding: EdgeInsets.only(top: bodyTab == 0 ? 0 : 112),
                              // 仅构建当前可见标签页，避免 IndexedStack 在遥控器每次移动焦点/取色 setState 时全量重建发现页与服务器页
                              child: switch (bodyTab) {
                                0 => _TvHomeTab(state: state, onOpenDetail: _openDetail, onAddServer: _openAddServer, onAddStorage: _openAddStorage, onAmbient: _setAmbient, ambientBase: _ambientBase, favOnly: _homeFav, sourceFilter: _sourceFilter),
                                1 => _TvSourcesTab(state: state, onAdd: _openAddStorage, onToast: _toast),
                                2 => _TvServersTab(state: state, onAdd: _openAddServer, onEdit: (ms) => _openAddServer(existing: ms), onToast: _toast),
                                3 => _TvDiscoverTab(state: state, onOpenDetail: _openDetail, onAmbient: _setAmbient),
                                _ => const SizedBox.shrink(),
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: AnimatedSlide(
                        offset: _topBarHidden ? const Offset(0, -1.08) : Offset.zero,
                        duration: const Duration(milliseconds: 300),
                        curve: const Cubic(0.32, 0.72, 0, 1),
                        child: AnimatedOpacity(
                          opacity: _topBarHidden ? 0 : 1,
                          duration: const Duration(milliseconds: 260),
                          curve: Curves.easeOut,
                          child: IgnorePointer(
                            ignoring: _topBarHidden,
                            child: ExcludeFocus(
                              excluding: _topBarHidden || _tab == 4,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  // 纯黑渐隐到完全透明（无 97% 实底、无下边界），滑入滑出不会掠过突兀黑板
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      Colors.black.withValues(alpha: bodyTab == 0 ? 0.62 : 0.88),
                                      Colors.black.withValues(alpha: bodyTab == 0 ? 0.46 : 0.62),
                                      Colors.black.withValues(alpha: bodyTab == 0 ? 0.30 : 0.32),
                                      Colors.black.withValues(alpha: bodyTab == 0 ? 0.17 : 0.14),
                                      Colors.black.withValues(alpha: 0.06),
                                      const Color(0x00000000),
                                    ],
                                    stops: const [0, 0.24, 0.48, 0.70, 0.88, 1],
                                  ),
                                ),
                                child: FocusScope(
                                  node: _topBarScope,
                                  onKeyEvent: _onTopBarKey,
                                  child: _buildTopBar(context),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              // VidHub 式同侧设置弹窗：左侧滑出面板盖在当前页与顶栏之上，右侧保留当前页面
              if (_tab == 4) _buildSettingsOverlay(),
            ],
          ),
          ),
        ),
      ),
    );
  }

  // VidHub 式双行顶栏（左右镜像可切换）：
  // 第一行图标动作：设置 | 切换来源 搜索 刷新首页 媒体管理 获取云端数据 添加/修改文件源 添加影视服务器
  // 第二行文字导航：媒体库 文件源 影视服务器（媒体库下再加 首页/收藏 子页签）
  // 镜像开启时整组靠右、时钟+Logo 靠左；关闭时反之。
  Widget _buildTopBar(BuildContext context) {
    final mirror = state.cfg.preferences.mirrorLayout;
    final now = DateTime.now();
    final clock = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final sourceName = _sourceFilter == null
        ? '全部来源'
        : _sourceFilter == 'files'
            ? '文件源'
            : () {
                final id = _sourceFilter!.substring(7);
                final ms = state.cfg.mediaServers.where((m) => m.id == id);
                return ms.isEmpty ? '全部来源' : serverDisplayName(ms.first);
              }();

    const easeTb = Cubic(0.32, 0.72, 0, 1);

    // Windows .tv-icon 同步：默认纯图标透明底（不是灰块），聚焦时平滑展开「图标 + 文字」软半透明胶囊
    Widget iconBtn(IconData icon, String label, VoidCallback onTap, {bool active = false}) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: TvFocusable(
          onTap: onTap,
          builder: (context, focused) => AnimatedScale(
            scale: focused ? 1.04 : 1.0,
            duration: const Duration(milliseconds: 200),
            curve: easeTb,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: easeTb,
              height: 36,
              padding: EdgeInsets.symmetric(horizontal: focused ? 12 : 8),
              transform: Matrix4.translationValues(0, focused ? -1.5 : 0, 0),
              transformAlignment: Alignment.center,
              decoration: BoxDecoration(
                color: active
                    ? (focused ? kTvPillFocus : kTvPill)
                    : (focused ? const Color(0x24FFFFFF) : Colors.transparent),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: focused ? const Color(0x29FFFFFF) : Colors.transparent),
                boxShadow: focused ? [BoxShadow(color: Colors.black.withValues(alpha: 0.28), blurRadius: 12, offset: const Offset(0, 4))] : null,
              ),
              child: AnimatedSize(
                duration: const Duration(milliseconds: 260),
                curve: easeTb,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(icon, size: 19, color: active || focused ? Colors.white : const Color(0xE0FFFFFF)),
                  if (focused) ...[
                    const SizedBox(width: 6),
                    Text(label,
                        maxLines: 1,
                        overflow: TextOverflow.clip,
                        style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600, height: 1.1)),
                  ],
                ]),
              ),
            ),
          ),
        ),
      );
    }

    // Windows .tv-qbtn 同步：「设置」常显 图标+文字，透明底；聚焦软白胶囊，激活绿胶囊
    Widget quickBtn(IconData icon, String label, VoidCallback onTap, {bool active = false}) {
      return TvFocusable(
        onTap: onTap,
        builder: (context, focused) => AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: easeTb,
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          transform: Matrix4.translationValues(0, focused ? -1.5 : 0, 0),
          transformAlignment: Alignment.center,
          decoration: BoxDecoration(
            color: active
                ? (focused ? kTvPillFocus : kTvPill)
                : (focused ? const Color(0x24FFFFFF) : Colors.transparent),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: focused && !active ? const Color(0x29FFFFFF) : Colors.transparent),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 18, color: Colors.white),
            const SizedBox(width: 7),
            Text(label,
                style: TextStyle(
                    color: active || focused ? Colors.white : const Color(0xE0FFFFFF),
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    height: 1.1)),
          ]),
        ),
      );
    }

    // Windows .tv-tab 同步：32dp 高、圆角 8、透明底 + 柔和文字色；仅选中态绿胶囊，聚焦态轻抬升 + 半透明底
    Widget tabBtn(String label, int tab) {
      final active = _tab == tab;
      return Padding(
        padding: const EdgeInsets.only(right: 6),
        child: TvFocusable(
          onTap: () => setState(() {
            _tab = tab;
            _topBarHidden = false;
            _scrollAccum = 0;
            _ambient = null;
            _ambientBase = null;
          }),
          builder: (context, focused) => AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: easeTb,
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            transform: Matrix4.translationValues(0, focused ? -1.5 : 0, 0),
            transformAlignment: Alignment.center,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: active
                  ? (focused ? kTvPillFocus : kTvPill)
                  : (focused ? const Color(0x24FFFFFF) : Colors.transparent),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: focused && !active ? const Color(0x26FFFFFF) : Colors.transparent),
              boxShadow: active && focused ? [BoxShadow(color: kTvBrand.withValues(alpha: 0.28), blurRadius: 14)] : null,
            ),
            child: Text(label,
                style: TextStyle(
                    color: active || focused ? Colors.white : const Color(0xC2FFFFFF),
                    fontSize: 15,
                    fontWeight: active || focused ? FontWeight.w700 : FontWeight.w600,
                    height: 1.1)),
          ),
        ),
      );
    }

    // 整组动作（外层定位随镜像方向，内部图标-文字顺序固定 LTR）
    final actions = Directionality(
      textDirection: TextDirection.ltr,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        quickBtn(Icons.settings_outlined, '设置', _toggleSettings, active: _tab == 4),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 10),
          child: SizedBox(height: 18, child: VerticalDivider(color: Color(0x44FFFFFF), width: 1)),
        ),
        TvFocusable(
          onTap: _switchSource,
          builder: (context, focused) => AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: easeTb,
            height: 34,
            constraints: const BoxConstraints(maxWidth: 224),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            transform: Matrix4.translationValues(0, focused ? -1.5 : 0, 0),
            transformAlignment: Alignment.center,
            decoration: BoxDecoration(
              color: focused ? const Color(0x26FFFFFF) : const Color(0x17FFFFFF),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: focused ? const Color(0x33FFFFFF) : Colors.transparent),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.swap_vert_rounded, size: 18, color: kTvBrandBright),
              const SizedBox(width: 6),
              Flexible(
                child: Text(sourceName, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600, height: 1.1)),
              ),
            ]),
          ),
        ),
        const SizedBox(width: 8),
        iconBtn(Icons.search_rounded, '搜索', () => _showSearch()),
        iconBtn(Icons.refresh_rounded, '刷新首页', _refreshAll),
        iconBtn(Icons.edit_outlined, '媒体管理', _mediaManage),
        iconBtn(Icons.cloud_download_outlined, '云端同步', () async {
          if (!state.loggedIn) {
            _toast('登录后可用云端同步');
            return;
          }
          final ok = await state.pullCloud();
          _toast(ok ? '已获取云端数据' : '获取失败，请检查服务端地址');
        }),
      ]),
    );

    // 与 Windows 顺序一致：媒体库 / 发现 / 文件源 / 影视服务器（_tab 下标对应 IndexedStack 索引）
    final tabs = Directionality(
      textDirection: mirror ? TextDirection.rtl : TextDirection.ltr,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        tabBtn('媒体库', 0),
        tabBtn('发现', 3),
        tabBtn('文件源', 1),
        tabBtn('影视服务器', 2),
      ]),
    );

    final brand = Directionality(
      textDirection: TextDirection.ltr,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(clock, style: const TextStyle(color: Color(0xE6FFFFFF), fontSize: 16, fontWeight: FontWeight.w500)),
        const SizedBox(width: 14),
        Image.asset('assets/brand_play.png', height: 30, fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => const Icon(Icons.play_arrow_rounded, color: kTvBrandBright, size: 26)),
        const SizedBox(width: 8),
        const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('个人媒体中心', style: TextStyle(color: Color(0x8CFFFFFF), fontSize: 8, fontWeight: FontWeight.w500, height: 1.1, letterSpacing: 0.5)),
            SizedBox(height: 3),
            Text('VidRidge', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800, height: 1.1, letterSpacing: -0.4)),
          ],
        ),
      ]),
    );

    // Windows .tv-subtab 同步：「首页」激活为纯白粗体无底色，「收藏」激活为绿底白字胶囊；聚焦软半透明胶囊
    final subTabs = _tab == 0
        ? Directionality(
            textDirection: mirror ? TextDirection.rtl : TextDirection.ltr,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              for (final (label, fav) in [('首页', false), ('收藏', true)]) ...[
                TvFocusable(
                  onTap: () {
                    setState(() => _homeFav = fav);
                    unawaited(state.storage.setTvHomeFav(fav));
                  },
                  builder: (context, focused) {
                    final active = _homeFav == fav;
                    final greenActive = fav && active;
                    return AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      curve: easeTb,
                      height: 28,
                      margin: const EdgeInsets.only(right: 6),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: greenActive
                            ? (focused ? kTvPillFocus : kTvPill)
                            : (focused ? const Color(0x24FFFFFF) : Colors.transparent),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(label,
                          style: TextStyle(
                              color: active || focused ? Colors.white : const Color(0xB8FFFFFF),
                              fontSize: 14,
                              fontWeight: active || focused ? FontWeight.w700 : FontWeight.w500,
                              height: 1.1)),
                    );
                  },
                ),
              ],
            ]),
          )
        : const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.fromLTRB(kTvPageX, 18, kTvPageX, 8),
      child: Directionality(
        textDirection: mirror ? TextDirection.rtl : TextDirection.ltr,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(children: [
              Expanded(
                child: Align(
                  alignment: mirror ? Alignment.centerRight : Alignment.centerLeft,
                  child: actions,
                ),
              ),
              brand,
            ]),
            const SizedBox(height: 8),
            // 与 Windows 一致：第 2 行为主导航（媒体库/发现/文件源/影视服务器），第 3 行独立为「首页/收藏」子页签行
            tabs,
            if (_tab == 0) Padding(padding: const EdgeInsets.only(top: 6), child: subTabs),
          ],
        ),
      ),
    );
  }

  Future<void> _showSearch() async {
    await showDialog<void>(
      context: context,
      builder: (_) => _TvSearchDialog(
        items: state.dedupedLibrary,
        showRecommend: state.cfg.preferences.searchShowRecommend,
        showRatingBadge: state.cfg.preferences.showRatingBadge,
        onOpen: (it) {
          Navigator.of(context).pop();
          unawaited(_openDetail(it));
        },
      ),
    );
  }

  Future<void> _switchSource() async {
    final servers = state.cfg.mediaServers;
    final choice = await showDialog<int>(
      context: context,
      builder: (_) => _TvDialog(
        title: '切换来源',
        options: [
          _TvDialogOption(icon: Icons.folder_outlined, label: '文件源', selected: _sourceFilter == 'files'),
          for (final ms in servers)
            _TvDialogOption(icon: Icons.dns_rounded, label: serverDisplayName(ms), selected: _sourceFilter == 'server:${ms.id}'),
          _TvDialogOption(icon: Icons.all_inclusive_rounded, label: '全部来源', selected: _sourceFilter == null),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    setState(() {
      _tab = 0;
      _topBarHidden = false;
      _scrollAccum = 0;
      if (choice == 0) {
        _sourceFilter = 'files';
      } else if (choice <= servers.length) {
        _sourceFilter = 'server:${servers[choice - 1].id}';
      } else {
        _sourceFilter = null;
      }
    });
    unawaited(state.storage.setTvSourceFilter(_sourceFilter));
  }

  Future<void> _refreshAll() async {
    _toast('正在刷新首页…');
    var total = 0;
    for (final ms in state.cfg.mediaServers.where((m) => m.enabled)) {
      try {
        total += (await state.refreshServer(ms)).imported;
      } catch (_) {}
    }
    for (final src in state.cfg.fileSources.where((f) => f.enabled)) {
      try {
        total += await state.refreshSource(src);
      } catch (_) {}
    }
    if (mounted) _toast('刷新完成 · 共 $total 部影片');
  }

  Future<void> _mediaManage() async {
    final rows = buildCategoryRows(state.dedupedLibrary, maxRows: 30);
    if (rows.isEmpty) {
      _toast('媒体库为空，先添加服务器或文件源');
      return;
    }
    var hidden = [...state.cfg.preferences.hiddenGenres];
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => _TvDialog(
          title: '媒体管理',
          subtitle: '勾选显示的分类行，点按切换',
          options: [
            for (final row in rows)
              _TvDialogOption(
                icon: hidden.contains(row.name) ? Icons.check_box_outline_blank_rounded : Icons.check_box_rounded,
                label: row.name,
                selected: !hidden.contains(row.name),
              ),
          ],
          onPick: (i) async {
            final name = rows[i].name;
            setLocal(() => hidden.contains(name) ? hidden.remove(name) : hidden.add(name));
            await state.updatePreferences((p) => p.hiddenGenres = [...hidden]);
          },
        ),
      ),
    );
    if (mounted) setState(() {});
  }
}

/// TV 主操作按钮
class TvActionButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool primary;
  final bool autofocus;
  const TvActionButton({super.key, required this.label, this.icon, this.onTap, this.primary = true, this.autofocus = false});

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      onTap: onTap,
      autofocus: autofocus,
      builder: (context, focused) => AnimatedScale(
        scale: focused ? 1.04 : 1.0,
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOut,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          decoration: BoxDecoration(
            color: primary ? kTvBrand : const Color(0x1AFFFFFF),
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: focused ? Colors.white : (primary ? Colors.transparent : const Color(0x29FFFFFF)), width: focused ? 2 : 1),
            boxShadow: focused && primary ? [BoxShadow(color: kTvBrand.withValues(alpha: 0.32), blurRadius: 18)] : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[Icon(icon, color: Colors.white, size: 18), const SizedBox(width: 7)],
              Text(label, style: const TextStyle(color: Colors.white, fontSize: 14.5, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }
}

/// TV 首页全幅 Hero 轮播：海报直接铺满作为背景，标题/评分/简介叠加其上。
/// 整块聚焦后按 OK 进详情（详情内可播放），不放「播放 / 更多信息」按钮；
/// 自动轮播、聚焦时暂停，聚焦期间把当前海报交给 shell 作为环境背景。
class _TvHeroCarousel extends StatefulWidget {
  final List<LibraryItem> items;
  final Future<void> Function(LibraryItem) onOpen;
  final ValueChanged<String?> onAmbient;
  final Color? ambientBase;
  final bool mirror;
  const _TvHeroCarousel({super.key, required this.items, required this.onOpen, required this.onAmbient, this.ambientBase, this.mirror = true});

  @override
  State<_TvHeroCarousel> createState() => _TvHeroCarouselState();
}

class _TvHeroCarouselState extends State<_TvHeroCarousel> {
  int _index = 0;
  bool _focused = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    // 预取全部轮播海报底色，切海报时底色同步过渡
    for (final item in widget.items) {
      AmbientColor.baseFor(_heroImage(item));
    }
    _startTimer();
  }

  void _startTimer() {
    _timer?.cancel();
    if (widget.items.length < 2) return;
    _timer = Timer.periodic(const Duration(seconds: 7), (_) {
      if (_focused || !mounted) return;
      setState(() => _index = (_index + 1) % widget.items.length);
      widget.onAmbient(_heroImage(widget.items[_index]));
    });
  }

  void _onFocus(bool focused) {
    if (_focused == focused) return;
    setState(() => _focused = focused);
    if (focused) {
      _timer?.cancel(); // 焦点在 Hero：停播，左右键手动切
      widget.onAmbient(_heroImage(widget.items[_index]));
    } else {
      _startTimer(); // 焦点下移到内容行：恢复轮播，环境色继续跟随当前海报
    }
  }

  void _step(int dir) {
    if (widget.items.length < 2) return;
    setState(() => _index = (_index + dir) % widget.items.length);
    widget.onAmbient(_heroImage(widget.items[_index]));
  }

  String _heroImage(LibraryItem item) =>
      (item.backdrop ?? '').isNotEmpty ? item.backdrop! : (item.poster ?? '');

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 逻辑高 540dp 的 1080p TV 下取 0.72 屏高（约 389dp），首屏露出下方海报行，不再撑满整屏
    final heroH = (MediaQuery.sizeOf(context).height * 0.72).clamp(330.0, 600.0).toDouble();
    return SizedBox(
        height: heroH,
        child: TvFocusable(
          autofocus: false,
          onTap: () => widget.onOpen(widget.items[_index]),
          onFocusChange: _onFocus,
          onArrowLeft: () => _step(-1),
          onArrowRight: () => _step(1),
          builder: (context, focused) => ColoredBox(
            color: kTvPageBg,
            child: ClipRect(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fill(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 680),
                      switchInCurve: Curves.easeOut,
                      switchOutCurve: Curves.easeIn,
                      child: SizedBox.expand(
                        key: ValueKey(widget.items[_index].id),
                        child: _TvHeroBackdrop(item: widget.items[_index]),
                      ),
                    ),
                  ),
                  AmbientScrim(base: widget.ambientBase ?? kTvPageBg),
                  Transform.scale(scaleX: widget.mirror ? -1 : 1, child: const DecoratedBox(decoration: BoxDecoration(gradient: VidAmbient.leftShade))),
                  const DecoratedBox(decoration: BoxDecoration(gradient: VidAmbient.topShade)),
                  if (focused)
                    Positioned(
                      left: kTvPageX, right: kTvPageX, bottom: 14,
                      child: Center(
                        child: Container(
                          width: 26, height: 3,
                          decoration: BoxDecoration(color: kTvBrandBright, borderRadius: BorderRadius.circular(99)),
                        ),
                      ),
                    ),
                  Positioned(
                    left: kTvPageX,
                    right: kTvPageX,
                    bottom: 32,
                    child: Align(
                      alignment: widget.mirror ? Alignment.centerRight : Alignment.centerLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 520),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: widget.mirror ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                          children: [
                            AnimatedSwitcher(
                              duration: const Duration(milliseconds: 300),
                              child: Text(
                                widget.items[_index].title,
                                key: ValueKey('title-${widget.items[_index].id}'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: widget.mirror ? TextAlign.right : TextAlign.left,
                                style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w800, height: 1.2, letterSpacing: -0.4),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              mainAxisAlignment: widget.mirror ? MainAxisAlignment.end : MainAxisAlignment.start,
                              children: [
                                if (widget.items[_index].rating != null && widget.items[_index].rating! > 0) ...[
                                  Text('★ ${widget.items[_index].rating!.toStringAsFixed(1)}', style: const TextStyle(color: Color(0xFFFBBF24), fontSize: 13.5, fontWeight: FontWeight.w700)),
                                  const SizedBox(width: 12),
                                  Text('|', style: TextStyle(color: Colors.white.withValues(alpha: 0.32), fontSize: 13)),
                                  const SizedBox(width: 12),
                                ],
                                if (widget.items[_index].year != null) ...[
                                  Text('${widget.items[_index].year}', style: const TextStyle(color: Color(0xE0FFFFFF), fontSize: 13.5, fontWeight: FontWeight.w500)),
                                  const SizedBox(width: 12),
                                  Text('|', style: TextStyle(color: Colors.white.withValues(alpha: 0.32), fontSize: 13)),
                                  const SizedBox(width: 12),
                                ],
                                Text(widget.items[_index].kind == 'episode' ? '电视剧' : '电影',
                                    style: const TextStyle(color: Color(0xE0FFFFFF), fontSize: 13.5, fontWeight: FontWeight.w500)),
                              ],
                            ),
                            const SizedBox(height: 8),
                            AnimatedSwitcher(
                              duration: const Duration(milliseconds: 300),
                              child: Text(
                                widget.items[_index].overview ?? '',
                                key: ValueKey('ov-${widget.items[_index].id}'),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                textAlign: widget.mirror ? TextAlign.right : TextAlign.left,
                                style: const TextStyle(color: Color(0xFFD4DCE8), fontSize: 13, height: 1.5),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.info_outline_rounded, color: focused ? kTvBrandBright : const Color(0xB3FFFFFF), size: 13),
                                const SizedBox(width: 5),
                                Text(focused ? '按 OK 进入详情播放' : '点击 / OK 查看详情',
                                    style: TextStyle(color: focused ? kTvBrandBright : const Color(0xB3FFFFFF), fontSize: 11.5, fontWeight: FontWeight.w500)),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (widget.items.length > 1)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 14,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: List.generate(widget.items.length, (i) {
                          final active = i == _index;
                          return AnimatedContainer(
                            duration: const Duration(milliseconds: 240),
                            margin: const EdgeInsets.symmetric(horizontal: 3),
                            width: active ? 20 : 6,
                            height: 4,
                            decoration: BoxDecoration(
                              color: active ? Colors.white : Colors.white.withValues(alpha: 0.35),
                              borderRadius: BorderRadius.circular(99),
                            ),
                          );
                        }),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
    );
  }
}

class _TvHeroBackdrop extends StatelessWidget {
  final LibraryItem item;
  const _TvHeroBackdrop({required this.item});

  @override
  Widget build(BuildContext context) {
    final url = (item.backdrop ?? '').isNotEmpty ? item.backdrop! : (item.poster ?? '');
    if (url.isEmpty) {
      return const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF1E2A3B), Color(0xFF10141C)])));
    }
    // 限制解码宽度到 1080p 屏幕物理宽（避免 4K 原图直接解码占用数十 MB 内存并卡住启动/轮播）
    return Image.network(url, width: double.infinity, height: double.infinity, fit: BoxFit.cover,
        cacheWidth: 1280,
        filterQuality: FilterQuality.medium,
        alignment: const Alignment(0, -0.25),
        errorBuilder: (_, __, ___) => const ColoredBox(color: Color(0xFF171C27)));
  }
}

/// TV 海报卡：聚焦放大 + 白边光晕
class TvPosterCard extends StatelessWidget {
  final LibraryItem item;
  final VoidCallback onTap;
  final ValueChanged<String?>? onFocusImage;
  final bool autofocus;
  final bool showRatingBadge;
  const TvPosterCard({super.key, required this.item, required this.onTap, this.onFocusImage, this.autofocus = false, this.showRatingBadge = true});

  @override
  Widget build(BuildContext context) {
    final poster = (item.poster ?? '').isNotEmpty ? item.poster! : (item.backdrop ?? '');
    final ambient = (item.backdrop ?? '').isNotEmpty ? item.backdrop! : poster;
    return TvFocusable(
      onTap: onTap,
      autofocus: autofocus,
      ensureVisibleOnFocus: true,
      onFocusChange: (f) => onFocusImage?.call(f ? ambient : null),
      // 不再做 Scale 放大：放大超出横向行高会被视口裁掉海报顶部；改用固定描边槽位 + 品牌绿光晕，海报完整不变形
      builder: (context, focused) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              decoration: BoxDecoration(
                color: const Color(0xFF151A22),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: focused ? Colors.white : Colors.transparent, width: 3),
                // 仅聚焦卡保留紧凑绿光晕，未聚焦海报不带大半径模糊阴影，大幅降低 TV GPU 每帧开销
                boxShadow: focused
                    ? [
                        BoxShadow(color: kTvBrandBright.withValues(alpha: 0.42), blurRadius: 16),
                        BoxShadow(color: Colors.black.withValues(alpha: 0.55), blurRadius: 10, offset: const Offset(0, 4)),
                      ]
                    : null,
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(9),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (poster.isNotEmpty)
                      Image.network(poster,
                          fit: BoxFit.cover,
                          cacheWidth: 256,
                          errorBuilder: (_, __, ___) => Container(
                            decoration: const BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF26303C), Color(0xFF171C25)])),
                            alignment: Alignment.center,
                            child: const Icon(Icons.movie_outlined, color: Color(0x59FFFFFF), size: 30),
                          ))
                    else
                      Container(
                        decoration: const BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF1E2A3B), Color(0xFF10141C)])),
                        alignment: Alignment.center,
                        child: Text(item.title.isNotEmpty ? item.title.substring(0, 1) : 'V',
                            style: TextStyle(color: Colors.white.withValues(alpha: 0.75), fontSize: 30, fontWeight: FontWeight.w800)),
                      ),
                    if (showRatingBadge && item.rating != null && item.rating! > 0)
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: const BoxDecoration(color: kTvPill, borderRadius: BorderRadius.only(topLeft: Radius.circular(7))),
                          child: Text(item.rating!.toStringAsFixed(1), style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w700, height: 1.2)),
                        ),
                      ),
                    if (item.kind == 'episode' && item.episode != null)
                      Positioned(
                        left: 5,
                        top: 5,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                          decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.62), borderRadius: BorderRadius.circular(5)),
                          child: Text('S${item.season ?? 1}:E${item.episode}', style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700)),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 7),
          Text(item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: focused ? Colors.white : const Color(0xFFD7DDE6), fontSize: 13, fontWeight: FontWeight.w600, height: 1.2)),
          if (item.year != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text('${item.year}', style: const TextStyle(color: VidColors.muted, fontSize: 11, height: 1.15)),
            ),
        ],
      ),
    );
  }
}

class _TvPageTitle extends StatelessWidget {
  final String title;
  final String subtitle;
  final List<Widget> trailing;
  const _TvPageTitle({required this.title, required this.subtitle, this.trailing = const []});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(kTvPageX, 4, kTvPageX, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(title, style: const TextStyle(color: Colors.white, fontSize: 25, fontWeight: FontWeight.w700, letterSpacing: -0.4)),
          const SizedBox(width: 12),
          Text(subtitle, style: const TextStyle(color: VidColors.muted, fontSize: 13)),
          const Spacer(),
          ...trailing,
        ],
      ),
    );
  }
}

// ============================== 媒体库 ==============================

class _TvHomeTab extends StatefulWidget {
  final VidNestAppState state;
  final Future<void> Function(LibraryItem) onOpenDetail;
  final Future<void> Function({MediaServer? existing}) onAddServer;
  final Future<void> Function() onAddStorage;
  final ValueChanged<String?> onAmbient;
  final Color? ambientBase;
  final bool favOnly;
  final String? sourceFilter;
  const _TvHomeTab({
    required this.state,
    required this.onOpenDetail,
    required this.onAddServer,
    required this.onAddStorage,
    required this.onAmbient,
    this.ambientBase,
    this.favOnly = false,
    this.sourceFilter,
  });

  @override
  State<_TvHomeTab> createState() => _TvHomeTabState();
}

class _TvHomeTabState extends State<_TvHomeTab> {
  VidNestAppState get state => widget.state;
  Future<void> Function(LibraryItem) get onOpenDetail => widget.onOpenDetail;
  Future<void> Function({MediaServer? existing}) get onAddServer => widget.onAddServer;
  Future<void> Function() get onAddStorage => widget.onAddStorage;
  ValueChanged<String?> get onAmbient => widget.onAmbient;
  Color? get ambientBase => widget.ambientBase;
  bool get favOnly => widget.favOnly;
  String? get sourceFilter => widget.sourceFilter;

  int? _sig;
  List<LibraryItem> _items = const [];
  List<GenreRow> _genreRowsCache = const [];
  List<LibraryItem> _dedupedCache = const [];
  List<LibraryItem> _heroItemsCache = const [];

  @override
  Widget build(BuildContext context) {
    final cfg = state.cfg;
    final prefs = cfg.preferences;
    final favCount = favOnly ? cfg.playback.values.where((p) => p.favorite).length : 0;
    final sig = Object.hash(
      identityHashCode(cfg.libraryIndex),
      cfg.libraryIndex.length,
      sourceFilter,
      favOnly,
      favCount,
      prefs.showCategoryRows,
      prefs.sortOrder,
      prefs.hiddenGenres.join('|'),
      cfg.mediaServers.map((m) => '${m.id}:${m.enabled ? 1 : 0}').join(','),
    );
    // 大媒体库下每次顶栏显隐/取色 setState 都全量分组去重排序会导致滚动卡顿：仅在输入真实变化时重算
    if (sig != _sig) {
      _sig = sig;
      final activeServers = cfg.mediaServers.where((m) => m.enabled).toList();
      var items = activeServers.isEmpty && cfg.mediaServers.isNotEmpty ? const <LibraryItem>[] : cfg.libraryIndex;
      if (sourceFilter == 'files') {
        items = items.where((it) => !it.sourceId.startsWith('server:')).toList();
      } else if (sourceFilter != null) {
        items = items.where((it) => it.sourceId == sourceFilter).toList();
      }
      if (favOnly) {
        items = items.where((it) => cfg.playback[it.id]?.favorite ?? false).toList();
      }
      _items = items;
      _genreRowsCache = prefs.showCategoryRows
          ? buildCategoryRows(items, maxRows: 14).where((r) => !prefs.hiddenGenres.contains(r.name)).toList()
          : [];
      final deduped = [...dedupeBrowseItems(items)];
      switch (prefs.sortOrder) {
        case 'year':
          deduped.sort((a, b) => (b.year ?? 0).compareTo(a.year ?? 0));
          break;
        case 'rating':
          deduped.sort((a, b) => (b.rating ?? 0).compareTo(a.rating ?? 0));
          break;
        case 'title':
          deduped.sort((a, b) => a.title.compareTo(b.title));
          break;
        default:
          break;
      }
      _dedupedCache = deduped;
      final picked = pickHeroItems(items, limit: 5);
      _heroItemsCache = picked.isNotEmpty
          ? picked
          : ([...items]..sort((a, b) => b.addedAt.compareTo(a.addedAt))).take(5).toList();
    }
    final items = _items;
    final genreRows = _genreRowsCache;
    final deduped = _dedupedCache;
    final heroItems = _heroItemsCache;
    final continueList = state.continueWatchingFast();
    final width = MediaQuery.of(context).size.width;

    if (items.isEmpty && cfg.libraryIndex.isEmpty) {
      // VidHub 式无框空态：无笨重描边大盒子，小图标 + 适中标题 + 短说明 + 紧凑按钮，顶栏下方留白充足
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(kTvPageX, 176, kTvPageX, 36),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 50,
              height: 50,
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), color: kTvBrand.withValues(alpha: 0.13)),
              child: const Icon(Icons.movie_outlined, color: kTvBrandBright, size: 26),
            ),
            const SizedBox(height: 18),
            const Text('打造你的家庭影院', style: TextStyle(color: Colors.white, fontSize: 25, fontWeight: FontWeight.w700, letterSpacing: -0.2)),
            const SizedBox(height: 10),
            const SizedBox(
              width: 600,
              child: Text('添加 Emby / Jellyfin / Plex 影视服务器，或连接 WebDAV / AList 网盘。\n保存后自动读取媒体库，用遥控器在海报墙里挑选影片。',
                  style: TextStyle(color: Color(0xFF9AA4B2), fontSize: 14.5, height: 1.6)),
            ),
            const SizedBox(height: 24),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                TvActionButton(label: '添加影视服务器', icon: Icons.add_rounded, autofocus: true, onTap: () => onAddServer()),
                TvActionButton(label: '添加网盘 / NAS', icon: Icons.folder_open_rounded, primary: false, onTap: onAddStorage),
              ],
            ),
            if (state.importing)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: kTvBrandBright)),
                    const SizedBox(width: 10),
                    Flexible(child: Text(state.importStep ?? '正在读取媒体库…', style: const TextStyle(color: kTvBrandBright, fontSize: 13))),
                  ],
                ),
              ),
          ],
        ),
      );
    }

    return CustomScrollView(
      physics: const BouncingScrollPhysics(),
      slivers: [
        if (heroItems.isNotEmpty && prefs.showHeroCarousel)
          SliverToBoxAdapter(
            child: _TvHeroCarousel(
              items: heroItems,
              onOpen: onOpenDetail,
              onAmbient: onAmbient,
              ambientBase: ambientBase,
              mirror: state.cfg.preferences.mirrorLayout,
            ),
          )
        else
          const SliverToBoxAdapter(child: SizedBox(height: 150)),
        if (continueList.isNotEmpty) ...[
          const SliverToBoxAdapter(child: _TvSectionTitle('继续观看')),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 126,
              child: ListView.separated(
                clipBehavior: Clip.none,
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: kTvPageX),
                physics: const BouncingScrollPhysics(),
                itemCount: continueList.length,
                separatorBuilder: (_, __) => const SizedBox(width: 14),
                itemBuilder: (context, i) {
                  final it = continueList[i];
                  return _TvContinueCard(item: it, progress: cfg.playback[it.id]?.progress ?? 0, onTap: () => onOpenDetail(it), onFocusImage: onAmbient);
                },
              ),
            ),
          ),
        ],
        for (final row in genreRows) ...[
          SliverToBoxAdapter(child: _TvSectionTitle(row.name)),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 244,
              child: ListView.separated(
                clipBehavior: Clip.none,
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: kTvPageX),
                physics: const BouncingScrollPhysics(),
                itemCount: row.items.length > 14 ? 14 : row.items.length,
                separatorBuilder: (_, __) => const SizedBox(width: 16),
                itemBuilder: (context, i) {
                  final it = row.items[i];
                  // 上下各留 5dp 安全余量：聚焦描边与底部年份绝不贴边被相邻行/视口切到
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: SizedBox(
                      width: 128,
                      child: TvPosterCard(item: it, onTap: () => onOpenDetail(it), onFocusImage: onAmbient, showRatingBadge: prefs.showRatingBadge),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
        if (items.isEmpty)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(kTvPageX, 12, kTvPageX, 24),
              child: Text('当前来源暂无影片，点击顶部「全部来源」切换来源或点刷新图标重新读取。',
                  style: TextStyle(color: VidColors.muted, fontSize: 14)),
            ),
          ),
        const SliverToBoxAdapter(child: _TvSectionTitle('全部影片')),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(kTvPageX, 0, kTvPageX, 40),
          sliver: SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: width >= 1300 ? 7 : 6, mainAxisSpacing: 20, crossAxisSpacing: 14, childAspectRatio: 0.53),
            delegate: SliverChildBuilderDelegate(
              (context, i) => TvPosterCard(item: deduped[i], onTap: () => onOpenDetail(deduped[i]), onFocusImage: onAmbient, showRatingBadge: prefs.showRatingBadge),
              childCount: deduped.length,
            ),
          ),
        ),
      ],
    );
  }
}

class _TvSectionTitle extends StatelessWidget {
  final String title;
  const _TvSectionTitle(this.title);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(kTvPageX, 20, kTvPageX, 10),
      child: Text(title, style: const TextStyle(color: Color(0xFFF2F5F8), fontSize: 18, fontWeight: FontWeight.w700, letterSpacing: -0.2)),
    );
  }
}

class _TvContinueCard extends StatelessWidget {
  final LibraryItem item;
  final double progress;
  final VoidCallback onTap;
  final ValueChanged<String?> onFocusImage;
  const _TvContinueCard({required this.item, required this.progress, required this.onTap, required this.onFocusImage});

  @override
  Widget build(BuildContext context) {
    final url = (item.backdrop ?? '').isNotEmpty ? item.backdrop! : (item.poster ?? '');
    return TvFocusable(
      onTap: onTap,
      ensureVisibleOnFocus: true,
      onFocusChange: (f) => onFocusImage(f ? url : null),
      builder: (context, focused) => AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: 216,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: focused ? Colors.white : Colors.transparent, width: 2.4),
            boxShadow: focused
                ? [BoxShadow(color: kTvBrandBright.withValues(alpha: 0.42), blurRadius: 20), BoxShadow(color: Colors.black.withValues(alpha: 0.55), blurRadius: 18)]
                : null,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (url.isNotEmpty)
                  Image.network(url, fit: BoxFit.cover, cacheWidth: 432, errorBuilder: (_, __, ___) => const ColoredBox(color: Color(0xFF171C27)))
                else
                  const ColoredBox(color: Color(0xFF171C27)),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Colors.black.withValues(alpha: 0.84)]),
                  ),
                ),
                Positioned(
                  left: 12,
                  right: 12,
                  bottom: 10,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(99),
                        child: LinearProgressIndicator(
                          value: progress.clamp(0.02, 1.0),
                          minHeight: 3,
                          backgroundColor: Colors.white.withValues(alpha: 0.24),
                          valueColor: const AlwaysStoppedAnimation(kTvBrandBright),
                        ),
                      ),
                    ],
                  ),
                ),
                if (focused) const Center(child: Icon(Icons.play_circle_fill_rounded, color: Color(0xD9FFFFFF), size: 32)),
              ],
            ),
          ),
        ),
    );
  }
}

// ============================== 发现 ==============================

class _TvDiscoverTab extends StatefulWidget {
  final VidNestAppState state;
  final Future<void> Function(LibraryItem) onOpenDetail;
  final ValueChanged<String?> onAmbient;
  const _TvDiscoverTab({required this.state, required this.onOpenDetail, required this.onAmbient});

  @override
  State<_TvDiscoverTab> createState() => _TvDiscoverTabState();
}

class _TvDiscoverTabState extends State<_TvDiscoverTab> {
  String _filter = 'all';
  int? _cacheSig;
  List<LibraryItem> _itemsCache = const [];

  List<LibraryItem> _items() {
    final cfg = widget.state.cfg;
    final pbLen = (_filter == 'unwatched' || _filter == 'fav') ? cfg.playback.length : 0;
    final sig = Object.hash(widget.state.librarySig, _filter, pbLen);
    if (_cacheSig == sig) return _itemsCache;
    _cacheSig = sig;
    // 基于去重后的剧/电影列表筛选排序，避免 10w+ 单集每次重排卡顿
    Iterable<LibraryItem> list = widget.state.dedupedLibrary;
    switch (_filter) {
      case 'movie':
        list = list.where((i) => i.kind != 'episode');
        break;
      case 'episode':
        list = list.where((i) => i.kind == 'episode');
        break;
      case 'unwatched':
        list = list.where((i) => !(cfg.playback[i.id]?.played ?? false));
        break;
      case 'fav':
        list = list.where((i) => cfg.playback[i.id]?.favorite ?? false);
        break;
    }
    final out = list.toList()..sort((a, b) => b.addedAt.compareTo(a.addedAt));
    _itemsCache = out;
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final items = _items();
    final width = MediaQuery.of(context).size.width;
    final cols = width >= 1700 ? 6 : (width >= 1200 ? 5 : 4);
    const filters = [('all', '全部'), ('movie', '电影'), ('episode', '剧集'), ('unwatched', '未看'), ('fav', '收藏')];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _TvPageTitle(title: '发现', subtitle: '共 ${items.length} 部', trailing: [
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Row(
              children: [
                for (final f in filters) ...[
                  TvFocusable(
                    onTap: () => setState(() => _filter = f.$1),
                    builder: (context, focused) {
                      final selected = _filter == f.$1;
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        height: 40,
                        padding: EdgeInsets.symmetric(horizontal: focused ? 22 : 18),
                        decoration: BoxDecoration(
                          color: selected ? kTvBrand.withValues(alpha: 0.22) : (focused ? const Color(0x24FFFFFF) : const Color(0x14FFFFFF)),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: focused ? Colors.white : (selected ? kTvBrand.withValues(alpha: 0.6) : Colors.transparent), width: focused ? 2 : 1),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(f.$2, style: TextStyle(color: selected || focused ? Colors.white : VidColors.muted, fontSize: 15, fontWeight: selected ? FontWeight.w700 : FontWeight.w500)),
                          ],
                        ),
                      );
                    },
                  ),
                  const SizedBox(width: 10),
                ],
              ],
            ),
          ),
        ]),
        Expanded(
          child: items.isEmpty
              ? const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.search_off_rounded, color: VidColors.muted, size: 64),
                      SizedBox(height: 14),
                      Text('没有符合条件的影片', style: TextStyle(color: VidColors.muted, fontSize: 18)),
                    ],
                  ),
                )
              : GridView.builder(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(kTvPageX, 22, kTvPageX, 46),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: cols, mainAxisSpacing: 26, crossAxisSpacing: 20, childAspectRatio: 0.56),
                  itemCount: items.length,
                  itemBuilder: (context, i) => TvPosterCard(item: items[i], onTap: () => widget.onOpenDetail(items[i]), onFocusImage: widget.onAmbient),
                ),
        ),
      ],
    );
  }
}

// ============================== 服务器 ==============================


// ============================== 文件源 ==============================

class _TvSourcesTab extends StatelessWidget {
  final VidNestAppState state;
  final Future<void> Function() onAdd;
  final void Function(String) onToast;
  const _TvSourcesTab({required this.state, required this.onAdd, required this.onToast});

  @override
  Widget build(BuildContext context) {
    final sources = state.cfg.fileSources;
    if (sources.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(kTvPageX, 18, kTvPageX, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('还没有文件源', style: TextStyle(color: Colors.white, fontSize: 23, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          const Text('添加 WebDAV / AList / NAS 网盘后，海报汇入「媒体库」。', style: TextStyle(color: VidColors.muted, fontSize: 14)),
          const SizedBox(height: 20),
          TvActionButton(label: '添加文件源', icon: Icons.create_new_folder_outlined, autofocus: true, onTap: onAdd),
        ]),
      );
    }
    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(kTvPageX, 14, kTvPageX, 40),
      children: [
        Wrap(
          spacing: 18,
          runSpacing: 16,
          children: [
            for (final src in sources)
              TvFocusable(
                onTap: () => _actions(context, src),
                builder: (context, focused) => AnimatedScale(
                  scale: focused ? 1.03 : 1.0,
                  duration: const Duration(milliseconds: 150),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    width: 404,
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                    decoration: BoxDecoration(
                      color: const Color(0xFF282828),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: focused ? Colors.white : Colors.white.withValues(alpha: 0.06), width: focused ? 2 : 1),
                    ),
                    child: Opacity(
                      opacity: src.enabled ? 1 : 0.55,
                      child: Row(children: [
                        const Icon(Icons.folder_rounded, color: Color(0xFFFFC107), size: 34),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(src.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w600)),
                            const SizedBox(height: 4),
                            Text('${src.kind.name} · ${src.enabled ? '已启用' : '已隐藏'}',
                                style: const TextStyle(color: Color(0xFFB0B6C0), fontSize: 12)),
                          ]),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Future<void> _actions(BuildContext context, FileSource src) async {
    final choice = await showDialog<int>(
      context: context,
      builder: (_) => _TvDialog(
        title: src.name,
        options: [
          const _TvDialogOption(icon: Icons.refresh_rounded, label: '刷新扫描'),
          _TvDialogOption(icon: src.enabled ? Icons.visibility_off_outlined : Icons.visibility_outlined, label: src.enabled ? '从媒体库隐藏' : '在媒体库显示'),
          _TvDialogOption(icon: Icons.cloud_outlined, label: src.syncEnabled ? '关闭云端同步' : '开启云端同步'),
          const _TvDialogOption(icon: Icons.delete_outline_rounded, label: '删除文件源', danger: true),
        ],
      ),
    );
    if (choice == null || !context.mounted) return;
    switch (choice) {
      case 0:
        try {
          final n = await state.refreshSource(src);
          onToast('已刷新「${src.name}」· $n 部影片');
        } catch (e) {
          onToast('刷新失败：$e');
        }
        break;
      case 1:
        await state.toggleSourceEnabled(src.id);
        break;
      case 2:
        await state.toggleSourceSync(src.id);
        break;
      case 3:
        await state.deleteSource(src.id);
        break;
    }
  }
}

class _TvServersTab extends StatelessWidget {
  final VidNestAppState state;
  final Future<void> Function({MediaServer? existing}) onAdd;
  final void Function(MediaServer) onEdit;
  final void Function(String) onToast;
  const _TvServersTab({required this.state, required this.onAdd, required this.onEdit, required this.onToast});

  @override
  Widget build(BuildContext context) {
    final servers = state.cfg.mediaServers;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _TvPageTitle(
          title: '影视服务器',
          subtitle: '${servers.length} 台 · 影片汇入媒体库',
          trailing: [TvActionButton(label: '添加服务器', icon: Icons.add_rounded, autofocus: true, onTap: () => onAdd())],
        ),
        if (state.importing)
          Padding(
            padding: const EdgeInsets.fromLTRB(kTvPageX, 16, kTvPageX, 0),
            child: Row(
              children: [
                const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: kTvBrandBright)),
                const SizedBox(width: 10),
                Text(state.importStep ?? '正在刷新…', style: const TextStyle(color: kTvBrandBright, fontSize: 15)),
              ],
            ),
          ),
        Expanded(
          child: servers.isEmpty
              ? SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  child: Padding(
                  padding: const EdgeInsets.fromLTRB(kTvPageX, 14, kTvPageX, 32),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.dns_outlined, color: kTvBrandBright, size: 30),
                      const SizedBox(height: 12),
                      const Text('还没有影视服务器', style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 8),
                      const Text('支持 Emby、Jellyfin、Plex，以及飞牛 / 绿联 / 极空间等 NAS 影视中心。\n添加后自动读取媒体库，海报汇入「媒体库」。',
                          style: TextStyle(color: VidColors.muted, fontSize: 14, height: 1.6)),
                      const SizedBox(height: 20),
                      TvActionButton(label: '添加服务器', icon: Icons.add_rounded, onTap: () => onAdd()),
                    ],
                  ),
                ),
                )
              : ListView(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(kTvPageX, 14, kTvPageX, 40),
                  children: [
                    Wrap(
                      spacing: 16,
                      runSpacing: 16,
                      children: [
                        for (final ms in servers)
                          _TvServerCard(
                            server: ms,
                            movies: state.countKindForSource('server:${ms.id}', 'movie'),
                            shows: state.countKindForSource('server:${ms.id}', 'episode'),
                            onTap: () => _actions(context, ms),
                          ),
                      ],
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  Future<void> _actions(BuildContext context, MediaServer ms) async {
    final choice = await showDialog<int>(
      context: context,
      builder: (_) => _TvDialog(
        title: serverDisplayName(ms),
        subtitle: serverBaseUrl(ms),
        options: [
          const _TvDialogOption(icon: Icons.refresh_rounded, label: '刷新媒体库'),
          _TvDialogOption(icon: ms.enabled ? Icons.visibility_off_outlined : Icons.visibility_outlined, label: ms.enabled ? '从媒体库隐藏' : '在媒体库显示'),
          _TvDialogOption(icon: Icons.cloud_outlined, label: ms.syncEnabled ? '关闭云端同步' : '开启云端同步'),
          const _TvDialogOption(icon: Icons.edit_outlined, label: '编辑配置'),
          const _TvDialogOption(icon: Icons.delete_outline_rounded, label: '删除服务器', danger: true),
        ],
      ),
    );
    if (choice == null || !context.mounted) return;
    switch (choice) {
      case 0:
        try {
          final out = await state.refreshServer(ms);
          onToast('已刷新「${serverDisplayName(ms)}」· ${out.imported} 部影片');
        } catch (e) {
          onToast('刷新失败：$e');
        }
        break;
      case 1:
        await state.toggleServerEnabled(ms.id);
        break;
      case 2:
        await state.toggleServerSync(ms.id);
        break;
      case 3:
        onEdit(ms);
        break;
      case 4:
        final ok = await showDialog<int>(
          context: context,
          builder: (_) => _TvDialog(
            title: '删除「${serverDisplayName(ms)}」？',
            subtitle: '该服务器导入的影片也会从媒体库移除',
            options: const [
              _TvDialogOption(icon: Icons.delete_outline_rounded, label: '确认删除', danger: true),
              _TvDialogOption(icon: Icons.close_rounded, label: '取消'),
            ],
          ),
        );
        if (ok == 0) await state.deleteServer(ms.id);
        break;
    }
  }
}

class _TvServerCard extends StatelessWidget {
  final MediaServer server;
  final int movies;
  final int shows;
  final VoidCallback onTap;
  const _TvServerCard({required this.server, required this.movies, required this.shows, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final sp = serverSpecOf(server.kind);
    return TvFocusable(
      onTap: onTap,
      builder: (context, focused) => AnimatedScale(
        scale: focused ? 1.05 : 1.0,
        duration: const Duration(milliseconds: 150),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 420,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xFF282828),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: focused ? Colors.white : Colors.white.withValues(alpha: 0.06), width: focused ? 2 : 1),
          ),
          child: Opacity(
            opacity: server.enabled ? 1 : 0.55,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    VinBrandIcon(text: sp.brandText, color: sp.brandColor, size: 34, fontSize: 15, iconUrl: server.icon),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(serverDisplayName(server), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w600)),
                          const SizedBox(height: 2),
                          Text(serverBaseUrl(server), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xFFB0B6C0), fontSize: 12)),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    _chip('电影 $movies'),
                    const SizedBox(width: 6),
                    _chip('剧集 $shows'),
                    const Spacer(),
                    Container(width: 7, height: 7, decoration: BoxDecoration(shape: BoxShape.circle, color: server.enabled ? kTvBrandBright : VidColors.muted)),
                    const SizedBox(width: 5),
                    Flexible(child: Text('${sp.label} · ${server.enabled ? '已启用' : '已隐藏'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: VidColors.muted, fontSize: 11.5))),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _chip(String t) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: const Color(0x14FFFFFF), borderRadius: BorderRadius.circular(6)),
        child: Text(t, style: const TextStyle(color: Color(0xFFB9C2D0), fontSize: 11.5, fontWeight: FontWeight.w500)),
      );
}

// ============================== 设置 ==============================

double _tvPanelWidth(BuildContext context) {
  final w = MediaQuery.sizeOf(context).width;
  return (w * 0.42).clamp(340.0, 430.0).toDouble();
}

bool _isBackKey(KeyEvent e) =>
    e is KeyDownEvent && (e.logicalKey == LogicalKeyboardKey.goBack || e.logicalKey == LogicalKeyboardKey.escape);

/// VidHub 式左侧同侧面板外壳：贴屏幕左缘全高、深灰 #262626 底、居中标题、左滑入场动画
class _TvSidePanelShell extends StatelessWidget {
  final String title;
  final String? subtitle;
  final VoidCallback? onBack;
  final Widget child;
  final Color backgroundColor;
  const _TvSidePanelShell({
    required this.title,
    required this.child,
    this.subtitle,
    this.onBack,
    this.backgroundColor = const Color(0xFF262626),
  });

  @override
  Widget build(BuildContext context) {
    final panel = Container(
      width: _tvPanelWidth(context),
      height: MediaQuery.sizeOf(context).height,
      decoration: BoxDecoration(
        color: backgroundColor,
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.5), blurRadius: 44, offset: const Offset(18, 0))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 22, 16, 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 34,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w700, height: 1.2)),
                      if (onBack != null)
                        Positioned(
                          left: 0,
                          child: TvFocusable(
                            onTap: onBack,
                            builder: (context, focused) => Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: focused ? const Color(0x4AFFFFFF) : const Color(0x1AFFFFFF),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: focused ? Colors.white : Colors.transparent),
                              ),
                              child: const Icon(Icons.chevron_left_rounded, color: Colors.white, size: 22),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center,
                        style: const TextStyle(color: Color(0x99FFFFFF), fontSize: 11.5)),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(child: child),
        ],
      ),
    );
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: -1, end: 0),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      builder: (context, v, ch) => FractionalTranslation(translation: Offset(v, 0), child: ch),
      child: panel,
    );
  }
}

/// TV 同侧设置面板：叠在当前媒体库/来源页上方左侧滑出，分组列表 + 行内展开选项 + 二级页（对齐 VidHub 设置）
class _TvSettingsPanel extends StatefulWidget {
  final VidNestAppState state;
  final VoidCallback onClose;
  final void Function(String) onToast;
  final VoidCallback onMediaManage;
  final VoidCallback onRefresh;
  final Future<void> Function() onSwitchSource;
  const _TvSettingsPanel({
    super.key,
    required this.state,
    required this.onClose,
    required this.onToast,
    required this.onMediaManage,
    required this.onRefresh,
    required this.onSwitchSource,
  });

  @override
  State<_TvSettingsPanel> createState() => _TvSettingsPanelState();
}

class _TvSettingsPanelState extends State<_TvSettingsPanel> {
  String _page = 'root'; // root | account | about
  String? _expanded;
  final FocusScopeNode _panelScope = FocusScopeNode(debugLabel: 'TvSettingsScope');

  VidNestAppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    _restorePanelFocus();
  }

  @override
  void dispose() {
    _panelScope.dispose();
    super.dispose();
  }

  bool _usableNode(FocusNode? node) {
    if (node == null || node is FocusScopeNode || !node.canRequestFocus || node.skipTraversal) return false;
    final ctx = node.context;
    if (ctx == null || !ctx.mounted) return false;
    final ro = ctx.findRenderObject();
    return ro is RenderBox && ro.attached && ro.hasSize && !ro.size.isEmpty;
  }

  FocusNode? _firstLeaf(FocusNode node) {
    for (final c in node.children) {
      final deep = _firstLeaf(c);
      if (deep != null) return deep;
      if (_usableNode(c)) return c;
    }
    return _usableNode(node) ? node : null;
  }

  /// 设置面板打开或内部页/展开项切换导致原焦点节点被卸载后，把焦点收回面板内首个可用设置行
  void _restorePanelFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final pf = FocusManager.instance.primaryFocus;
      if (pf != null && pf != _panelScope && pf.ancestors.contains(_panelScope) && _usableNode(pf)) return;
      (_firstLeaf(_panelScope) ?? _panelScope).requestFocus();
    });
  }

  String get _title => switch (_page) {
        'account' => '账号与同步',
        'about' => '关于',
        _ => '设置',
      };

  /// 系统物理返回键入口（与面板键盘返回键共用同一分层逻辑）
  void handleSystemBack() => _back();

  void _back() {
    if (_expanded != null) {
      setState(() => _expanded = null);
      _restorePanelFocus();
    } else if (_page != 'root') {
      setState(() {
        _page = 'root';
        _expanded = null;
      });
      _restorePanelFocus();
    } else {
      widget.onClose();
    }
  }

  Future<void> _apply(ValueChanged<Preferences> mutate) async {
    await state.updatePreferences((p) => mutate(p));
  }

  Widget _section(String title) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 9),
        child: Text(title, style: const TextStyle(color: Color(0xFFC8CDD4), fontSize: 13, fontWeight: FontWeight.w600, letterSpacing: 0.3)),
      );

  Widget _switchItem(String title, bool current, void Function(Preferences p, bool next) setter, {String? subtitle, String? toastLabel}) {
    return _settingRow(
      title: title,
      subtitle: subtitle,
      value: current ? '已开启' : '已关闭',
      onTap: () async {
        final next = !current;
        await _apply((p) => setter(p, next));
        if (toastLabel != null) widget.onToast(next ? '$toastLabel：已开启' : '$toastLabel：已关闭');
      },
    );
  }

  Widget _optionItem(
    String id,
    String title,
    String currentLabel,
    List<List<String>> opts,
    void Function(String value) onPick, {
    String? subtitle,
    String? currentValue,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _settingRow(
          title: title,
          subtitle: subtitle,
          value: currentLabel,
          arrow: true,
          onTap: () => setState(() => _expanded = _expanded == id ? null : id),
        ),
        if (_expanded == id)
          Container(
            margin: const EdgeInsets.fromLTRB(20, 0, 20, 10),
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(color: const Color(0xFF2E2E2E), borderRadius: BorderRadius.circular(9)),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final o in opts)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: TvFocusable(
                      ensureVisibleOnFocus: true,
                      onTap: () {
                        onPick(o[1]);
                        setState(() => _expanded = null);
                        _restorePanelFocus();
                      },
                      builder: (context, focused) {
                        final selected = currentValue != null ? o[1] == currentValue : o[0] == currentLabel;
                        return Container(
                          height: 38,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          decoration: BoxDecoration(
                            color: selected ? kTvPill : (focused ? const Color(0xFF5A5A5A) : Colors.transparent),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: focused ? Colors.white : Colors.transparent),
                          ),
                          alignment: Alignment.centerLeft,
                          child: Text(o[0],
                              style: TextStyle(
                                  color: Colors.white, fontSize: 14, fontWeight: selected || focused ? FontWeight.w600 : FontWeight.w400)),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _settingRow({
    required String title,
    String? subtitle,
    String? value,
    bool arrow = false,
    bool autofocus = false,
    VoidCallback? onTap,
  }) {
    final rowContent = Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title, style: const TextStyle(color: Colors.white, fontSize: 14.5, fontWeight: FontWeight.w500, height: 1.25)),
              if (subtitle != null) ...[
                const SizedBox(height: 4),
                Text(subtitle, style: const TextStyle(color: Color(0xFFADADAD), fontSize: 11, height: 1.35)),
              ],
            ],
          ),
        ),
        if (value != null) ...[
          const SizedBox(width: 10),
          Flexible(
            child: Text(value, textAlign: TextAlign.right, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Color(0xD9FFFFFF), fontSize: 13.5, fontWeight: FontWeight.w500)),
          ),
        ],
        if (arrow) ...[
          const SizedBox(width: 4),
          const Icon(Icons.chevron_right_rounded, size: 18, color: Color(0x99FFFFFF)),
        ],
      ],
    );
    if (onTap == null) {
      return Opacity(opacity: 0.45, child: _greyBox(child: rowContent, focused: false, tight: subtitle != null));
    }
    return TvFocusable(
      onTap: onTap,
      autofocus: autofocus,
      ensureVisibleOnFocus: true,
      builder: (context, focused) => _greyBox(child: rowContent, focused: focused, tight: subtitle != null),
    );
  }

  Widget _greyBox({required Widget child, required bool focused, required bool tight}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        padding: EdgeInsets.symmetric(horizontal: 14, vertical: tight ? 11 : 10),
        decoration: BoxDecoration(
          color: focused ? const Color(0xFF4B525A) : const Color(0xFF32353A),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: focused ? kTvBrandBright : Colors.transparent, width: focused ? 1.6 : 1),
          boxShadow: focused ? [BoxShadow(color: kTvBrand.withValues(alpha: 0.18), blurRadius: 14)] : null,
        ),
        child: child,
      ),
    );
  }

  Future<void> _accountActions() async {
    if (!state.loggedIn) {
      await Navigator.of(context).push(_fade(LoginPage(state: state)));
      if (mounted) setState(() {});
      return;
    }
    final choice = await showDialog<int>(
      context: context,
      builder: (_) => _TvDialog(
        title: state.user!.username,
        subtitle: '已登录 · 跨设备同步',
        options: const [
          _TvDialogOption(icon: Icons.cloud_upload_outlined, label: '上传本机配置到云端'),
          _TvDialogOption(icon: Icons.logout_rounded, label: '退出登录', danger: true),
          _TvDialogOption(icon: Icons.close_rounded, label: '取消'),
        ],
      ),
    );
    if (choice == 0) {
      final ok = await state.pushCloud(syncKeys);
      widget.onToast(ok ? '已上传本机配置' : '上传失败，请检查服务端');
    } else if (choice == 1) {
      await state.logout();
      widget.onToast('已退出登录，本地配置保留');
    }
    if (mounted) setState(() {});
  }

  Widget _buildAccountPage() {
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        _section('账号'),
        _settingRow(
          title: state.loggedIn ? state.user!.username : '登录以跨设备同步',
          subtitle: state.loggedIn ? '已登录 · 点击管理云端同步与退出' : '登录后同步服务器 / 文件源 / 播放进度',
          arrow: true,
          autofocus: true,
          onTap: _accountActions,
        ),
        _settingRow(
          title: '获取云端配置',
          subtitle: '拉取同账号其他设备保存的配置',
          value: state.syncing ? '同步中…' : null,
          arrow: true,
          onTap: () async {
            if (!state.loggedIn) {
              widget.onToast('请先登录账号');
              return;
            }
            final ok = await state.pullCloud();
            widget.onToast(ok ? '已同步云端配置' : '同步失败，请检查服务端地址');
          },
        ),
        if (state.loggedIn)
          _settingRow(
            title: '上传本机配置',
            subtitle: '将当前服务器与偏好上传到云端',
            arrow: true,
            onTap: () async {
              final ok = await state.pushCloud(syncKeys);
              widget.onToast(ok ? '已上传本机配置' : '上传失败，请检查服务端');
            },
          ),
        _section('来源与媒体'),
        _settingRow(title: '切换来源', subtitle: '按文件源或影视服务器筛选媒体库', arrow: true, onTap: () => widget.onSwitchSource()),
        _settingRow(title: '媒体管理', subtitle: '勾选首页显示的分类行', arrow: true, onTap: widget.onMediaManage),
      ],
    );
  }

  Widget _buildAboutPage() {
    return ListView(
      padding: const EdgeInsets.only(top: 8, bottom: 24),
      children: [
        Center(child: Image.asset('assets/brand_play.png', height: 56, errorBuilder: (_, __, ___) => const SizedBox(height: 56))),
        const SizedBox(height: 10),
        const Center(child: Text('VidRidge TV', style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800))),
        const SizedBox(height: 4),
        Center(
          child: Text(tvAppVersion == 'dev' ? '开发版 · libmpv 大屏播放内核' : 'v$tvAppVersion · libmpv 大屏播放内核',
              style: const TextStyle(color: VidColors.muted, fontSize: 12)),
        ),
        const SizedBox(height: 12),
        _section('版本与更新'),
        _settingRow(
          title: '检查更新',
          subtitle: '发现新版本会弹出确认，确认后下载并调起安装器',
          arrow: true,
          autofocus: true,
          onTap: () async {
            final found = await state.updater.check(manual: true);
            // 发现新版本时不自动下载：由全局更新确认弹窗接管焦点，用户确认后才下载安装
            if (!found) {
              widget.onToast(state.updater.message.isEmpty ? '已是最新版本' : state.updater.message);
            }
          },
        ),
        _settingRow(title: '当前版本', value: tvAppVersion),
        _settingRow(title: '在线媒体库影片', value: '${state.cfg.libraryIndex.length} 部'),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final prefs = state.cfg.preferences;
    Widget body;
    if (_page == 'account') {
      body = _buildAccountPage();
    } else if (_page == 'about') {
      body = _buildAboutPage();
    } else {
      body = ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          _section('账号'),
          _settingRow(
            title: state.loggedIn ? '账号与云端同步' : '登录以跨设备同步',
            subtitle: state.loggedIn ? '管理云端上传 / 拉取与退出登录' : '登录后同步服务器 / 文件源 / 播放进度',
            value: state.loggedIn ? state.user!.username : null,
            arrow: true,
            autofocus: true,
            onTap: () {
              setState(() => _page = 'account');
              _restorePanelFocus();
            },
          ),
          _section('播放器'),
          _optionItem('seekSec', '快进 / 快退间隔', '${prefs.seekSeconds}秒', [
            ['5秒', '5'],
            ['10秒', '10'],
            ['15秒', '15'],
            ['30秒', '30'],
            ['60秒', '60'],
          ], (v) => _apply((p) => p.seekSeconds = int.parse(v)), currentValue: '${prefs.seekSeconds}'),
          _optionItem('resumeMode', '继续播放', prefs.resumeMode == 'start' ? '从头开始' : '继续播放', [
            ['继续播放（上次进度）', 'resume'],
            ['从头开始播放', 'start'],
          ], (v) => _apply((p) => p.resumeMode = v), currentValue: prefs.resumeMode),
          _optionItem('rate', '默认倍速', prefs.rate == prefs.rate.roundToDouble() ? '${prefs.rate.toStringAsFixed(1)}x' : '${prefs.rate}x', [
            ['0.75x', '0.75'],
            ['1.0x', '1.0'],
            ['1.25x', '1.25'],
            ['1.5x', '1.5'],
            ['2.0x', '2.0'],
          ], (v) => _apply((p) => p.rate = double.parse(v)), currentValue: prefs.rate.toString()),
          _switchItem('始终记住播放速度', prefs.rememberRate, (p, v) => p.rememberRate = v, subtitle: '关闭后每次播放固定使用 1.0 倍速'),
          _switchItem('播放超过 95% 后自动标记为已观看', prefs.autoMarkPlayed, (p, v) => p.autoMarkPlayed = v),
          _section('通用'),
          _switchItem('隐藏剧透', prefs.hideSpoiler, (p, v) => p.hideSpoiler = v, subtitle: '开启后详情页简介需按 OK 手动展开'),
          _switchItem('显示评分角标', prefs.showRatingBadge, (p, v) => p.showRatingBadge = v),
          _switchItem('搜索页显示推荐观看', prefs.searchShowRecommend, (p, v) => p.searchShowRecommend = v),
          _switchItem('显示轮播图', prefs.showHeroCarousel, (p, v) => p.showHeroCarousel = v),
          _switchItem('显示分类海报行', prefs.showCategoryRows, (p, v) => p.showCategoryRows = v),
          _optionItem('sortOrder', '媒体排序方式', switch (prefs.sortOrder) {
            'year' => '↓ 发行年份',
            'rating' => '↓ 评分',
            'title' => '名称',
            _ => '↓ 添加日期',
          }, [
            ['↓ 添加日期', 'added'],
            ['↓ 发行年份', 'year'],
            ['↓ 评分', 'rating'],
            ['名称排序', 'title'],
          ], (v) => _apply((p) => p.sortOrder = v), currentValue: prefs.sortOrder),
          _switchItem('左右镜像布局', prefs.mirrorLayout, (p, v) => p.mirrorLayout = v, subtitle: '开启后导航靠右、Logo 在左'),
          _section('播放器界面'),
          _optionItem('remainTime', '进度条右侧时间', prefs.showRemainingTime ? '剩余时间' : '视频总时长', [
            ['视频总时长', '0'],
            ['剩余时间', '1'],
          ], (v) => _apply((p) => p.showRemainingTime = v == '1'), currentValue: prefs.showRemainingTime ? '1' : '0'),
          _optionItem('hideSec', '自动隐藏播放控制面板', '${prefs.controlsHideSec}秒', [
            ['3秒', '3'],
            ['5秒', '5'],
            ['8秒', '8'],
            ['10秒', '10'],
          ], (v) => _apply((p) => p.controlsHideSec = int.parse(v)), currentValue: '${prefs.controlsHideSec}'),
          _section('数据与媒体库'),
          _settingRow(title: '媒体库条目', value: '${state.cfg.libraryIndex.length} 部', subtitle: '服务器 ${state.cfg.mediaServers.length} 台 · 文件源 ${state.cfg.fileSources.length} 个'),
          _settingRow(title: '刷新全部影视库', subtitle: '重新扫描服务器与网盘文件源', arrow: true, onTap: widget.onRefresh),
          _settingRow(
            title: '清理媒体库缓存',
            subtitle: '保留服务器配置，移除已导入的海报',
            arrow: true,
            onTap: () async {
              final choice = await showDialog<int>(
                context: context,
                builder: (_) => const _TvDialog(
                  title: '清理媒体库缓存？',
                  subtitle: '服务器与网盘配置会保留，重新连接即可再次读取',
                  options: [
                    _TvDialogOption(icon: Icons.cleaning_services_outlined, label: '确认清理', danger: true),
                    _TvDialogOption(icon: Icons.close_rounded, label: '取消'),
                  ],
                ),
              );
              if (choice == 0) {
                await state.clearCache();
                widget.onToast('已清理媒体库缓存');
              }
            },
          ),
          _section('关于'),
          _settingRow(title: '关于 VidRidge TV', subtitle: '版本信息、检查更新与设备信息', arrow: true, onTap: () {
            setState(() => _page = 'about');
            _restorePanelFocus();
          }),
        ],
      );
    }
    // 根节点必须是 FocusScope（而非抢焦点的普通 Focus），让焦点直接落在首行设置项并支持方向键上下移动
    return FocusScope(
      node: _panelScope,
      autofocus: true,
      onKeyEvent: (node, e) {
        if (_isBackKey(e)) {
          _back();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: FocusTraversalGroup(
        policy: OrderedTraversalPolicy(
          requestFocusCallback: _makeSmoothFocusRequest(topInset: () => 72.0, bottomInset: 28),
        ),
        child: _TvSidePanelShell(
          title: _title,
          onBack: _page == 'root' ? null : _back,
          child: body,
        ),
      ),
    );
  }
}

/// VidHub TV 原版退出确认（参考 Android TV 截图）：屏幕居中紧凑圆角卡片，标题+说明居中，
/// 底部左右并排双按钮（左灰「继续使用」默认聚焦，右绿「退出应用」），而非整高左侧空白面板。
class _ExitConfirmDialog extends StatelessWidget {
  const _ExitConfirmDialog();

  Widget _action({
    required String label,
    required VoidCallback onTap,
    required bool primary,
    bool autofocus = false,
  }) {
    return TvFocusable(
      autofocus: autofocus,
      onTap: onTap,
      builder: (context, focused) => AnimatedScale(
        scale: focused ? 1.04 : 1.0,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: primary
                ? (focused ? kTvBrandBright : kTvBrand)
                : (focused ? const Color(0xFF4D525C) : const Color(0xFF363942)),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: focused ? Colors.white.withValues(alpha: 0.9) : Colors.transparent,
              width: focused ? 1.6 : 1,
            ),
            boxShadow: focused
                ? [BoxShadow(color: (primary ? kTvBrand : Colors.black).withValues(alpha: 0.32), blurRadius: 16)]
                : null,
          ),
          child: Text(label,
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 14.5,
                  fontWeight: primary || focused ? FontWeight.w700 : FontWeight.w600)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      alignment: Alignment.center,
      insetPadding: EdgeInsets.zero,
      backgroundColor: Colors.transparent,
      elevation: 0,
      child: FocusScope(
        autofocus: true,
        onKeyEvent: (node, e) {
          if (_isBackKey(e)) {
            Navigator.of(context).pop(0);
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0.94, end: 1.0),
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          builder: (context, s, ch) => Transform.scale(scale: s, child: ch),
          child: Container(
            width: 356,
            padding: const EdgeInsets.fromLTRB(24, 22, 24, 22),
            decoration: BoxDecoration(
              color: const Color(0xFF20242B),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
              boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.5), blurRadius: 42, offset: const Offset(0, 18))],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('退出 VidRidge TV？',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700, height: 1.25)),
                const SizedBox(height: 10),
                Text('确定要退出应用并返回电视桌面吗？',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.74), fontSize: 13.5, height: 1.4)),
                const SizedBox(height: 22),
                Row(children: [
                  Expanded(
                    child: _action(
                        label: '继续使用', onTap: () => Navigator.of(context).pop(0), primary: false, autofocus: true),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: _action(label: '退出应用', onTap: () => Navigator.of(context).pop(1), primary: true),
                  ),
                ]),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TvDialogOption {
  final IconData icon;
  final String label;
  final bool danger;
  final bool selected;
  const _TvDialogOption({required this.icon, required this.label, this.danger = false, this.selected = false});
}

/// 统一左侧同侧弹窗：所有确认框、来源选择、媒体管理多选均在左侧同侧面板中滑出，不弹居中框
class _TvDialog extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<_TvDialogOption> options;
  final void Function(int)? onPick; // 非空时点按不关闭（多选勾选）
  const _TvDialog({required this.title, this.subtitle, required this.options, this.onPick});

  @override
  Widget build(BuildContext context) {
    return Dialog(
      alignment: Alignment.centerLeft,
      insetPadding: EdgeInsets.zero,
      backgroundColor: Colors.transparent,
      elevation: 0,
      child: FocusScope(
        autofocus: true,
        onKeyEvent: (node, e) {
          if (_isBackKey(e)) {
            Navigator.of(context).pop();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: _TvSidePanelShell(
            title: title,
            subtitle: subtitle,
            onBack: () => Navigator.of(context).pop(),
            backgroundColor: const Color(0xFA232528),
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(0, 4, 0, 24),
              itemCount: options.length,
              itemBuilder: (context, i) {
                final opt = options[i];
                return Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: TvFocusable(
                    autofocus: i == 0,
                    onTap: () => onPick != null ? onPick!(i) : Navigator.pop(context, i),
                    builder: (context, focused) {
                      final bg = opt.selected
                          ? (focused ? kTvPillFocus : kTvPill)
                          : (focused ? const Color(0xFF585858) : const Color(0xFF3A3A3A));
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 130),
                        height: 46,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        decoration: BoxDecoration(
                          color: bg,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: focused ? Colors.white : Colors.transparent, width: 1.2),
                        ),
                        child: Row(
                          children: [
                            Icon(opt.icon, color: opt.danger ? VidColors.danger : Colors.white, size: 19),
                            const SizedBox(width: 11),
                            Expanded(
                              child: Text(opt.label, maxLines: 1, overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: opt.danger ? const Color(0xFFFF7B73) : Colors.white, fontSize: 15, fontWeight: FontWeight.w500)),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                );
              },
            ),
          ),
      ),
    );
  }
}

/// 左侧同侧搜索抽屉：顶部输入 + 推荐观看 / 实时匹配结果列表（与设置面板同侧同宽）
class _TvSearchDialog extends StatefulWidget {
  final List<LibraryItem> items;
  final ValueChanged<LibraryItem> onOpen;
  final bool showRecommend;
  final bool showRatingBadge;
  const _TvSearchDialog({
    required this.items,
    required this.onOpen,
    required this.showRecommend,
    required this.showRatingBadge,
  });

  @override
  State<_TvSearchDialog> createState() => _TvSearchDialogState();
}

class _TvSearchDialogState extends State<_TvSearchDialog> {
  final TextEditingController _ctrl = TextEditingController();
  String _query = '';
  late final List<LibraryItem> _recommendCache;

  @override
  void initState() {
    super.initState();
    if (widget.showRecommend) {
      final copy = [...widget.items]..sort((a, b) => (b.rating ?? 0).compareTo(a.rating ?? 0));
      _recommendCache = copy.take(24).toList();
    } else {
      _recommendCache = const [];
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    List<LibraryItem> list;
    String? groupTitle;
    if (q.isNotEmpty) {
      list = widget.items
          .where((it) => it.title.toLowerCase().contains(q) || it.name.toLowerCase().contains(q))
          .take(40)
          .toList();
      groupTitle = '搜索结果（${list.length}）';
    } else if (widget.showRecommend) {
      list = _recommendCache;
      groupTitle = '推荐观看';
    } else {
      list = const [];
    }
    return Dialog(
      alignment: Alignment.centerLeft,
      insetPadding: EdgeInsets.zero,
      backgroundColor: Colors.transparent,
      elevation: 0,
      child: FocusScope(
        autofocus: true,
        onKeyEvent: (node, e) {
          if (_isBackKey(e)) {
            Navigator.of(context).pop();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: _TvSidePanelShell(
            title: '搜索',
            onBack: () => Navigator.of(context).pop(),
            backgroundColor: const Color(0xFA222428),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                  child: TextField(
                    autofocus: true,
                    controller: _ctrl,
                    onChanged: (v) => setState(() => _query = v),
                    onSubmitted: (_) => FocusScope.of(context).nextFocus(),
                    textInputAction: TextInputAction.search,
                    style: const TextStyle(color: Colors.white, fontSize: 14.5),
                    decoration: InputDecoration(
                      hintText: '输入片名关键字…',
                      hintStyle: const TextStyle(color: Color(0x7AFFFFFF), fontSize: 13.5),
                      prefixIcon: const Icon(Icons.search_rounded, color: Color(0xB3FFFFFF), size: 20),
                      filled: true,
                      fillColor: const Color(0x1FFFFFFF),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: BorderSide.none),
                      focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(9), borderSide: const BorderSide(color: kTvBrandBright, width: 1.5)),
                    ),
                  ),
                ),
                if (groupTitle != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                    child: Text(groupTitle, style: const TextStyle(color: Color(0xFFC8CDD4), fontSize: 12.5, fontWeight: FontWeight.w600)),
                  ),
                Expanded(
                  child: q.isEmpty && !widget.showRecommend
                      ? const Center(child: Text('输入关键字即可实时匹配媒体库影片', style: TextStyle(color: VidColors.muted, fontSize: 13.5)))
                      : list.isEmpty
                          ? const Center(child: Text('没有找到匹配的影片', style: TextStyle(color: VidColors.muted, fontSize: 13.5)))
                          : ListView.builder(
                              padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                              itemCount: list.length,
                              itemBuilder: (context, i) {
                                final it = list[i];
                                final poster = (it.poster ?? '').isNotEmpty ? it.poster! : (it.backdrop ?? '');
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: TvFocusable(
                                    onTap: () => widget.onOpen(it),
                                    builder: (context, focused) => AnimatedContainer(
                                      duration: const Duration(milliseconds: 130),
                                      height: 60,
                                      padding: const EdgeInsets.all(7),
                                      decoration: BoxDecoration(
                                        color: focused ? const Color(0xFF585858) : const Color(0xFF383A3E),
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(color: focused ? Colors.white : Colors.transparent),
                                      ),
                                      child: Row(
                                        children: [
                                          ClipRRect(
                                            borderRadius: BorderRadius.circular(5),
                                            child: SizedBox(
                                              width: 72, height: 44,
                                              child: poster.isNotEmpty
                                                  ? Image.network(poster, fit: BoxFit.cover, cacheWidth: 160, errorBuilder: (_, __, ___) => const ColoredBox(color: Color(0xFF26282C)))
                                                  : const ColoredBox(color: Color(0xFF26282C)),
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              mainAxisAlignment: MainAxisAlignment.center,
                                              children: [
                                                Text(it.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                                                    style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600)),
                                                const SizedBox(height: 3),
                                                Text([
                                                  if (it.year != null) '${it.year}',
                                                  it.kind == 'episode' ? '剧集' : '电影',
                                                  if (it.rating != null && it.rating! > 0) '★ ${it.rating!.toStringAsFixed(1)}',
                                                ].join(' · '), style: const TextStyle(color: Color(0xB0FFFFFF), fontSize: 11.5)),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                ),
              ],
            ),
          ),
      ),
    );
  }
}
