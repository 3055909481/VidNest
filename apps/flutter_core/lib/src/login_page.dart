// 登录 / 注册 / 扫码配对页（可选）：不登录也能使用全部本地功能；登录后开启跨设备同步
// TV 端分为「扫码配对 / 局域网发现 / 指定IP端口」三个独立标签，各标签只放该方式需要的控件，不混在一起。
import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart' show KeyDownEvent, KeyEvent, KeyEventResult, LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'api.dart';
import 'app_state.dart';
import 'lan_discovery.dart';
import 'theme.dart';
import 'widgets.dart';

class LoginPage extends StatefulWidget {
  final VidNestAppState state;
  final VoidCallback? onSkip;
  final Future<List<LanServer>> Function()? discoveryFn;
  final Future<void> Function()? keyboardShower;
  final bool autoPreparePairOnEntry;
  const LoginPage({
    super.key,
    required this.state,
    this.onSkip,
    this.discoveryFn,
    this.keyboardShower,
    this.autoPreparePairOnEntry = true,
  });

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  late final TextEditingController _server;
  final _username = TextEditingController();
  final _password = TextEditingController();

  // 显式遥控器焦点节点（TV 上下方向键由统一有序列表 _tvFocusOrder 驱动，不依赖几何猜测）
  final FocusNode _primaryNode = FocusNode(debugLabel: 'login-primary');
  final FocusNode _pairRegenNode = FocusNode(debugLabel: 'pair-regen');
  final FocusNode _closeNode = FocusNode(debugLabel: 'login-close');
  final FocusNode _serverNode = FocusNode(debugLabel: 'login-server');
  final FocusNode _testNode = FocusNode(debugLabel: 'login-test');
  final FocusNode _discoverNode = FocusNode(debugLabel: 'login-discover');
  final FocusNode _segGroupNode = FocusNode(debugLabel: 'login-seg');
  final FocusNode _pairCancelNode = FocusNode(debugLabel: 'pair-cancel');
  final FocusNode _skipNode = FocusNode(debugLabel: 'login-skip');
  final FocusNode _userNode = FocusNode(debugLabel: 'login-username');
  final FocusNode _passNode = FocusNode(debugLabel: 'login-password');
  final FocusNode _accountSwitchNode = FocusNode(debugLabel: 'login-switch');
  final FocusNode _accountEntryNode = FocusNode(debugLabel: 'login-account-entry');
  final FocusNode _goLanNode = FocusNode(debugLabel: 'login-go-lan');
  final FocusNode _goIpNode = FocusNode(debugLabel: 'login-go-ip');
  final Map<String, FocusNode> _lanRowNodes = {};

  // TV 一级标签：pair 扫码配对 | lan 局域网发现 | ip 指定IP端口 | account 账号密码子页（不出现在顶部标签里）
  String _tvTab = 'pair';
  String _tvReturnTab = 'pair';
  bool _accountIsRegister = false;

  late String _mode; // 非 TV 端使用：login | register | pair
  bool _busy = false;
  bool _testing = false;
  String? _error;
  String? _ok;

  // 扫码配对
  DeviceCodeChallenge? _challenge;
  String? _pairError;
  String? _pairStatus;
  String? _lanNote;
  bool _starting = false;
  bool _polling = false;
  bool _autoSearching = false;
  int _pairRemaining = 0;
  Timer? _pollTimer;
  Timer? _countTimer;

  // 局域网发现
  bool _discovering = false;
  List<LanServer> _lanServers = const [];

  @override
  void initState() {
    super.initState();
    _mode = widget.state.isTv ? 'pair' : 'login';
    final configured = widget.state.storage.serverUrl;
    _server = TextEditingController(text: configured.isNotEmpty ? configured : widget.state.serverBase);
    if (widget.state.isTv && widget.autoPreparePairOnEntry) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_autoPreparePair());
      });
    }
  }

  @override
  void dispose() {
    _stopPairTimers();
    _server.dispose();
    _username.dispose();
    _password.dispose();
    _primaryNode.dispose();
    _pairRegenNode.dispose();
    _closeNode.dispose();
    _serverNode.dispose();
    _testNode.dispose();
    _discoverNode.dispose();
    _segGroupNode.dispose();
    _pairCancelNode.dispose();
    _skipNode.dispose();
    _userNode.dispose();
    _passNode.dispose();
    _accountSwitchNode.dispose();
    _accountEntryNode.dispose();
    _goLanNode.dispose();
    _goIpNode.dispose();
    for (final n in _lanRowNodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  FocusNode _lanRowNode(String url) => _lanRowNodes.putIfAbsent(url, () => FocusNode(debugLabel: 'lan-server:$url'));

  void _focusAfterFrame(FocusNode node) {
    if (!widget.state.isTv) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _focusSafe(node));
  }

  void _focusSafe(FocusNode node) {
    if (!mounted || node.context == null) return;
    node.requestFocus();
    Scrollable.ensureVisible(node.context!, alignment: 0.5, duration: const Duration(milliseconds: 200), curve: Curves.easeOutCubic);
  }

  /// 当前 TV 可见界面的有序焦点链（按从上到下视觉顺序），上下方向键严格按此移动
  List<FocusNode> get _tvFocusOrder {
    final list = <FocusNode>[_closeNode, _segGroupNode];
    switch (_tvTab) {
      case 'lan':
        list.add(_discoverNode);
        for (final s in _lanServers) {
          list.add(_lanRowNode(s.url));
        }
        break;
      case 'ip':
        list.addAll([_serverNode, _testNode, _primaryNode, _accountEntryNode]);
        break;
      case 'account':
        list.addAll([_userNode, _passNode, _primaryNode, _accountSwitchNode, _goIpNode]);
        break;
      case 'pair':
      default:
        if (_challenge != null) {
          list.addAll([_pairRegenNode, _pairCancelNode, _accountEntryNode]);
        } else {
          list.add(_primaryNode);
          if (_pairError != null) list.addAll([_goLanNode, _goIpNode]);
          list.add(_accountEntryNode);
        }
        break;
    }
    list.add(_skipNode);
    return list;
  }

  KeyEventResult _onTvOuterKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final cur = FocusManager.instance.primaryFocus;
    // 并排按钮的左右方向显式相邻切换，避免框架几何遍历在自定义行布局中丢焦点
    final right = e.logicalKey == LogicalKeyboardKey.arrowRight;
    final left = e.logicalKey == LogicalKeyboardKey.arrowLeft;
    if (right || left) {
      if (cur != null && (cur.ancestors.contains(_segGroupNode) || identical(cur, _segGroupNode))) {
        return KeyEventResult.ignored;
      }
      if (_tvTab == 'pair' && _challenge != null) {
        if ((cur != null && (identical(cur, _pairRegenNode) || cur.ancestors.contains(_pairRegenNode))) && right) {
          _focusSafe(_pairCancelNode);
          return KeyEventResult.handled;
        }
        if ((cur != null && (identical(cur, _pairCancelNode) || cur.ancestors.contains(_pairCancelNode))) && left) {
          _focusSafe(_pairRegenNode);
          return KeyEventResult.handled;
        }
      } else if (_tvTab == 'pair' && _pairError != null) {
        if (identical(cur, _goLanNode) && right) {
          _focusSafe(_goIpNode);
          return KeyEventResult.handled;
        }
        if (identical(cur, _goIpNode) && left) {
          _focusSafe(_goLanNode);
          return KeyEventResult.handled;
        }
      } else if (_tvTab == 'account') {
        if (identical(cur, _accountSwitchNode) && right) {
          _focusSafe(_goIpNode);
          return KeyEventResult.handled;
        }
        if (identical(cur, _goIpNode) && left) {
          _focusSafe(_accountSwitchNode);
          return KeyEventResult.handled;
        }
      }
      return KeyEventResult.ignored;
    }
    final up = e.logicalKey == LogicalKeyboardKey.arrowUp;
    final down = e.logicalKey == LogicalKeyboardKey.arrowDown;
    if (!up && !down) return KeyEventResult.ignored;
    final order = _tvFocusOrder.where((n) => n.context != null).toList();
    if (order.isEmpty) return KeyEventResult.ignored;
    var idx = -1;
    for (var i = 0; i < order.length; i++) {
      final n = order[i];
      if (identical(cur, n) || (cur != null && cur.ancestors.contains(n))) {
        idx = i;
        break;
      }
    }
    final target = idx < 0 ? 0 : (up ? (idx - 1).clamp(0, order.length - 1) : (idx + 1).clamp(0, order.length - 1));
    _focusSafe(order[target]);
    return KeyEventResult.handled;
  }

  List<VinSegmentedOption<String>> get _tvSegOptions => const [
        VinSegmentedOption('pair', '扫码配对'),
        VinSegmentedOption('lan', '局域网发现'),
        VinSegmentedOption('ip', '指定IP端口'),
      ];

  String get _tvSegmentValue => _tvTab == 'account' ? _tvReturnTab : _tvTab;

  void _cycleTvTab(int delta) {
    final opts = _tvSegOptions;
    final idx = opts.indexWhere((o) => o.value == _tvSegmentValue);
    final next = (((idx < 0 ? 0 : idx) + delta) % opts.length + opts.length) % opts.length;
    _switchTvTab(opts[next].value);
  }

  KeyEventResult _onTvSegGroupKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    if (e.logicalKey == LogicalKeyboardKey.arrowLeft) {
      _cycleTvTab(-1);
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.arrowRight) {
      _cycleTvTab(1);
      return KeyEventResult.handled;
    }
    if (FocusManager.instance.primaryFocus == node &&
        (e.logicalKey == LogicalKeyboardKey.select || e.logicalKey == LogicalKeyboardKey.enter || e.logicalKey == LogicalKeyboardKey.gameButtonA)) {
      _cycleTvTab(1);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _switchTvTab(String tab) {
    if (tab != _tvTab) {
      _stopPairTimers();
      setState(() {
        _tvTab = tab;
        if (tab != 'account') _tvReturnTab = tab;
        _error = null;
        _ok = null;
        _pairError = null;
        _pairStatus = null;
        _challenge = null;
        _pairRemaining = 0;
        if (tab != 'lan') _lanServers = const [];
      });
    }
    _segGroupNode.requestFocus();
    if (tab == 'pair') {
      unawaited(_autoPreparePair());
    } else if (tab == 'lan') {
      unawaited(_startDiscovery());
    }
  }

  void _openAccount() {
    setState(() {
      _tvReturnTab = _tvTab == 'account' ? _tvReturnTab : _tvTab;
      _tvTab = 'account';
      _error = null;
      _ok = null;
    });
    _focusAfterFrame(_userNode);
  }

  void _stopPairTimers() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _countTimer?.cancel();
    _countTimer = null;
  }

  String _friendly(Object e) {
    var s = '$e';
    if (s.startsWith('Exception: ')) s = s.substring('Exception: '.length);
    return s;
  }

  String _friendlyPairError(Object e) {
    final msg = _friendly(e);
    if (msg.contains('expired_token')) return '二维码已过期，请重新生成';
    if (msg.contains('access_denied')) return '手机端已拒绝此次配对，请重新生成二维码';
    if (msg.contains('timeout') || msg.contains('TimeoutException')) return '连接服务端超时，请检查地址与局域网连接';
    if (msg.contains('Failed host lookup') || msg.contains('Connection')) return '无法连接服务端，请检查地址与端口';
    return msg.length > 120 ? '${msg.substring(0, 120)}…' : msg;
  }

  String _devicePlatform() {
    if (widget.state.isTv) {
      return defaultTargetPlatform == TargetPlatform.android ? 'android-tv' : defaultTargetPlatform.name;
    }
    return defaultTargetPlatform.name;
  }

  String _deviceName() => widget.state.isTv ? '客厅电视' : 'VidNest 设备';

  String get _remainingText {
    final m = (_pairRemaining ~/ 60).toString().padLeft(2, '0');
    final s = (_pairRemaining % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Future<void> _test() async {
    final raw = _server.text.trim();
    if (raw.isEmpty) {
      setState(() => _error = '请先填写服务端地址');
      return;
    }
    setState(() {
      _testing = true;
      _error = null;
      _ok = null;
    });
    final res = await widget.state.testServerConnection(raw);
    if (!mounted) return;
    setState(() {
      _testing = false;
      if (res.ok) {
        _ok = '连接成功 · ${res.detail}';
      } else {
        _error = '连接失败：${res.detail}';
      }
    });
  }

  Future<void> _saveIpAndGoPair() async {
    final url = _server.text.trim();
    if (url.isEmpty) {
      setState(() => _error = '请填写服务端 IP / 域名与端口（如 192.168.1.10:8080）');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _ok = null;
    });
    try {
      await widget.state.setServerUrl(url);
      if (!mounted) return;
      setState(() {
        _tvTab = 'pair';
        _tvReturnTab = 'pair';
        _challenge = null;
        _pairError = null;
      });
      _focusAfterFrame(_primaryNode);
      await _startPairing();
    } catch (e) {
      if (mounted) setState(() => _error = _friendly(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit([bool? forceRegister]) async {
    final url = _server.text.trim();
    final isRegister = forceRegister ?? (!widget.state.isTv ? _mode == 'register' : _accountIsRegister);
    final user = _username.text.trim();
    if (url.isEmpty) {
      setState(() => _error = '请填写服务端地址（如 http://192.168.1.10:8080）');
      return;
    }
    if (user.isEmpty || _password.text.isEmpty) {
      setState(() => _error = '请填写用户名与密码');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _ok = null;
    });
    try {
      await widget.state.setServerUrl(url);
      if (isRegister) {
        await widget.state.register(user, _password.text);
      } else {
        await widget.state.login(user, _password.text);
      }
      if (!mounted) return;
      Navigator.of(context).maybePop(true);
    } catch (e) {
      if (mounted) {
        final msg = _friendly(e);
        setState(() => _error = msg.contains('409') ? '用户名已被占用' : (msg.contains('401') ? '用户名或密码错误' : msg));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ---------- 局域网发现 ----------
  Future<List<LanServer>> _runDiscovery() => (widget.discoveryFn ?? discoverLanServers)();

  Future<void> _startDiscovery() async {
    if (_discovering) return;
    setState(() {
      _discovering = true;
      _lanNote = '正在搜索局域网内的 VidNest 服务端…';
      _lanServers = const [];
    });
    var list = const <LanServer>[];
    try {
      // 外层再加硬超时与异常兜底：无论底层广播/网卡枚举是否异常，_discovering 都一定会在 7 秒内复位，绝不卡死界面
      list = await _runDiscovery().timeout(const Duration(seconds: 7), onTimeout: () => const <LanServer>[]);
    } catch (_) {
      list = const <LanServer>[];
    }
    if (!mounted) return;
    setState(() {
      _discovering = false;
      _lanServers = list;
      if (list.isEmpty) {
        _lanNote = '未发现局域网服务端（或搜索超时）：请确认电视与服务端在同一 Wi-Fi；也可以切到「指定IP端口」手动填写地址';
      } else {
        _lanNote = '发现 ${list.length} 台服务端，点选即可自动填入并生成配对二维码';
      }
    });
  }

  Future<void> _useLanServer(LanServer s) async {
    _server.text = s.url;
    setState(() {
      _lanNote = '已选择「${s.name}」· ${s.url}';
      _error = null;
      _ok = null;
      _pairError = null;
    });
    if (_mode == 'pair' || widget.state.isTv) {
      await widget.state.setServerUrl(s.url);
      if (!mounted) return;
      if (widget.state.isTv) {
        setState(() {
          _tvTab = 'pair';
          _tvReturnTab = 'pair';
          _lanServers = const [];
          _challenge = null;
        });
      }
      await _startPairing();
    }
  }

  /// 进入扫码配对标签时自动出码：已有有效非回环地址直接生成；默认本机回环地址先搜索局域网找到真实服务端再生成
  Future<void> _autoPreparePair() async {
    if (!mounted || _tvTab != 'pair' || _challenge != null || _starting) return;
    final current = _server.text.trim();
    if (current.isNotEmpty && !isLoopbackServerUrl(current)) {
      await _startPairing();
      return;
    }
    setState(() {
      _autoSearching = true;
      _pairError = null;
      _lanNote = '正在自动搜索同一 Wi-Fi 下的服务端…';
    });
    var list = const <LanServer>[];
    try {
      list = await _runDiscovery().timeout(const Duration(seconds: 7), onTimeout: () => const <LanServer>[]);
    } catch (_) {
      list = const <LanServer>[];
    }
    if (!mounted) return;
    if (_tvTab != 'pair') {
      if (_autoSearching) setState(() => _autoSearching = false);
      return;
    }
    setState(() => _autoSearching = false);
    if (list.isNotEmpty) {
      _server.text = list.first.url;
      setState(() => _lanNote = '已自动找到「${list.first.name}」（${list.first.url}）');
      await _startPairing();
    } else {
      setState(() {
        _lanNote = '未自动找到局域网服务端（或搜索超时）。可切换上方「局域网发现」重试，或切到「指定IP端口」手动输入地址';
      });
    }
  }

  // ---------- 扫码配对 ----------
  Future<void> _startPairing() async {
    var url = _server.text.trim();
    if (url.isEmpty) {
      setState(() => _pairError = '请先在「指定IP端口」或「局域网发现」中设置服务端地址');
      return;
    }
    // TV 回环地址保护：127.0.0.1 指向电视自己，手机扫码无法打开，先尝试搜索局域网
    if (widget.state.isTv && isLoopbackServerUrl(url)) {
      setState(() {
        _starting = true;
        _pairError = null;
        _pairStatus = '正在自动搜索局域网真实服务端…';
      });
      final list = await _runDiscovery();
      if (!mounted) return;
      if (list.isNotEmpty) {
        url = list.first.url;
        _server.text = url;
        await widget.state.setServerUrl(url);
        setState(() => _lanNote = '已自动填入服务端：$url');
      } else {
        setState(() {
          _starting = false;
          _pairStatus = null;
          _pairError = '尚未设置服务端地址：默认 127.0.0.1 指向电视本身，手机扫码打不开。请在上方选择「局域网发现」自动找服务器，或「指定IP端口」手动填写。';
        });
        _focusAfterFrame(_primaryNode);
        return;
      }
    }
    url = _server.text.trim();
    _stopPairTimers();
    setState(() {
      _starting = true;
      _pairError = null;
      _pairStatus = '正在生成配对码…';
      _challenge = null;
    });
    try {
      await widget.state.setServerUrl(url);
      final ch = await widget.state.api.requestDeviceCode(
        deviceName: _deviceName(),
        platform: _devicePlatform(),
        deviceId: widget.state.storage.deviceId,
      );
      if (!mounted) return;
      setState(() {
        _challenge = ch;
        _pairRemaining = ch.expiresIn;
        _pairStatus = '等待手机扫码确认…';
      });
      if (widget.state.isTv) _focusAfterFrame(_pairRegenNode);
      final interval = ch.interval < 1 ? 1 : ch.interval;
      _pollTimer = Timer.periodic(Duration(seconds: interval), (_) => _pollPair());
      _countTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        if (_pairRemaining <= 1) {
          _stopPairTimers();
          setState(() {
            _pairRemaining = 0;
            _challenge = null;
            _pairStatus = null;
            _pairError = '二维码已过期，请重新生成';
          });
          _focusAfterFrame(_primaryNode);
        } else {
          setState(() => _pairRemaining -= 1);
        }
      });
      unawaited(_pollPair());
    } catch (e) {
      if (mounted) {
        setState(() {
          _pairError = _friendlyPairError(e);
          _pairStatus = null;
        });
        _focusAfterFrame(_primaryNode);
      }
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _pollPair() async {
    final ch = _challenge;
    if (ch == null || _polling) return;
    _polling = true;
    try {
      final res = await widget.state.api.pollDeviceToken(ch.deviceCode);
      if (!mounted || _challenge?.deviceCode != ch.deviceCode) return;
      if (res == null) {
        setState(() => _pairStatus = '等待手机扫码确认…');
        return;
      }
      _stopPairTimers();
      setState(() => _pairStatus = '已授权，正在同步配置…');
      await widget.state.completeDeviceLogin(res, deviceName: _deviceName());
      if (!mounted) return;
      Navigator.of(context).maybePop(true);
    } on ApiException catch (e) {
      if (!mounted || _challenge?.deviceCode != ch.deviceCode) return;
      if (e.message.contains('authorization_pending')) return;
      _stopPairTimers();
      setState(() {
        _challenge = null;
        _pairStatus = null;
        _pairError = _friendlyPairError(e);
      });
      _focusAfterFrame(_primaryNode);
    } catch (_) {
      if (mounted && _challenge?.deviceCode == ch.deviceCode) {
        setState(() => _pairStatus = '网络波动，正在重试…');
      }
    } finally {
      _polling = false;
    }
  }

  void _cancelPairing() {
    _stopPairTimers();
    setState(() {
      _challenge = null;
      _pairError = null;
      _pairStatus = null;
      _pairRemaining = 0;
    });
    _focusAfterFrame(_primaryNode);
  }

  void _switchMode(String v) {
    if (_mode == v) return;
    _stopPairTimers();
    setState(() {
      _mode = v;
      _error = null;
      _ok = null;
      _pairError = null;
      _pairStatus = null;
      _challenge = null;
      _pairRemaining = 0;
    });
  }

  void _skip() {
    if (widget.onSkip != null) {
      widget.onSkip!.call();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  // ======================================================================
  // 构建 UI
  // ======================================================================
  @override
  Widget build(BuildContext context) => widget.state.isTv ? _buildTv(context) : _buildMobileOrWeb(context);

  Widget _topCloseRow(VidPalette p, {FocusNode? focusNode}) {
    return SizedBox(
      height: 42,
      child: Row(
        children: [
          VinFocusable(
            focusNode: focusNode,
            onTap: _skip,
            builder: (context, focused) => Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: focused ? Colors.white.withValues(alpha: 0.2) : Colors.transparent,
                border: focused ? Border.all(color: Colors.white, width: 2) : null,
              ),
              child: Icon(Icons.close_rounded, color: p.text, size: 23),
            ),
          ),
        ],
      ),
    );
  }

  Widget _skipFooter() {
    return Center(
      child: VinFocusable(
        focusNode: _skipNode,
        ensureVisibleOnFocus: true,
        onTap: _skip,
        builder: (context, focused) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            color: focused ? Colors.white.withValues(alpha: 0.14) : Colors.transparent,
            border: focused ? Border.all(color: Colors.white, width: 1.6) : null,
          ),
          child: Text('暂不登录，继续使用本地功能',
              style: TextStyle(color: focused ? Colors.white : const Color(0xFF8E97A6), fontSize: 13)),
        ),
      ),
    );
  }

  // ---------- TV：三标签干净布局 ----------
  Widget _buildTv(BuildContext context) {
    final p = VidPalette.of(context);
    return AmbientBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: _onTvOuterKey,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(22, 2, 22, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _topCloseRow(p, focusNode: _closeNode),
                  Text('VidNest', style: TextStyle(color: VidColors.accentBright, fontSize: 13, fontWeight: FontWeight.w800, letterSpacing: 1.1)),
                  const SizedBox(height: 2),
                  Text(_tvTab == 'account' ? '账号密码登录' : '登录以跨设备同步',
                      style: TextStyle(color: p.text, fontSize: 22, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  Focus(
                    focusNode: _segGroupNode,
                    onKeyEvent: _onTvSegGroupKey,
                    child: VinSegmented<String>(
                      options: _tvSegOptions,
                      value: _tvSegmentValue,
                      onChanged: _switchTvTab,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_tvTab == 'pair') ..._tvBuildPairTab(context, p)
                  else if (_tvTab == 'lan') ..._tvBuildLanTab(context, p)
                  else if (_tvTab == 'ip') ..._tvBuildIpTab(context, p)
                  else ..._tvBuildAccountTab(context, p),
                  const SizedBox(height: 10),
                  _skipFooter(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _tvBuildPairTab(BuildContext context, VidPalette p) {
    // 纯扫码标签：不放任何 IP 输入框 / 测试连接 / 搜索按钮
    final ch = _challenge;
    final serverLabel = _server.text.trim().isEmpty ? widget.state.serverBase : _server.text.trim();
    final widgets = <Widget>[
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          children: [
            Icon(Icons.dns_rounded, size: 14, color: p.muted),
            const SizedBox(width: 5),
            Expanded(child: Text('当前服务端：$serverLabel', style: TextStyle(color: p.muted, fontSize: 12))),
          ],
        ),
      ),
    ];
    if (ch == null) {
      widgets.addAll([
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(13),
          decoration: _cardDeco(p),
          child: Text(
            _pairStatus ?? (_pairError == null ? (_lanNote ?? '无需输入账号密码：生成二维码后用手机相机扫码确认，电视自动登录并同步影视服务器与播放记录。') : _lanNote ?? '请重新生成二维码，或到上方其他标签设置服务端'),
            style: TextStyle(color: p.text, fontSize: 13, height: 1.55),
          ),
        ),
        const SizedBox(height: 10),
        VinPrimaryButton(
          label: (_starting || _autoSearching) ? '正在准备…' : '生成配对二维码',
          icon: Icons.qr_code_2_rounded,
          busy: _starting || _autoSearching,
          focusNode: _primaryNode,
          autofocus: true,
          onTap: _startPairing,
        ),
        if (_pairError != null) ...[
          const SizedBox(height: 10),
          _banner(_pairError!, error: true),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: VinGhostButton(
                  label: '局域网发现',
                  icon: Icons.wifi_find_rounded,
                  focusNode: _goLanNode,
                  onTap: () => _switchTvTab('lan'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: VinGhostButton(
                  label: '手动填 IP / 端口',
                  icon: Icons.edit_rounded,
                  focusNode: _goIpNode,
                  onTap: () => _switchTvTab('ip'),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 8),
        VinGhostButton(
          label: '账号密码登录',
          icon: Icons.person_outline_rounded,
          focusNode: _accountEntryNode,
          onTap: _openAccount,
        ),
      ]);
      return widgets;
    }

    final uri = ch.verificationUriComplete.isNotEmpty ? ch.verificationUriComplete : ch.verificationUri;
    widgets.addAll([
      Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        decoration: _cardDeco(p),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
              child: QrImageView(
                data: uri,
                version: QrVersions.auto,
                size: 150,
                backgroundColor: Colors.white,
                eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: Colors.black),
                dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: Colors.black),
              ),
            ),
            const SizedBox(height: 6),
            Text(ch.userCode,
                style: TextStyle(color: p.text, fontSize: 23, fontWeight: FontWeight.w800, letterSpacing: 3, fontFamily: 'monospace')),
            const SizedBox(height: 3),
            Text('剩余 $_remainingText · ${_pairStatus ?? '等待手机扫码确认…'}',
                style: TextStyle(color: VidColors.accentBright, fontSize: 11.5, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
      const SizedBox(height: 10),
      Row(
        children: [
          Expanded(
            child: VinGhostButton(
              label: '重新生成',
              focusNode: _pairRegenNode,
              autofocus: true,
              onTap: _starting ? null : _startPairing,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: VinGhostButton(
              label: '取消',
              focusNode: _pairCancelNode,
              onTap: _cancelPairing,
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      VinGhostButton(
        label: '账号密码登录',
        icon: Icons.person_outline_rounded,
        focusNode: _accountEntryNode,
        onTap: _openAccount,
      ),
    ]);
    return widgets;
  }

  List<Widget> _tvBuildLanTab(BuildContext context, VidPalette p) {
    return [
      Text('自动搜索同一 Wi-Fi 下的 VidNest 服务端，点选一台即可自动跳转生成配对二维码，全程无需输入 IP。',
          style: TextStyle(color: p.muted, fontSize: 12.5, height: 1.5)),
      const SizedBox(height: 10),
      VinPrimaryButton(
        label: _discovering ? '正在搜索局域网…' : '重新搜索局域网',
        icon: Icons.wifi_find_rounded,
        busy: _discovering,
        focusNode: _discoverNode,
        onTap: _startDiscovery,
      ),
      const SizedBox(height: 8),
      if (_lanNote != null)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Text(_lanNote!, style: TextStyle(color: p.muted, fontSize: 12)),
        ),
      const SizedBox(height: 4),
      for (final s in _lanServers)
        Padding(
          padding: const EdgeInsets.only(bottom: 7),
          child: VinFocusable(
            focusNode: _lanRowNode(s.url),
            onTap: () => unawaited(_useLanServer(s)),
            builder: (context, focused) => Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
              decoration: BoxDecoration(
                color: focused ? const Color(0xFF27342E) : p.card,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: focused ? VidColors.accentBright : p.stroke, width: focused ? 2.2 : 0.9),
              ),
              child: Row(
                children: [
                  Icon(Icons.dns_rounded, size: 20, color: VidColors.accentBright),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(s.name, style: TextStyle(color: p.text, fontSize: 14.5, fontWeight: FontWeight.w700)),
                        Text(s.url, style: TextStyle(color: p.muted, fontSize: 11.5)),
                      ],
                    ),
                  ),
                  Text('选此台', style: TextStyle(color: VidColors.accentBright, fontSize: 12, fontWeight: FontWeight.w700)),
                ],
              ),
            ),
          ),
        ),
    ];
  }

  List<Widget> _tvBuildIpTab(BuildContext context, VidPalette p) {
    return [
      Text('手动填写服务端的 IP / 域名与端口，保存后自动跳转到「扫码配对」生成二维码。',
          style: TextStyle(color: p.muted, fontSize: 12.5, height: 1.5)),
      const SizedBox(height: 8),
      VinField(
        label: '服务端地址',
        controller: _server,
        placeholder: 'http://192.168.1.10:8080',
        focusNode: _serverNode,
        tvKeyboardOnOk: true,
        keyboardShower: widget.keyboardShower,
        helper: '选中此框按遥控器 OK 键弹出软键盘输入（也可粘贴域名），按上下方向键离开输入框',
        // 用通用 text 而非 url：部分电视输入法（当贝/精简 AOSP）不支持 URI 键盘变体导致按 OK 也不弹出软键盘
        keyboardType: TextInputType.text,
        onChanged: (_) => setState(() {
          _error = null;
          _ok = null;
        }),
      ),
      const SizedBox(height: 8),
      VinGhostButton(
        label: _testing ? '正在测试连接…' : '测试连接',
        icon: Icons.wifi_tethering_rounded,
        focusNode: _testNode,
        onTap: _testing ? null : _test,
      ),
      if (_error != null || _ok != null) ...[
        const SizedBox(height: 8),
        _banner(_error ?? _ok!, error: _error != null),
      ],
      const SizedBox(height: 8),
      VinPrimaryButton(
        label: '保存地址并去扫码配对',
        icon: Icons.qr_code_2_rounded,
        busy: _busy,
        focusNode: _primaryNode,
        onTap: _busy ? null : _saveIpAndGoPair,
      ),
      const SizedBox(height: 8),
      VinGhostButton(
        label: '使用账号密码登录',
        icon: Icons.person_outline_rounded,
        focusNode: _accountEntryNode,
        onTap: _openAccount,
      ),
    ];
  }

  List<Widget> _tvBuildAccountTab(BuildContext context, VidPalette p) {
    return [
      Text('当前服务端：${_server.text.trim()}（如需修改请切到「指定IP端口」）',
          style: TextStyle(color: p.muted, fontSize: 12)),
      const SizedBox(height: 8),
      VinField(
        label: '用户名',
        controller: _username,
        placeholder: '账号用户名',
        focusNode: _userNode,
        tvKeyboardOnOk: true,
        keyboardShower: widget.keyboardShower,
        onChanged: (_) => setState(() => _error = null),
      ),
      const SizedBox(height: 8),
      VinField(
        label: '密码',
        controller: _password,
        placeholder: '账号密码',
        obscure: true,
        focusNode: _passNode,
        tvKeyboardOnOk: true,
        keyboardShower: widget.keyboardShower,
        onChanged: (_) => setState(() => _error = null),
      ),
      if (_error != null) ...[
        const SizedBox(height: 8),
        _banner(_error!, error: true),
      ],
      const SizedBox(height: 10),
      VinPrimaryButton(
        label: _accountIsRegister ? '注册并登录' : '登录并同步',
        busy: _busy,
        focusNode: _primaryNode,
        onTap: _busy ? null : () => _submit(_accountIsRegister),
      ),
      const SizedBox(height: 8),
      Row(
        children: [
          Expanded(
            child: VinGhostButton(
              label: _accountIsRegister ? '去登录' : '去注册',
              focusNode: _accountSwitchNode,
              onTap: () => setState(() {
                _accountIsRegister = !_accountIsRegister;
                _error = null;
              }),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: VinGhostButton(
              label: '返回',
              focusNode: _goIpNode,
              onTap: () => _switchTvTab(_tvReturnTab),
            ),
          ),
        ],
      ),
    ];
  }

  BoxDecoration _cardDeco(VidPalette p) => BoxDecoration(
        color: p.card,
        borderRadius: BorderRadius.circular(VidRadius.lg),
        border: Border.all(color: p.dark ? const Color(0x0FFFFFFF) : const Color(0x0D000000), width: 0.8),
      );

  // ---------- 手机 / Web 端：保留原有布局（键盘输入方便） ----------
  Widget _buildMobileOrWeb(BuildContext context) {
    final p = VidPalette.of(context);
    final pair = _mode == 'pair';
    const segOptions = [
      VinSegmentedOption('login', '登录'),
      VinSegmentedOption('register', '注册'),
      VinSegmentedOption('pair', '扫码配对'),
    ];
    return AmbientBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _topCloseRow(p, focusNode: _closeNode),
                const SizedBox(height: 10),
                Text('VidNest', style: TextStyle(color: VidColors.accentBright, fontSize: 15, fontWeight: FontWeight.w800, letterSpacing: 1.2)),
                const SizedBox(height: 6),
                Text('登录以跨设备同步', style: TextStyle(color: p.text, fontSize: 28, fontWeight: FontWeight.w800, letterSpacing: -0.5)),
                const SizedBox(height: 8),
                Text(
                  pair
                      ? '生成二维码后用手机扫码确认（或手动输入短码），设备会自动登录并同步影视服务器、首页偏好与播放记录。'
                      : '不登录也能完整使用：服务器、网盘与播放记录都保存在本机。登录仅用于把你的配置同步到其他设备。',
                  style: TextStyle(color: p.muted, fontSize: 13, height: 1.65),
                ),
                const SizedBox(height: 22),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: _cardDeco(p),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      VinField(
                        label: '服务端地址',
                        controller: _server,
                        placeholder: 'http://192.168.1.10:8080',
                        keyboardType: TextInputType.url,
                        onChanged: (_) => setState(() {
                          _error = null;
                          _ok = null;
                          _pairError = null;
                        }),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: Text('服务端只做认证与配置同步，媒体连接由设备直连',
                                style: TextStyle(color: p.muted.withValues(alpha: 0.8), fontSize: 11.5)),
                          ),
                          VinFocusable(
                            onTap: _testing ? null : _test,
                            enabled: !_testing,
                            builder: (context, focused) => Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(8),
                                color: focused ? VidColors.accentBright.withValues(alpha: 0.16) : Colors.transparent,
                              ),
                              child: Text(_testing ? '测试中…' : '测试连接',
                                  style: TextStyle(color: VidColors.accentBright, fontSize: 12.5, fontWeight: FontWeight.w600)),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Icon(Icons.wifi_find_rounded, size: 16, color: p.muted),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(_lanNote ?? '同一 Wi-Fi 下可自动发现局域网服务端',
                                style: TextStyle(color: p.muted, fontSize: 12)),
                          ),
                          VinFocusable(
                            onTap: () { if (!_discovering) unawaited(_startDiscovery()); },
                            enabled: !_discovering,
                            builder: (context, focused) => Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(8),
                                color: focused ? VidColors.accentBright.withValues(alpha: 0.16) : Colors.transparent,
                              ),
                              child: Text(_discovering ? '搜索中…' : '搜索局域网',
                                  style: TextStyle(color: VidColors.accentBright, fontSize: 12.5, fontWeight: FontWeight.w600)),
                            ),
                          ),
                        ],
                      ),
                      if (_lanServers.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        for (final s in _lanServers)
                          VinFocusable(
                            onTap: () => unawaited(_useLanServer(s)),
                            builder: (context, focused) => Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Row(
                                children: [
                                  Icon(Icons.dns_rounded, size: 18, color: VidColors.accentBright),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(s.name, style: TextStyle(color: p.text, fontSize: 13.5, fontWeight: FontWeight.w700)),
                                        Text(s.url, style: TextStyle(color: p.muted, fontSize: 11.5)),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                VinSegmented<String>(
                  options: segOptions,
                  value: _mode,
                  onChanged: _switchMode,
                ),
                const SizedBox(height: 16),
                if (pair) ..._mobilePairBody(context, p) else ...[
                  VinField(label: '用户名', controller: _username, placeholder: '账号用户名', onChanged: (_) => setState(() => _error = null)),
                  const SizedBox(height: 12),
                  VinField(label: '密码', controller: _password, placeholder: '至少 6 位', obscure: true, onChanged: (_) => setState(() => _error = null)),
                  const SizedBox(height: 14),
                  if (_error != null) _banner(_error!, error: true),
                  if (_ok != null) _banner(_ok!, error: false),
                  if (_error != null || _ok != null) const SizedBox(height: 12),
                  VinPrimaryButton(
                    label: _mode == 'login' ? '登录并同步' : '注册并登录',
                    busy: _busy,
                    onTap: _busy ? null : _submit,
                  ),
                ],
                const SizedBox(height: 12),
                Center(
                  child: TextButton(
                    onPressed: _skip,
                    child: const Text('暂不登录，继续使用本地功能', style: TextStyle(color: Color(0xFF8E97A6), fontSize: 13.5)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _mobilePairBody(BuildContext context, VidPalette p) {
    final ch = _challenge;
    if (ch == null) {
      return [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: _cardDeco(p),
          child: Text('生成一次性二维码（5 分钟内有效）。用手机相机扫码打开确认页，或打开「服务端地址/pair」输入短码，确认后设备自动登录。',
              style: TextStyle(color: p.muted, fontSize: 12.5, height: 1.6)),
        ),
        const SizedBox(height: 14),
        VinPrimaryButton(
          label: _starting ? '正在生成…' : '生成配对二维码',
          icon: Icons.qr_code_2_rounded,
          busy: _starting,
          onTap: _startPairing,
        ),
        if (_pairError != null) ...[const SizedBox(height: 12), _banner(_pairError!, error: true)],
      ];
    }
    final uri = ch.verificationUriComplete.isNotEmpty ? ch.verificationUriComplete : ch.verificationUri;
    return [
      Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
        decoration: _cardDeco(p),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
              child: QrImageView(data: uri, version: QrVersions.auto, size: 190, backgroundColor: Colors.white),
            ),
            const SizedBox(height: 12),
            Text(ch.userCode,
                style: TextStyle(color: p.text, fontSize: 30, fontWeight: FontWeight.w800, letterSpacing: 4, fontFamily: 'monospace')),
            const SizedBox(height: 10),
            Text('有效期剩余 $_remainingText · ${_pairStatus ?? ''}', style: TextStyle(color: p.muted, fontSize: 12)),
          ],
        ),
      ),
      const SizedBox(height: 14),
      Row(
        children: [
          Expanded(child: VinGhostButton(label: '重新生成', onTap: _starting ? null : _startPairing)),
          const SizedBox(width: 10),
          Expanded(child: VinGhostButton(label: '取消', onTap: _cancelPairing)),
        ],
      ),
    ];
  }

  Widget _banner(String text, {required bool error}) {
    final color = error ? VidColors.danger : VidColors.accentBright;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
      child: Text(text, style: TextStyle(color: color, fontSize: 13, height: 1.5)),
    );
  }
}
