// VidNest Android TV：10 尺大屏界面，遥控器焦点导航 + 聚焦海报电影感背景
import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show OrderedTraversalPolicy, StatefulElement, TraversalRequestFocusCallback;
import 'package:material_ui/material_ui.dart';
import 'package:vidnest_core/vidnest_core.dart';

part 'tv_tabs.dart';
part 'tv_settings.dart';
part 'tv_dialogs.dart';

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
  // 配合 cacheWidth 降采样：64MB 内存即可缓存约 10 张 720p 大图 + 75 张缩略海报，老旧 1-2GB 内存电视盒与 libmpv 共存也不会 OOM
  PaintingBinding.instance.imageCache
    ..maximumSize = 220
    ..maximumSizeBytes = 64 << 20;
  final storage = await openAppStorage();
  // 不再启动 1.5s 后抢占主线程预热 libmpv（避免刚进首页或立刻退出时卡死）；首次打开播放器时由 VidPlayerController.open 按需初始化
  runApp(VidNestTvApp(state: VidNestAppState(storage: storage, isTv: true)));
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

const _smoothCurve = Cubic(0.22, 1.0, 0.36, 1.0);

/// 是否启用「Cuvee 灵动」主题（由偏好设置 theme == 'cuvee' 同步驱动）
bool _tvCuveeTheme = false;

Color get _tvBg => _tvCuveeTheme ? VidColors.cuveeBg : kTvPageBg;
Color get _tvCardBg => _tvCuveeTheme ? VidColors.cuveeCard : const Color(0xFF151A22);
Color get _tvAccentBright => _tvCuveeTheme ? VidColors.cuveeAccentBright : kTvBrandBright;
Color get _tvPillBg => _tvCuveeTheme ? const Color(0xFF2364AA) : kTvPill;
Color get _tvPillFocusBg => _tvCuveeTheme ? const Color(0xFF3B8BE8) : kTvPillFocus;

/// TV 端焦点光环：Cuvee 主题使用纯净冰蓝+柔白双层光环；经典主题使用翡翠绿外光晕
List<BoxShadow> tvFocusGlow({bool strong = false}) => _tvCuveeTheme
    ? [
        BoxShadow(
          color: VidColors.cuveeAccent.withValues(alpha: strong ? 0.58 : 0.46),
          blurRadius: strong ? 24 : 17,
          spreadRadius: strong ? 1.4 : 0.8,
        ),
        BoxShadow(
          color: VidColors.cuveeAccentBright.withValues(alpha: strong ? 0.36 : 0.26),
          blurRadius: strong ? 12 : 8,
        ),
        BoxShadow(
          color: Colors.white.withValues(alpha: strong ? 0.50 : 0.38),
          blurRadius: 5,
        ),
      ]
    : [
        BoxShadow(
          color: kTvBrandBright.withValues(alpha: strong ? 0.56 : 0.46),
          blurRadius: strong ? 18 : 14,
          spreadRadius: strong ? 1.0 : 0.5,
        ),
        BoxShadow(
          color: Colors.white.withValues(alpha: strong ? 0.30 : 0.22),
          blurRadius: 6,
        ),
      ];

/// 顺滑纵向焦点跟随：焦点行平滑滑入视口中上舒适区（约 42% 位置），Hero 自动回顶，
/// 消除以往触碰底边才突然大步跳动造成的顿挫感。
void _smoothVerticalReveal(BuildContext ctx, {double Function()? topInset, double bottomInset = 72}) {
  final st = _verticalScrollableOf(ctx);
  final itemRO = ctx.findRenderObject();
  final vpRO = st?.context.findRenderObject();
  if (st == null || itemRO is! RenderBox || vpRO is! RenderBox) return;
  if (!itemRO.attached || !vpRO.attached || !itemRO.hasSize || !vpRO.hasSize || vpRO.size.height <= 0) return;

  final pos = st.position;
  final vpTop = vpRO.localToGlobal(Offset.zero).dy;
  final vpHeight = vpRO.size.height;
  final itemTop = itemRO.localToGlobal(Offset.zero).dy;
  final itemHeight = itemRO.size.height;

  // 大 Hero 区域聚焦时平滑滚回顶部，让完整海报与顶栏自然呈现
  if (itemHeight >= 280) {
    if (pos.pixels > 1.5) {
      pos.animateTo(0.0, duration: const Duration(milliseconds: 340), curve: _smoothCurve);
    }
    return;
  }

  final topMargin = topInset?.call() ?? 48.0;
  final usableHeight = (vpHeight - topMargin - bottomInset).clamp(120.0, vpHeight);
  // 期望焦点项停在舒适中上区，同时保证上下两行都有预告可见
  final desiredTop = vpTop + topMargin + ((usableHeight - itemHeight).clamp(0.0, usableHeight) * 0.42);
  final delta = itemTop - desiredTop;
  // 已在舒适区附近（±24dp 内）且未越界时不做多余微调
  final vpBottom = vpTop + vpHeight;
  final itemBottom = itemTop + itemHeight;
  final outOfBounds = itemTop < vpTop + topMargin || itemBottom > vpBottom - bottomInset;
  if (!outOfBounds && delta.abs() < 24.0) return;

  final target = (pos.pixels + delta).clamp(pos.minScrollExtent, pos.maxScrollExtent).toDouble();
  final travel = (target - pos.pixels).abs();
  if (travel > 1.5) {
    final ms = (240 + (travel * 0.28)).round().clamp(240, 380);
    pos.animateTo(target, duration: Duration(milliseconds: ms), curve: _smoothCurve);
  }
}

/// 横向海报行聚焦时的平滑跟随：预留左右舒适边距，消除切卡跳动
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
  if (itemLeft < vpLeft + 24) {
    target = pos.pixels - (vpLeft + 24 - itemLeft);
  } else if (itemRight > vpRight - 24) {
    target = pos.pixels + (itemRight - (vpRight - 24));
  }
  if (target == null) return;
  final clamped = target.clamp(pos.minScrollExtent, pos.maxScrollExtent).toDouble();
  final travel = (clamped - pos.pixels).abs();
  if (travel > 1.5) {
    final ms = (220 + (travel * 0.25)).round().clamp(220, 340);
    pos.animateTo(clamped, duration: Duration(milliseconds: ms), curve: _smoothCurve);
  }
}

/// 自定义焦点遍历回调：替代 Flutter 默认 `Duration.zero` 瞬时 ensureVisible，
/// 焦点移动后统一以缓动曲线平滑滚动到舒适可视区域，消除方向键一顿一顿的跳变。
TraversalRequestFocusCallback _makeSmoothFocusRequest({
  double Function()? topInset,
  double bottomInset = 72,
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

/// 详情页/二级页转场：Cuvee 主题使用缩放+淡入，经典主题使用简洁淡入
Route<T> _fade<T>(Widget page) => PageRouteBuilder<T>(
      transitionDuration: Duration(milliseconds: _tvCuveeTheme ? 280 : 260),
      reverseTransitionDuration: Duration(milliseconds: _tvCuveeTheme ? 210 : 180),
      pageBuilder: (_, __, ___) => page,
      transitionsBuilder: (_, anim, __, child) {
        if (!_tvCuveeTheme) {
          return FadeTransition(opacity: CurvedAnimation(parent: anim, curve: Curves.easeOut), child: child);
        }
        final curved = CurvedAnimation(parent: anim, curve: _smoothCurve, reverseCurve: Curves.easeInCubic);
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.955, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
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
  late ThemeData _tvTheme;
  bool _ready = false;
  bool _isCuvee = false;

  ThemeData _makeTvTheme(bool cuvee) {
    final base = buildVidTheme(Brightness.dark, cuvee: cuvee);
    if (cuvee) return base;
    return base.copyWith(
      scaffoldBackgroundColor: kTvPageBg,
      colorScheme: base.colorScheme.copyWith(
        primary: kTvBrand,
        secondary: kTvBrandBright,
        onPrimary: Colors.white,
        surface: kTvPageBg,
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _isCuvee = widget.state.cfg.preferences.theme == 'cuvee';
    _tvCuveeTheme = _isCuvee;
    _tvTheme = _makeTvTheme(_isCuvee);
    _ready = widget.state.ready;
    widget.state.addListener(_onStateCheck);
    widget.state.init();
  }

  void _onStateCheck() {
    final nextReady = widget.state.ready;
    final nextCuvee = widget.state.cfg.preferences.theme == 'cuvee';
    if ((nextReady && !_ready) || nextCuvee != _isCuvee) {
      _ready = nextReady;
      if (nextCuvee != _isCuvee) {
        _isCuvee = nextCuvee;
        _tvCuveeTheme = nextCuvee;
        _tvTheme = _makeTvTheme(nextCuvee);
      }
      if (mounted) setState(() {});
    }
  }

  @override
  void dispose() {
    widget.state.removeListener(_onStateCheck);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 仅在 ready 或 theme 切换时重建 MaterialApp 与 ThemeData
    return MaterialApp(
      title: 'VidRidge TV',
      debugShowCheckedModeBanner: false,
      theme: _tvTheme,
      builder: (context, child) => VinUpdateLayer(
        controller: widget.state.updater,
        child: child ?? const SizedBox.shrink(),
      ),
      home: VidLaunchShell(
        ready: _ready,
        builder: (_) => TvShell(state: widget.state),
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
  late final OrderedTraversalPolicy _traversalPolicy;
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
    _traversalPolicy = OrderedTraversalPolicy(
      requestFocusCallback: _makeSmoothFocusRequest(
        topInset: () => _tab == 0 ? 56.0 : 32.0,
      ),
    );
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

  bool get _updateBlocking => state.updater.promptVisible || state.updater.tvActionModalVisible;

  /// 兜底防止焦点掉回整屏 FocusScopeNode（例如聚焦项被懒加载卸载）：自动拉回该作用域内首个可用子控件
  void _onGlobalFocusGuard() {
    if (!mounted || _focusRedirectGuard || _tab == 4 || _exitDialogOpen || _updateBlocking) return;
    final pf = FocusManager.instance.primaryFocus;
    if (pf == null || (pf is FocusScopeNode && (identical(pf, _contentScope) || identical(pf, _topBarScope)))) {
      final targetScope = identical(pf, _topBarScope) ? _topBarScope : _contentScope;
      _focusRedirectGuard = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _focusRedirectGuard = false;
        if (!mounted || _tab == 4 || _exitDialogOpen || _updateBlocking) return;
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

  /// 首页内容区按「视觉行」严格逐行上下移动：
  /// 解决 Flutter 默认斜向几何遍历从 Hero 跳到右上「查看全部」再跨过「继续观看」直落到「媒体库」最右侧卡片的问题，
  /// 并统一触发平滑滚动动画。
  KeyEventResult _stepContentVerticalRow(FocusNode current, RenderBox currentBox, bool isDown) {
    final leaves = <FocusNode>[];
    _collectLeafFocus(_contentScope, leaves);
    if (leaves.isEmpty) return KeyEventResult.ignored;

    final entries = <({FocusNode node, double top, double bottom, double left, double right, double cx, double cy, double w, double h})>[];
    for (final leaf in leaves) {
      final ro = leaf.context?.findRenderObject();
      if (ro is! RenderBox || !ro.attached || !ro.hasSize || ro.size.isEmpty) continue;
      final tl = ro.localToGlobal(Offset.zero);
      entries.add((
        node: leaf,
        top: tl.dy,
        bottom: tl.dy + ro.size.height,
        left: tl.dx,
        right: tl.dx + ro.size.width,
        cx: tl.dx + ro.size.width / 2,
        cy: tl.dy + ro.size.height / 2,
        w: ro.size.width,
        h: ro.size.height,
      ));
    }
    if (entries.isEmpty) return KeyEventResult.ignored;

    // 按垂直位置分组为视觉行：纵向区间重叠 >= 10dp 归为同一行
    entries.sort((a, b) => a.top.compareTo(b.top));
    final rows = <List<({FocusNode node, double top, double bottom, double left, double right, double cx, double cy, double w, double h})>>[];
    final rowTops = <double>[];
    final rowBottoms = <double>[];
    for (final item in entries) {
      var placed = false;
      for (var i = rows.length - 1; i >= 0; i--) {
        if (item.top < rowBottoms[i] - 10 && item.bottom > rowTops[i] + 10) {
          rows[i].add(item);
          if (item.top < rowTops[i]) rowTops[i] = item.top;
          if (item.bottom > rowBottoms[i]) rowBottoms[i] = item.bottom;
          placed = true;
          break;
        }
      }
      if (!placed) {
        rows.add([item]);
        rowTops.add(item.top);
        rowBottoms.add(item.bottom);
      }
    }

    var curRow = -1;
    for (var i = 0; i < rows.length; i++) {
      if (rows[i].any((e) => identical(e.node, current))) {
        curRow = i;
        break;
      }
    }
    if (curRow < 0) return KeyEventResult.ignored;

    final nextRowIdx = isDown ? curRow + 1 : curRow - 1;
    if (nextRowIdx < 0 || nextRowIdx >= rows.length) {
      // 已到达当前已构建的末尾行：交回系统默认遍历以触发懒加载网格继续下滚
      return KeyEventResult.ignored;
    }

    final targetRow = rows[nextRowIdx];
    final screenW = MediaQuery.sizeOf(context).width;
    final visible = targetRow.where((e) => e.right > 16 && e.left < screenW - 16).toList();
    final pool = visible.isNotEmpty ? visible : targetRow;
    pool.sort((a, b) => a.left.compareTo(b.left));

    final curTl = currentBox.localToGlobal(Offset.zero);
    final curW = currentBox.size.width;
    final curCx = curTl.dx + curW / 2;
    // 从全幅 Hero 或单元素窄行（例如仅 1 张卡的继续观看/标题操作键）切到下一行时，优先落到新行最左可视卡片，不跳到最右端
    final preferFirst = curW > screenW * 0.5 || rows[curRow].length == 1;
    final chosen = preferFirst
        ? pool.first
        : (pool..sort((a, b) => (a.cx - curCx).abs().compareTo((b.cx - curCx).abs()))).first;

    chosen.node.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = chosen.node.context;
      if (ctx == null || !ctx.mounted || !chosen.node.hasFocus) return;
      _smoothVerticalReveal(ctx, topInset: () => _tab == 0 ? 56.0 : 32.0);
    });
    return KeyEventResult.handled;
  }

  KeyEventResult _onContentKey(KeyEvent e) {
    if (e is! KeyDownEvent || _tab == 4) return KeyEventResult.ignored;
    final isUp = e.logicalKey == LogicalKeyboardKey.arrowUp;
    final isDown = e.logicalKey == LogicalKeyboardKey.arrowDown;
    if (!isUp && !isDown) return KeyEventResult.ignored;

    final node = FocusManager.instance.primaryFocus;
    final ctx = node?.context;
    final ro = ctx?.findRenderObject();
    if (node == null || ro is! RenderBox || !ro.hasSize) return KeyEventResult.ignored;

    if (isUp) {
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
        scroll.position.animateTo(0, duration: const Duration(milliseconds: 320), curve: _smoothCurve);
        return KeyEventResult.handled;
      }
    }

    if (_tab == 0) {
      return _stepContentVerticalRow(node, ro, isDown);
    }
    return KeyEventResult.ignored;
  }

  void _handleSystemBack() {
    // 若更新浮层刚刚消费过同一按下的物理返回键，跳过本次 popRoute 防止连退两层
    if (DateTime.now().millisecondsSinceEpoch - state.updater.lastBackConsumedMs < 320) return;
    // 更新确认弹窗或 TV 继续安装/重试卡片打开时，物理返回键等同「取消/稍后」：只关闭更新层，不切页也不弹退出确认
    if (_updateBlocking) {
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
      await state.saveNow().timeout(const Duration(milliseconds: 400), onTimeout: () {});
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
        child: IgnorePointer(
          child: Material(
            type: MaterialType.transparency,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 13),
                decoration: BoxDecoration(
                  color: _tvCuveeTheme ? const Color(0xEB131C2B) : const Color(0xE61C222D),
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: _tvCuveeTheme ? VidColors.cuveeAccent.withValues(alpha: 0.35) : Colors.white.withValues(alpha: 0.1)),
                ),
                child: Text(msg, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600, decoration: TextDecoration.none)),
              ),
            ),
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
      builder: (context, _) {
        _tvCuveeTheme = state.cfg.preferences.theme == 'cuvee';
        final currentTabWidget = switch (bodyTab) {
          0 => _TvHomeTab(state: state, onOpenDetail: _openDetail, onAddServer: _openAddServer, onAddStorage: _openAddStorage, onAmbient: _setAmbient, ambientBase: _ambientBase, favOnly: _homeFav, sourceFilter: _sourceFilter),
          1 => _TvSourcesTab(state: state, onAdd: _openAddStorage, onToast: _toast),
          2 => _TvServersTab(state: state, onAdd: _openAddServer, onEdit: (ms) => _openAddServer(existing: ms), onToast: _toast),
          3 => _TvDiscoverTab(state: state, onOpenDetail: _openDetail, onAmbient: _setAmbient),
          _ => const SizedBox.shrink(),
        };
        return FocusTraversalGroup(
        policy: _traversalPolicy,
        child: PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, result) {
            if (didPop) return;
            _handleSystemBack();
          },
          child: Scaffold(
          backgroundColor: bodyTab == 0 ? _tvBg : (_tvCuveeTheme ? VidColors.cuveeBg : Colors.black),
          body: Stack(
            fit: StackFit.expand,
            children: [
              // 媒体库底色跟随当前海报取色 base；Cuvee 主题统一深海蓝底，经典主题非媒体库页为纯黑底
              Positioned.fill(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 700),
                  curve: Curves.easeOut,
                  color: bodyTab == 0 ? (_ambientBase ?? _tvBg) : (_tvCuveeTheme ? VidColors.cuveeBg : Colors.black),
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
                              // Cuvee 主题下启用标签页平滑淡入微缩过渡（低内存模式缩短时长）；经典主题直接切换
                              child: _tvCuveeTheme
                                  ? AnimatedSwitcher(
                                      duration: Duration(milliseconds: state.cfg.preferences.lowMemoryMode ? 120 : 240),
                                      switchInCurve: _smoothCurve,
                                      switchOutCurve: Curves.easeIn,
                                      transitionBuilder: (child, anim) => FadeTransition(
                                        opacity: anim,
                                        child: state.cfg.preferences.lowMemoryMode
                                            ? child
                                            : ScaleTransition(scale: Tween<double>(begin: 0.985, end: 1.0).animate(anim), child: child),
                                      ),
                                      child: KeyedSubtree(
                                        key: ValueKey('tv-tab-$bodyTab-${bodyTab == 0 ? _homeFav : ''}'),
                                        child: currentTabWidget,
                                      ),
                                    )
                                  : currentTabWidget,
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
      );
      },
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

    // Windows .tv-icon 同步：默认纯图标透明底，聚焦时平滑展开「图标 + 文字」胶囊并附带亮白边框与光圈；Cuvee 为深蓝玻璃胶囊
    Widget iconBtn(IconData icon, String label, VoidCallback onTap, {bool active = false}) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: TvFocusable(
          onTap: onTap,
          builder: (context, focused) => AnimatedScale(
            scale: focused ? (_tvCuveeTheme ? 1.08 : 1.07) : 1.0,
            duration: const Duration(milliseconds: 200),
            curve: _smoothCurve,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: easeTb,
              height: 36,
              padding: EdgeInsets.symmetric(horizontal: focused ? 12 : 8),
              transform: Matrix4.translationValues(0, focused ? (_tvCuveeTheme ? -2.0 : -1.5) : 0, 0),
              transformAlignment: Alignment.center,
              decoration: BoxDecoration(
                color: active
                    ? (focused ? _tvPillFocusBg : _tvPillBg)
                    : (focused ? (_tvCuveeTheme ? const Color(0x40264266) : const Color(0x36FFFFFF)) : (_tvCuveeTheme ? const Color(0x1C1B283C) : Colors.transparent)),
                borderRadius: BorderRadius.circular(_tvCuveeTheme ? 99 : 10),
                border: Border.all(
                  color: focused ? Colors.white : (_tvCuveeTheme ? Colors.white.withValues(alpha: 0.12) : Colors.transparent),
                  width: focused ? 2.0 : 1.0,
                ),
                boxShadow: focused ? tvFocusGlow() : null,
              ),
              child: AnimatedSize(
                duration: const Duration(milliseconds: 240),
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

    // Windows .tv-qbtn 同步：「设置」常显 图标+文字，透明底；Cuvee 为深蓝玻璃胶囊
    Widget quickBtn(IconData icon, String label, VoidCallback onTap, {bool active = false}) {
      return TvFocusable(
        onTap: onTap,
        builder: (context, focused) => AnimatedScale(
          scale: focused ? (_tvCuveeTheme ? 1.07 : 1.06) : 1.0,
          duration: const Duration(milliseconds: 200),
          curve: _smoothCurve,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: easeTb,
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            transform: Matrix4.translationValues(0, focused ? (_tvCuveeTheme ? -2.0 : -1.5) : 0, 0),
            transformAlignment: Alignment.center,
            decoration: BoxDecoration(
              color: active
                  ? (focused ? _tvPillFocusBg : _tvPillBg)
                  : (focused ? (_tvCuveeTheme ? const Color(0x40264266) : const Color(0x36FFFFFF)) : (_tvCuveeTheme ? const Color(0x201B283C) : Colors.transparent)),
              borderRadius: BorderRadius.circular(_tvCuveeTheme ? 99 : 9),
              border: Border.all(
                color: focused ? Colors.white : (_tvCuveeTheme ? Colors.white.withValues(alpha: 0.14) : Colors.transparent),
                width: focused ? 2.0 : 1.0,
              ),
              boxShadow: focused ? tvFocusGlow() : null,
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
        ),
      );
    }

    // Windows .tv-tab 同步：Cuvee 主题采用全圆角玻璃胶囊 + 冰蓝激活态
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
          builder: (context, focused) => AnimatedScale(
            scale: focused ? (_tvCuveeTheme ? 1.07 : 1.06) : 1.0,
            duration: const Duration(milliseconds: 200),
            curve: _smoothCurve,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: easeTb,
              height: 32,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              transform: Matrix4.translationValues(0, focused ? (_tvCuveeTheme ? -2.0 : -1.5) : 0, 0),
              transformAlignment: Alignment.center,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: active
                    ? (focused ? _tvPillFocusBg : _tvPillBg)
                    : (focused ? (_tvCuveeTheme ? const Color(0x40264266) : const Color(0x36FFFFFF)) : (_tvCuveeTheme ? const Color(0x1A1B283C) : Colors.transparent)),
                borderRadius: BorderRadius.circular(_tvCuveeTheme ? 99 : 8),
                border: Border.all(
                  color: focused ? Colors.white : (_tvCuveeTheme && active ? VidColors.cuveeAccentBright.withValues(alpha: 0.45) : Colors.transparent),
                  width: focused ? 2.0 : 1.0,
                ),
                boxShadow: focused ? tvFocusGlow(strong: active) : null,
              ),
              child: Text(label,
                  style: TextStyle(
                      color: active || focused ? Colors.white : const Color(0xC2FFFFFF),
                      fontSize: 15,
                      fontWeight: active || focused ? FontWeight.w700 : FontWeight.w600,
                      height: 1.1)),
            ),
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
          builder: (context, focused) => AnimatedScale(
            scale: focused ? 1.05 : 1.0,
            duration: const Duration(milliseconds: 200),
            curve: _smoothCurve,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: easeTb,
              height: 34,
              constraints: const BoxConstraints(maxWidth: 224),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              transform: Matrix4.translationValues(0, focused ? (_tvCuveeTheme ? -2.0 : -1.5) : 0, 0),
              transformAlignment: Alignment.center,
              decoration: BoxDecoration(
                color: focused ? (_tvCuveeTheme ? const Color(0x40264266) : const Color(0x36FFFFFF)) : (_tvCuveeTheme ? const Color(0x281B283C) : const Color(0x17FFFFFF)),
                borderRadius: BorderRadius.circular(_tvCuveeTheme ? 99 : 10),
                border: Border.all(color: focused ? Colors.white : Colors.white.withValues(alpha: _tvCuveeTheme ? 0.14 : 0.08), width: focused ? 2.0 : 1.0),
                boxShadow: focused ? tvFocusGlow() : null,
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.swap_vert_rounded, size: 18, color: _tvAccentBright),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(sourceName, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600, height: 1.1)),
                ),
                ...() {
                  ServerRefreshStatus? st;
                  if (_sourceFilter != null && _sourceFilter!.startsWith('server:')) {
                    st = state.serverRefreshMap[_sourceFilter!];
                  } else {
                    for (final v in state.serverRefreshMap.values) {
                      if (v.status == 'loading') {
                        st = v;
                        break;
                      }
                    }
                  }
                  if (st == null || st.status != 'loading') return const <Widget>[];
                  return <Widget>[
                    const SizedBox(width: 8),
                    SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 2, color: _tvAccentBright)),
                    const SizedBox(width: 5),
                    Text('${st.progress}%', style: TextStyle(color: _tvAccentBright, fontSize: 12, fontWeight: FontWeight.w700)),
                  ];
                }(),
              ]),
            ),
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
            errorBuilder: (_, __, ___) => Icon(Icons.play_arrow_rounded, color: _tvAccentBright, size: 26)),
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

    // Windows .tv-subtab 同步：「首页」激活为纯白粗体无底色，「收藏」激活为胶囊；聚焦软半透明胶囊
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
                    return AnimatedScale(
                      scale: focused ? 1.06 : 1.0,
                      duration: const Duration(milliseconds: 200),
                      curve: _smoothCurve,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        curve: easeTb,
                        height: 28,
                        margin: const EdgeInsets.only(right: 6),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: greenActive
                              ? (focused ? _tvPillFocusBg : _tvPillBg)
                              : (focused ? (_tvCuveeTheme ? const Color(0x40264266) : const Color(0x36FFFFFF)) : Colors.transparent),
                          borderRadius: BorderRadius.circular(_tvCuveeTheme ? 99 : 8),
                          border: Border.all(color: focused ? Colors.white : Colors.transparent, width: focused ? 1.8 : 1.0),
                          boxShadow: focused ? tvFocusGlow(strong: greenActive) : null,
                        ),
                        child: Text(label,
                            style: TextStyle(
                                color: active || focused ? Colors.white : const Color(0xB8FFFFFF),
                                fontSize: 14,
                                fontWeight: active || focused ? FontWeight.w700 : FontWeight.w500,
                                height: 1.1)),
                      ),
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
