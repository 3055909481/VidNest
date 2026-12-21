// 登录 / 注册页（可选）：不登录也能使用全部本地功能；登录后开启跨设备同步
import 'package:material_ui/material_ui.dart';

import 'app_state.dart';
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
  String _mode = 'login';
  bool _busy = false;
  bool _testing = false;
  String? _error;
  String? _ok;

  @override
  void initState() {
    super.initState();
    final configured = widget.state.storage.serverUrl;
    _server = TextEditingController(text: configured.isNotEmpty ? configured : widget.state.serverBase);
  }

  @override
  void dispose() {
    _server.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  String _friendly(Object e) {
    var s = '$e';
    if (s.startsWith('Exception: ')) s = s.substring('Exception: '.length);
    return s;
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

  @override
  Widget build(BuildContext context) {
    final p = VidPalette.of(context);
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
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          if (widget.onSkip != null) {
                            widget.onSkip!.call();
                          } else {
                            Navigator.of(context).maybePop();
                          }
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                          child: Icon(Icons.close_rounded, color: p.text, size: 24),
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
                Text('不登录也能完整使用：服务器、网盘与播放记录都保存在本机。登录仅用于把你的配置同步到其他设备。',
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
                        }),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Text('服务端只做认证与配置同步，媒体连接由手机直连',
                              style: TextStyle(color: p.muted.withValues(alpha: 0.8), fontSize: 11.5)),
                          const Spacer(),
                          GestureDetector(
                            onTap: _testing ? null : _test,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                              child: Text(_testing ? '测试中…' : '测试连接',
                                  style: const TextStyle(color: VidColors.accentBright, fontSize: 12.5, fontWeight: FontWeight.w600)),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                VinSegmented<String>(
                  options: const [VinSegmentedOption('login', '登录'), VinSegmentedOption('register', '注册新账号')],
                  value: _mode,
                  onChanged: (v) => setState(() {
                    _mode = v;
                    _error = null;
                    _ok = null;
                  }),
                ),
                const SizedBox(height: 14),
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
                  onTap: _busy ? null : _submit,
                ),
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
