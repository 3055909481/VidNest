// 登录 / 注册 / 扫码配对页（可选）：不登录也能使用全部本地功能；登录后开启跨设备同步
import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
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
  const LoginPage({super.key, required this.state, this.onSkip});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  late final TextEditingController _server;
  final _username = TextEditingController();
  final _password = TextEditingController();
  final FocusNode _primaryNode = FocusNode(debugLabel: 'login-primary');
  final FocusNode _pairRegenNode = FocusNode(debugLabel: 'pair-regen');
  late String _mode; // login | register | pair
  bool _busy = false;
  bool _testing = false;
  String? _error;
  String? _ok;

  // 扫码配对（TV / 大屏）
  DeviceCodeChallenge? _challenge;
  String? _pairError;
  String? _pairStatus;
  String? _lanNote;
  bool _starting = false;
  bool _polling = false;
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
  }

  @override
  void dispose() {
    _stopPairTimers();
    _server.dispose();
    _username.dispose();
    _password.dispose();
    _primaryNode.dispose();
    _pairRegenNode.dispose();
    super.dispose();
  }

  /// TV 端在界面切换（生成/取消二维码、切换模式）后把遥控器焦点放回主操作
  void _focusAfterFrame(FocusNode node) {
    if (!widget.state.isTv) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && node.context != null) node.requestFocus();
    });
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
    setState(() {
      _testing = true;
      _error = null;
      _ok = null;
    });
    final res = await widget.state.testServerConnection(_server.text);
    if (!mounted) return;
    setState(() {
      _testing = false;
      if (res.ok) {
        _ok = '${res.detail} · ${_server.text.trim()}';
      } else {
        _error = res.detail;
      }
    });
  }

  Future<void> _submit() async {
    final url = _server.text.trim();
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
      if (_mode == 'login') {
        await widget.state.login(user, _password.text);
      } else {
        await widget.state.register(user, _password.text);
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

  // ---------- 局域网发现服务器 ----------
  Future<void> _startDiscovery() async {
    setState(() {
      _discovering = true;
      _lanNote = '正在搜索局域网内的 VidNest 服务端…';
      _lanServers = const [];
    });
    final list = await discoverLanServers();
    if (!mounted) return;
    setState(() {
      _discovering = false;
      _lanServers = list;
      if (list.isEmpty) {
        _lanNote = '未发现局域网服务器，请确认服务端已启动并与本机在同一 Wi-Fi，或手动填写地址';
      } else if (list.length == 1) {
        _server.text = list.first.url;
        _lanNote = '已发现「${list.first.name}」，地址已自动填入';
      } else {
        _lanNote = '发现 ${list.length} 台服务器，点选填入';
      }
    });
  }

  void _useLanServer(LanServer s) {
    _server.text = s.url;
    _server.selection = TextSelection.collapsed(offset: _server.text.length);
    setState(() {
      _lanNote = '已选择「${s.name}」· ${s.url}';
      _lanServers = const [];
      _error = null;
      _ok = null;
      _pairError = null;
    });
  }

  // ---------- 扫码配对（电视屏显二维码 + 短码，手机扫码确认） ----------
  Future<void> _startPairing() async {
    final url = _server.text.trim();
    if (url.isEmpty) {
      setState(() => _pairError = '请先填写服务端地址（如 http://192.168.1.10:8080），或搜索局域网服务器');
      return;
    }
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
      _focusAfterFrame(_pairRegenNode);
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
      // 轮询期间偶发网络抖动：保持二维码，继续等待下次轮询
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
    _focusAfterFrame(_primaryNode);
  }

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
    final pair = _mode == 'pair';
    final segOptions = widget.state.isTv
        ? const [VinSegmentedOption('pair', '扫码配对'), VinSegmentedOption('login', '登录'), VinSegmentedOption('register', '注册')]
        : const [VinSegmentedOption('login', '登录'), VinSegmentedOption('register', '注册'), VinSegmentedOption('pair', '扫码配对')];
    return AmbientBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: 48,
                  child: Row(
                    children: [
                      VinFocusable(
                        onTap: () {
                          if (widget.onSkip != null) {
                            widget.onSkip!.call();
                          } else {
                            Navigator.of(context).maybePop();
                          }
                        },
                        builder: (context, focused) => Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 120),
                            width: 40,
                            height: 40,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: focused ? Colors.white.withValues(alpha: 0.16) : Colors.transparent,
                              border: focused ? Border.all(color: Colors.white, width: 2) : null,
                            ),
                            child: Icon(Icons.close_rounded, color: p.text, size: 24),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                const Text('VidNest', style: TextStyle(color: VidColors.accentBright, fontSize: 15, fontWeight: FontWeight.w800, letterSpacing: 1.2)),
                const SizedBox(height: 6),
                Text('登录以跨设备同步', style: TextStyle(color: p.text, fontSize: 28, fontWeight: FontWeight.w800, letterSpacing: -0.5)),
                const SizedBox(height: 8),
                Text(
                    pair
                        ? '电视端无需输入账号密码：生成二维码后用手机扫码确认（或手动输入下方短码），电视会自动登录并同步影视服务器、首页偏好与播放记录。'
                        : '不登录也能完整使用：服务器、网盘与播放记录都保存在本机。登录仅用于把你的配置同步到其他设备。',
                    style: TextStyle(color: p.muted, fontSize: 13, height: 1.65)),
                const SizedBox(height: 22),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: p.card,
                    borderRadius: BorderRadius.circular(VidRadius.lg),
                    border: Border.all(color: p.dark ? const Color(0x0FFFFFFF) : const Color(0x0D000000), width: 0.8),
                  ),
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
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Expanded(
                            child: Text('服务端只做认证与配置同步，媒体连接由手机直连',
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
                                border: focused ? Border.all(color: VidColors.accentBright, width: 1.6) : null,
                              ),
                              child: Text(_testing ? '测试中…' : '测试连接',
                                  style: TextStyle(
                                      color: VidColors.accentBright,
                                      fontSize: 12.5,
                                      fontWeight: focused ? FontWeight.w800 : FontWeight.w600)),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Divider(height: 1, thickness: 0.7, color: p.stroke),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Icon(Icons.wifi_find_rounded, size: 16, color: p.muted),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(_lanNote ?? '同一 Wi-Fi 下可自动发现局域网服务端',
                                style: TextStyle(color: p.muted, fontSize: 12, height: 1.4)),
                          ),
                          VinFocusable(
                            onTap: _discovering ? null : _startDiscovery,
                            enabled: !_discovering,
                            builder: (context, focused) => Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(8),
                                color: focused ? VidColors.accentBright.withValues(alpha: 0.16) : Colors.transparent,
                                border: focused ? Border.all(color: VidColors.accentBright, width: 1.6) : null,
                              ),
                              child: Text(_discovering ? '搜索中…' : '搜索局域网',
                                  style: TextStyle(
                                      color: VidColors.accentBright,
                                      fontSize: 12.5,
                                      fontWeight: focused ? FontWeight.w800 : FontWeight.w600)),
                            ),
                          ),
                        ],
                      ),
                      if (_lanServers.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        for (final s in _lanServers)
                          VinFocusable(
                            onTap: () => _useLanServer(s),
                            builder: (context, focused) => Container(
                              margin: const EdgeInsets.only(bottom: 4),
                              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(10),
                                color: focused ? VidColors.accentBright.withValues(alpha: 0.14) : Colors.transparent,
                                border: focused ? Border.all(color: VidColors.accentBright, width: 1.5) : null,
                              ),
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
                                  Icon(Icons.chevron_right_rounded, size: 18, color: p.muted),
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
                if (pair) ..._buildPairBody(context, p) else ...[
                  VinField(
                    label: '用户名',
                    controller: _username,
                    placeholder: '账号用户名',
                    onChanged: (_) => setState(() => _error = null),
                  ),
                  const SizedBox(height: 12),
                  VinField(
                    label: '密码',
                    controller: _password,
                    placeholder: '至少 6 位',
                    obscure: true,
                    onChanged: (_) => setState(() => _error = null),
                  ),
                  const SizedBox(height: 14),
                  if (_error != null) _banner(_error!, error: true),
                  if (_ok != null) _banner(_ok!, error: false),
                  if (_error != null || _ok != null) const SizedBox(height: 12),
                  VinPrimaryButton(
                    label: _mode == 'login' ? '登录并同步' : '注册并登录',
                    busy: _busy,
                    focusNode: _primaryNode,
                    autofocus: widget.state.isTv,
                    onTap: _busy ? null : _submit,
                  ),
                ],
                const SizedBox(height: 12),
                Center(
                  child: TextButton(
                    onPressed: () {
                      if (widget.onSkip != null) {
                        widget.onSkip!.call();
                      } else {
                        Navigator.of(context).maybePop();
                      }
                    },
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

  List<Widget> _buildPairBody(BuildContext context, VidPalette p) {
    final ch = _challenge;
    if (ch == null) {
      return [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: p.card,
            borderRadius: BorderRadius.circular(VidRadius.lg),
            border: Border.all(color: p.dark ? const Color(0x0FFFFFFF) : const Color(0x0D000000), width: 0.8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('扫码配对', style: TextStyle(color: p.text, fontSize: 15, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text('生成一次性二维码（5 分钟内有效）。用手机相机扫码打开确认页，或打开「服务端地址/pair」输入电视上显示的短码，在手机上确认后电视自动登录。',
                  style: TextStyle(color: p.muted, fontSize: 12.5, height: 1.6)),
            ],
          ),
        ),
        const SizedBox(height: 14),
        VinPrimaryButton(
          label: _starting ? '正在生成…' : '生成配对二维码',
          icon: Icons.qr_code_2_rounded,
          busy: _starting,
          focusNode: _primaryNode,
          autofocus: widget.state.isTv,
          onTap: _starting ? null : _startPairing,
        ),
        if (_pairError != null) ...[
          const SizedBox(height: 12),
          _banner(_pairError!, error: true),
        ],
      ];
    }
    final uri = ch.verificationUriComplete.isNotEmpty ? ch.verificationUriComplete : ch.verificationUri;
    return [
      Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
        decoration: BoxDecoration(
          color: p.card,
          borderRadius: BorderRadius.circular(VidRadius.lg),
          border: Border.all(color: p.dark ? const Color(0x0FFFFFFF) : const Color(0x0D000000), width: 0.8),
        ),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
              child: QrImageView(
                data: uri,
                version: QrVersions.auto,
                size: 190,
                backgroundColor: Colors.white,
                eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: Colors.black),
                dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: Colors.black),
              ),
            ),
            const SizedBox(height: 14),
            Text('用手机扫码，或输入配对码',
                style: TextStyle(color: p.muted, fontSize: 12.5, fontWeight: FontWeight.w500)),
            const SizedBox(height: 6),
            SelectableText(
              ch.userCode,
              style: TextStyle(
                color: p.text,
                fontSize: 30,
                fontWeight: FontWeight.w800,
                letterSpacing: 4,
                fontFamily: 'monospace',
              ),
            ),
            const SizedBox(height: 8),
            SelectableText(
              ch.verificationUri,
              textAlign: TextAlign.center,
              style: TextStyle(color: p.muted, fontSize: 11.5),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2, color: VidColors.accentBright),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(_pairStatus ?? '等待手机扫码确认…',
                      style: TextStyle(color: p.text, fontSize: 13, fontWeight: FontWeight.w600)),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text('有效期剩余 $_remainingText · 每 ${ch.interval} 秒自动检查授权',
                style: TextStyle(color: p.muted, fontSize: 11.5)),
          ],
        ),
      ),
      if (_pairError != null) ...[
        const SizedBox(height: 12),
        _banner(_pairError!, error: true),
      ],
      const SizedBox(height: 14),
      Row(
        children: [
          Expanded(
            child: VinGhostButton(
              label: '重新生成',
              focusNode: _pairRegenNode,
              autofocus: widget.state.isTv,
              onTap: _starting ? null : _startPairing,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: VinGhostButton(
              label: '取消',
              onTap: _cancelPairing,
            ),
          ),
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
