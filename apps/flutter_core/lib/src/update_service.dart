// 多端在线更新（Flutter 手机 / Android TV）：
// - 读取统一更新清单 update-manifest.json（优先 CDN 地址，mirrors 回退 GitHub）；
// - 按 ABI / 平台选择 APK，校验版本号、大小、SHA-256、包名与签名证书指纹；
// - 通过 Android 平台通道（vidnest/updater）拉起系统安装器，保留应用数据。
// 开发版（APP_VERSION=dev）不自动检查；widget 测试不会发起网络请求。
import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

/// 应用版本 / versionCode：CI 通过 --dart-define=APP_VERSION / APP_VERSION_CODE 注入
const String kUpdateAppVersion = String.fromEnvironment('APP_VERSION', defaultValue: 'dev');
const int kUpdateAppVersionCode = int.fromEnvironment('APP_VERSION_CODE', defaultValue: 0);

/// 统一更新清单（GitHub Release 稳定直链）
const String kUpdateManifestUrl =
    'https://github.com/3055909481/VidNest/releases/latest/download/update-manifest.json';

/// 可选镜像清单（例如 CDN），逗号分隔，主源失败时依次回退
const String _manifestMirrorRaw = String.fromEnvironment('UPDATE_MANIFEST_MIRROR', defaultValue: '');

List<String> updateManifestEndpoints() {
  final list = <String>[kUpdateManifestUrl];
  for (final x in _manifestMirrorRaw.split(',')) {
    final u = x.trim();
    if (u.startsWith('https://') && !list.contains(u)) list.add(u);
  }
  return list;
}

class UpdateAsset {
  final String kind;
  final String url;
  final List<String> mirrors;
  final int size;
  final String sha256;
  final String package;
  final int versionCode;
  final String signerSha256;

  const UpdateAsset({
    this.kind = 'apk',
    required this.url,
    this.mirrors = const [],
    this.size = 0,
    this.sha256 = '',
    this.package = '',
    this.versionCode = 0,
    this.signerSha256 = '',
  });

  /// 候选下载地址：清单主地址（CDN）→ mirrors（GitHub 直链）
  List<String> get downloadUrls {
    final out = <String>[];
    for (final u in [url, ...mirrors]) {
      final t = u.trim();
      if (t.startsWith('http://') || t.startsWith('https://')) {
        if (!out.contains(t)) out.add(t);
      }
    }
    return out;
  }
}

class UpdateManifest {
  final int schema;
  final String tag;
  final String version;
  final String notes;
  final String notesUrl;
  final String publishedAt;
  final String minSupportedVersion;
  final bool partial;
  final Map<String, UpdateAsset> platforms;

  const UpdateManifest({
    this.schema = 1,
    required this.tag,
    required this.version,
    this.notes = '',
    this.notesUrl = '',
    this.publishedAt = '',
    this.minSupportedVersion = '',
    this.partial = false,
    required this.platforms,
  });
}

String _str(Object? v) => v == null ? '' : '$v';
int _int(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;

/// 解析统一更新清单（与 Web update-manifest 同格式）；非法数据抛 FormatException
UpdateManifest parseUpdateManifest(Object? raw) {
  if (raw is! Map) throw const FormatException('更新清单格式无效');
  final tag = _str(raw['tag']).trim();
  final version = _str(raw['version']).trim();
  if (tag.isEmpty) throw const FormatException('更新清单缺少版本标签');
  if (version.isEmpty) throw const FormatException('更新清单缺少版本号');
  final rawPlatforms = raw['platforms'];
  final platforms = <String, UpdateAsset>{};
  if (rawPlatforms is Map) {
    for (final entry in rawPlatforms.entries) {
      final key = _str(entry.key);
      final v = entry.value;
      if (v is! Map) continue;
      final mirrorsRaw = v['mirrors'];
      final mirrors = <String>[
        if (mirrorsRaw is List)
          for (final m in mirrorsRaw)
            if (_str(m).trim().isNotEmpty) _str(m).trim(),
      ];
      platforms[key] = UpdateAsset(
        kind: _str(v['kind']).isEmpty ? 'apk' : _str(v['kind']),
        url: _str(v['url']).trim(),
        mirrors: mirrors,
        size: _int(v['size']),
        sha256: _str(v['sha256']).trim().toLowerCase(),
        package: _str(v['package']).trim(),
        versionCode: _int(v['version_code']),
        signerSha256: _str(v['signer_sha256']).trim().toLowerCase(),
      );
    }
  }
  final rollout = raw['rollout'];
  final partial = raw['partial'] == true;
  final schema = _int(raw['schema']);
  return UpdateManifest(
    schema: schema <= 0 ? 1 : schema,
    tag: tag,
    version: version,
    notes: _str(raw['notes']),
    notesUrl: _str(raw['notes_url']),
    publishedAt: _str(raw['published_at']),
    minSupportedVersion: _str(raw['min_supported_version']).trim(),
    partial: partial,
    platforms: platforms,
  );
}

List<int> _parseSemver(String raw) {
  final base = raw.trim().replaceFirst(RegExp(r'^[vV]'), '').split(RegExp(r'[-+]')).first;
  final parts = base.split('.');
  return [
    for (var i = 0; i < 3; i++) int.tryParse(i < parts.length ? parts[i] : '0') ?? 0,
  ];
}

/// 语义化版本比较（忽略 v 前缀与预发布后缀）：a>b 返回 1，a<b 返回 -1
int compareAppVersion(String a, String b) {
  final pa = _parseSemver(a), pb = _parseSemver(b);
  for (var i = 0; i < 3; i++) {
    if (pa[i] != pb[i]) return pa[i] > pb[i] ? 1 : -1;
  }
  return 0;
}

bool isNewerAppVersion(String current, String latest) {
  if (current.isEmpty || current == 'dev' || !RegExp(r'^[vV]?\d').hasMatch(current)) return false;
  return compareAppVersion(latest, current) > 0;
}

/// 当前设备 ABI → 清单平台键（手机按 ABI 分包；TV 使用 universal APK 的 android-tv）
String platformKeyForAbi(Abi abi, {bool isTv = false}) {
  if (isTv) return 'android-tv';
  switch (abi) {
    case Abi.androidArm64:
      return 'android-arm64-v8a';
    case Abi.androidArm:
      return 'android-armeabi-v7a';
    case Abi.androidX64:
    case Abi.androidIA32:
      return 'android-x86_64';
    default:
      return 'android-arm64-v8a';
  }
}

enum UpdatePhase { idle, checking, available, downloading, verifying, ready, installing, upToDate, error }

/// 更新流程控制器（手机 / TV 共用）：检查清单、下载、校验并调起安装器
class AppUpdateController extends ChangeNotifier {
  AppUpdateController({this.isTv = false});

  final bool isTv;
  final MethodChannel _channel = const MethodChannel('vidnest/updater');

  UpdatePhase phase = UpdatePhase.idle;
  String message = '';
  String currentVersion = kUpdateAppVersion;
  int currentVersionCode = kUpdateAppVersionCode;
  UpdateManifest? manifest;
  UpdateAsset? asset;
  String? latestVersion;
  double progress = 0;
  int downloaded = 0;
  int total = 0;
  String? readyPath;
  bool _busy = false;
  int lastBackConsumedMs = 0;

  bool get hasUsableVersion => currentVersion != 'dev' && RegExp(r'^[vV]?\d').hasMatch(currentVersion);

  bool get mandatory {
    final m = manifest;
    if (m == null || m.minSupportedVersion.isEmpty) return false;
    return isNewerAppVersion(currentVersion, m.minSupportedVersion);
  }

  /// 是否展示「发现新版本」确认弹窗（手机 / TV 均先确认再下载，不自动安装）
  bool get promptVisible => phase == UpdatePhase.available;

  /// TV 端底部卡片需要遥控器操作（继续安装 / 失败重试）时锁焦到更新层
  bool get tvActionModalVisible => isTv && (phase == UpdatePhase.ready || phase == UpdatePhase.error);

  /// 底部进度卡片是否展示（下载/校验/待安装/安装中/失败重试；available 由确认弹窗负责）
  bool get showLayer => phase == UpdatePhase.downloading ||
      phase == UpdatePhase.verifying ||
      phase == UpdatePhase.ready ||
      phase == UpdatePhase.installing ||
      phase == UpdatePhase.error;

  String get statusText {
    switch (phase) {
      case UpdatePhase.checking:
        return '正在检查更新…';
      case UpdatePhase.downloading:
        return total > 0 ? '正在下载更新包 ${(progress * 100).round()}%' : '正在下载更新包…';
      case UpdatePhase.verifying:
        return '正在校验更新包…';
      case UpdatePhase.ready:
        return message.isNotEmpty ? message : '更新包已下载，可继续安装';
      case UpdatePhase.installing:
        return '正在调起系统安装器…';
      case UpdatePhase.error:
        return message.isNotEmpty ? message : '更新失败';
      case UpdatePhase.available:
        return latestVersion != null ? '发现新版本 v$latestVersion' : '发现新版本';
      default:
        return message;
    }
  }

  void dismiss() {
    if (_busy) return;
    if (phase == UpdatePhase.available ||
        phase == UpdatePhase.error ||
        phase == UpdatePhase.upToDate ||
        (phase == UpdatePhase.ready && !mandatory)) {
      phase = UpdatePhase.idle;
      message = '';
      notifyListeners();
    }
  }

  /// 从系统「安装未知应用」授权页切回应用时：若已获授权则自动继续调起安装器，免去 TV 遥控器再点一次
  Future<void> onAppResumed() async {
    if (_busy || phase != UpdatePhase.ready || readyPath == null) return;
    try {
      final canInstall = await _channel.invokeMethod<bool>('canRequestPackageInstalls') ?? false;
      if (canInstall && phase == UpdatePhase.ready && readyPath != null) {
        await installReady();
      }
    } catch (_) {}
  }

  /// 启动时自动检查：发现新版本只进入 available，由更新确认弹窗等待用户确认/取消，绝不自动下载安装
  Future<void> autoCheck() async {
    if (!hasUsableVersion) return;
    await check(manual: false);
  }

  Future<UpdateManifest> _fetchManifest() async {
    Object? lastErr;
    for (final url in updateManifestEndpoints()) {
      try {
        final res = await http
            .get(Uri.parse(url), headers: const {'Accept': 'application/json'})
            .timeout(const Duration(seconds: 8));
        if (res.statusCode == 200) {
          return parseUpdateManifest(jsonDecode(utf8.decode(res.bodyBytes)));
        }
        lastErr = 'HTTP ${res.statusCode}';
      } catch (e) {
        lastErr = e;
      }
    }
    throw Exception('暂时无法获取更新信息，请检查网络后重试');
  }

  /// 检查更新；返回是否发现可用新版本。失败时写 message，手动检查进入 error 状态
  Future<bool> check({bool manual = false}) async {
    if (_busy) return false;
    if (!hasUsableVersion) {
      message = '开发版不检查更新；正式安装包会自动检查并可一键更新';
      if (manual) notifyListeners();
      return false;
    }
    _busy = true;
    try {
      if (manual) {
        phase = UpdatePhase.checking;
        message = '正在检查更新…';
        notifyListeners();
      }
      final m = await _fetchManifest();
      manifest = m;
      latestVersion = m.version;
      final key = platformKeyForAbi(Abi.current(), isTv: isTv);
      final a = m.platforms[key];
      if (a == null || a.url.isEmpty) {
        phase = UpdatePhase.upToDate;
        message = '当前平台暂无可用更新包（$key）';
        return false;
      }
      final versionNewer = isNewerAppVersion(currentVersion, m.version);
      final codeNewer = currentVersionCode <= 0 || a.versionCode <= 0 || a.versionCode > currentVersionCode;
      if (!versionNewer || !codeNewer) {
        phase = UpdatePhase.upToDate;
        message = '已是最新版本（v${currentVersion.replaceFirst(RegExp(r'^[vV]'), '')}）';
        return false;
      }
      asset = a;
      phase = UpdatePhase.available;
      message = '发现新版本 v${m.version}';
      progress = 0;
      downloaded = 0;
      total = a.size;
      readyPath = null;
      notifyListeners();
      return true;
    } catch (e) {
      asset = null;
      if (manual) {
        phase = UpdatePhase.error;
        message = _friendlyError(e, prefix: '检查更新失败：');
      } else {
        // 启动自动检查失败保持静默（离线 / 网络受限不打扰）
        phase = UpdatePhase.idle;
        message = '';
      }
      return false;
    } finally {
      _busy = false;
    }
  }

  Future<String> _cacheDir() async {
    try {
      final dir = await _channel.invokeMethod<String>('cacheDir');
      if (dir != null && dir.isNotEmpty) return dir;
    } catch (_) {}
    return Directory.systemTemp.path;
  }

  Future<void> _downloadTo(File part, int expectedSize, UpdateAsset a) async {
    final client = http.Client();
    IOSink? sink;
    try {
      final req = http.Request('GET', Uri.parse(a.url.trim()));
      req.headers['Accept'] = '*/*';
      final res = await client.send(req).timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) throw Exception('下载失败：HTTP ${res.statusCode}');
      final contentLen = res.contentLength ?? 0;
      if (expectedSize > 0) {
        total = expectedSize;
      } else if (contentLen > 0) {
        total = contentLen;
      }
      downloaded = 0;
      sink = part.openWrite();
      var lastEmit = 0;
      await for (final chunk in res.stream) {
        sink.add(chunk);
        downloaded += chunk.length;
        if (total > 0) progress = (downloaded / total).clamp(0.0, 1.0);
        final now = DateTime.now().millisecondsSinceEpoch;
        if (now - lastEmit > 150) {
          lastEmit = now;
          notifyListeners();
        }
      }
      await sink.flush();
      await sink.close();
      sink = null;
    } finally {
      try {
        await sink?.close();
      } catch (_) {}
      client.close();
    }
  }

  Future<void> _verifyApk(String path, UpdateAsset a) async {
    try {
      await _channel.invokeMethod('verifyApk', {
        'path': path,
        'expectedPackage': a.package,
        'expectedVersionCode': a.versionCode,
        'expectedSignerSha256': a.signerSha256,
      });
    } on PlatformException catch (e) {
      throw Exception(e.message ?? '更新包校验失败');
    } on MissingPluginException {
      throw Exception('当前环境不支持应用内安装更新');
    }
  }

  Future<void> _launchInstaller(String path) async {
    bool canInstall = true;
    try {
      canInstall = await _channel.invokeMethod<bool>('canRequestPackageInstalls') ?? true;
    } catch (_) {
      canInstall = true;
    }
    if (!canInstall) {
      phase = UpdatePhase.ready;
      message = '已下载更新，请允许「安装未知应用」后继续';
      notifyListeners();
      try {
        await _channel.invokeMethod('openInstallPermissionSettings');
      } catch (_) {}
      return;
    }
    phase = UpdatePhase.installing;
    message = '正在调起系统安装器…';
    notifyListeners();
    try {
      await _channel.invokeMethod('installApk', {'path': path});
    } on PlatformException catch (e) {
      throw Exception(e.message ?? '无法启动系统安装器');
    }
  }

  /// 下载 → 校验（大小 / SHA-256 / 包名 / 版本 / 签名证书指纹）→ 调起系统安装器
  Future<void> downloadAndInstall() async {
    if (_busy) return;
    final a = asset;
    if (a == null) {
      await check(manual: true);
      if (asset == null) return;
      return downloadAndInstall();
    }
    _busy = true;
    try {
      readyPath = null;
      phase = UpdatePhase.downloading;
      progress = 0;
      downloaded = 0;
      total = a.size;
      message = '正在下载更新包…';
      notifyListeners();

      final base = await _cacheDir();
      final dir = Directory('$base/apk');
      if (!await dir.exists()) await dir.create(recursive: true);
      final tag = manifest?.tag ?? 'update';
      final safeTag = tag.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      final abiKey = platformKeyForAbi(Abi.current(), isTv: isTv).replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      final target = File('${dir.path}/vidnest-$safeTag-$abiKey.apk');
      final part = File('${target.path}.part');
      if (await part.exists()) await part.delete();

      Object? lastErr;
      final urls = a.downloadUrls;
      if (urls.isEmpty) throw Exception('更新清单缺少安装包地址');
      for (final url in urls) {
        final attemptAsset = UpdateAsset(
          kind: a.kind, url: url, mirrors: const [], size: a.size, sha256: a.sha256,
          package: a.package, versionCode: a.versionCode, signerSha256: a.signerSha256,
        );
        try {
          await _downloadTo(part, a.size, attemptAsset);
          lastErr = null;
          break;
        } catch (e) {
          lastErr = e;
          try { if (await part.exists()) await part.delete(); } catch (_) {}
        }
      }
      if (lastErr != null) throw lastErr;

      phase = UpdatePhase.verifying;
      message = '正在校验更新包…';
      notifyListeners();
      final size = await part.length();
      if (a.size > 0 && size != a.size) throw Exception('更新包大小不匹配，请重试');
      if (a.sha256.isNotEmpty) {
        final digest = await sha256.bind(part.openRead()).first;
        if (digest.toString().toLowerCase() != a.sha256.toLowerCase()) {
          throw Exception('更新包校验失败（SHA-256 不匹配）');
        }
      }
      if (await target.exists()) await target.delete();
      final verifiedFile = await part.rename(target.path);
      await _verifyApk(verifiedFile.path, a);
      readyPath = verifiedFile.path;
      await _launchInstaller(verifiedFile.path);
    } catch (e) {
      phase = UpdatePhase.error;
      message = _friendlyError(e, prefix: '更新失败：');
      notifyListeners();
    } finally {
      _busy = false;
    }
  }

  /// 已下载但尚未安装（例如刚从「安装未知应用」授权页返回）时继续调起安装器
  Future<void> installReady() async {
    final p = readyPath;
    if (p == null) return;
    _busy = true;
    try {
      await _launchInstaller(p);
    } catch (e) {
      phase = UpdatePhase.error;
      message = _friendlyError(e, prefix: '安装失败：');
      notifyListeners();
    } finally {
      _busy = false;
    }
  }

  String _friendlyError(Object e, {String prefix = ''}) {
    final raw = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '').trim();
    if (raw.contains('TimeoutException')) return '${prefix}下载/请求超时，请检查网络后重试';
    if (raw.contains('SocketException') || raw.contains('Failed host lookup')) return '${prefix}网络连接失败，请检查网络后重试';
    if (raw.contains('ClientException')) return '${prefix}网络连接中断，请重试';
    return '$prefix$raw';
  }
}

/// 更新提示浮层（手机底部卡片 / TV 底部宽卡片）+ 发现新版本确认弹窗：
/// - 发现新版本（available）：弹出居中确认弹窗，可「取消」或「确认更新」；取消后本次不再提示，也不自动下载；
/// - 确认更新后：转入底部进度卡片展示下载 / 校验 / 安装 / 失败重试；
/// - TV 弹窗期间焦点锁在弹窗内：默认聚焦「确认更新」，左右切换按钮、上下与 Tab 不逃逸，返回键等同取消。
class VinUpdateLayer extends StatefulWidget {
  final AppUpdateController controller;
  final Widget child;
  const VinUpdateLayer({super.key, required this.controller, required this.child});

  @override
  State<VinUpdateLayer> createState() => _VinUpdateLayerState();
}

class _VinUpdateLayerState extends State<VinUpdateLayer> with WidgetsBindingObserver {
  final FocusScopeNode _promptScope = FocusScopeNode(debugLabel: 'update-prompt-scope');
  final FocusNode _cancelNode = FocusNode(debugLabel: 'update-cancel');
  final FocusNode _confirmNode = FocusNode(debugLabel: 'update-confirm');
  final FocusScopeNode _cardScope = FocusScopeNode(debugLabel: 'update-card-scope');
  final FocusNode _cardPrimaryNode = FocusNode(debugLabel: 'update-card-primary');
  final FocusNode _cardSecondaryNode = FocusNode(debugLabel: 'update-card-secondary');
  bool _promptShown = false;
  bool _cardModalShown = false;

  AppUpdateController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    c.addListener(_onUpdateChanged);
    _promptShown = c.promptVisible;
    _cardModalShown = c.tvActionModalVisible;
    if (_promptShown) _scheduleFocus();
    if (_cardModalShown) _scheduleCardFocus();
  }

  @override
  void didUpdateWidget(covariant VinUpdateLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onUpdateChanged);
      widget.controller.addListener(_onUpdateChanged);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    c.removeListener(_onUpdateChanged);
    _promptScope.dispose();
    _cancelNode.dispose();
    _confirmNode.dispose();
    _cardScope.dispose();
    _cardPrimaryNode.dispose();
    _cardSecondaryNode.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(c.onAppResumed().then((_) {
        if (mounted && c.tvActionModalVisible) _scheduleCardFocus();
      }));
      if (c.tvActionModalVisible) _scheduleCardFocus();
    }
  }

  void _onUpdateChanged() {
    final visible = c.promptVisible;
    if (visible != _promptShown) {
      _promptShown = visible;
      if (visible) _scheduleFocus();
    }
    final cardModal = c.tvActionModalVisible;
    if (cardModal != _cardModalShown) {
      _cardModalShown = cardModal;
      if (cardModal) _scheduleCardFocus();
    }
  }

  void _scheduleFocus() {
    if (!c.isTv) return; // 手机触屏不强求焦点；TV 必须把焦点抓到弹窗主按钮上
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !c.promptVisible) return;
      _confirmNode.requestFocus();
    });
  }

  void _scheduleCardFocus() {
    if (!c.isTv) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !c.tvActionModalVisible) return;
      _cardPrimaryNode.requestFocus();
    });
  }

  void _cancel() {
    if (!c.promptVisible) return;
    c.dismiss();
  }

  void _confirm() {
    if (!c.promptVisible) return;
    unawaited(c.downloadAndInstall());
  }

  KeyEventResult _onPromptKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final key = e.logicalKey;
    if (key == LogicalKeyboardKey.goBack || key == LogicalKeyboardKey.escape) {
      c.lastBackConsumedMs = DateTime.now().millisecondsSinceEpoch;
      _cancel();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      _cancelNode.requestFocus();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _confirmNode.requestFocus();
      return KeyEventResult.handled;
    }
    // 上下方向键留在当前按钮，不让焦点跑到弹窗外
    if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.tab) {
      final toCancel = _confirmNode.hasFocus || !_cancelNode.hasFocus;
      (toCancel ? _cancelNode : _confirmNode).requestFocus();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _onCardKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent || !c.tvActionModalVisible) return KeyEventResult.ignored;
    final key = e.logicalKey;
    if (key == LogicalKeyboardKey.goBack || key == LogicalKeyboardKey.escape) {
      c.lastBackConsumedMs = DateTime.now().millisecondsSinceEpoch;
      c.dismiss();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      _cardPrimaryNode.requestFocus();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      if (_cardSecondaryNode.canRequestFocus) _cardSecondaryNode.requestFocus();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.tab) {
      final toSec = _cardPrimaryNode.hasFocus && _cardSecondaryNode.canRequestFocus;
      (toSec ? _cardSecondaryNode : _cardPrimaryNode).requestFocus();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Widget _buildCard() {
    final tv = c.isTv;
    final card = _UpdateCard(
      controller: c,
      primaryNode: tv ? _cardPrimaryNode : null,
      secondaryNode: tv ? _cardSecondaryNode : null,
    );
    final positioned = Positioned(
      left: tv ? 0 : 12,
      right: tv ? 0 : 12,
      bottom: tv ? 28 : 12,
      child: Material(
        type: MaterialType.transparency,
        child: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: tv ? 720 : 480),
              child: card,
            ),
          ),
        ),
      ),
    );
    if (!c.tvActionModalVisible) return positioned;
    return Positioned.fill(
      child: FocusScope(
        node: _cardScope,
        autofocus: true,
        onKeyEvent: _onCardKey,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ModalBarrier(dismissible: false, color: Colors.black.withValues(alpha: 0.42)),
            positioned,
          ],
        ),
      ),
    );
  }

  Widget _buildPrompt(BuildContext context) {
    final tv = c.isTv;
    final latest = (c.latestVersion ?? '').replaceFirst(RegExp(r'^[vV]'), '');
    final current = c.currentVersion.replaceFirst(RegExp(r'^[vV]'), '');
    final bytes = c.asset?.size ?? c.total;
    final sizeText = bytes > 0 ? '${(bytes / 1048576).toStringAsFixed(1)} MB' : '';
    final title = latest.isNotEmpty ? '发现新版本 v$latest' : '发现新版本';
    // 与 TV 退出确认弹窗同一视觉语言：必须包在 Material(transparency) 内，避免 MaterialApp.builder 下文字出现黄色双下划线
    return Positioned.fill(
      child: Material(
        type: MaterialType.transparency,
        child: FocusScope(
          node: _promptScope,
          onKeyEvent: _onPromptKey,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ModalBarrier(dismissible: false, color: Colors.black.withValues(alpha: 0.58)),
              SafeArea(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0.94, end: 1.0),
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      builder: (context, s, ch) => Transform.scale(scale: s, child: ch),
                      child: Container(
                        width: tv ? 360 : 340,
                        padding: EdgeInsets.fromLTRB(tv ? 24 : 22, tv ? 22 : 20, tv ? 24 : 22, tv ? 22 : 20),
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
                            Text(title,
                                textAlign: TextAlign.center,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: Colors.white, fontSize: tv ? 18 : 17, fontWeight: FontWeight.w700, height: 1.25, decoration: TextDecoration.none)),
                            if (current.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Text('当前版本 v$current${sizeText.isEmpty ? '' : ' · 更新包 $sizeText'}',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: Colors.white.withValues(alpha: 0.74), fontSize: tv ? 13 : 12, height: 1.4, decoration: TextDecoration.none)),
                            ],
                            const SizedBox(height: 8),
                            Text(
                              c.mandatory
                                  ? '此版本为必要更新，更新不会丢失本地配置、媒体库与播放记录。'
                                  : '建议在 Wi-Fi 环境下更新，不会丢失本地配置与播放记录。',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Colors.white.withValues(alpha: 0.58), fontSize: tv ? 12 : 11.5, height: 1.45, decoration: TextDecoration.none),
                            ),
                            SizedBox(height: tv ? 22 : 20),
                            Row(
                              children: [
                                Expanded(
                                  child: _PromptButton(
                                    focusNode: _cancelNode, label: '取消', primary: false, tv: tv, onTap: _cancel,
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: _PromptButton(
                                    focusNode: _confirmNode, label: '确认更新', primary: true, tv: tv, onTap: _confirm,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        final prompt = c.promptVisible;
        final tvCardModal = c.tvActionModalVisible;
        final blockBg = prompt || tvCardModal;
        return Stack(
          fit: StackFit.expand,
          children: [
            // 底层页面在弹窗/可操作更新卡片期间既不可点也不可聚焦；始终保持同一包裹层级避免重建 Navigator
            ExcludeFocus(
              excluding: blockBg,
              child: IgnorePointer(ignoring: blockBg, child: widget.child),
            ),
            if (c.showLayer) _buildCard(),
            if (prompt) _buildPrompt(context),
          ],
        );
      },
    );
  }
}

bool _isUpdatePromptActivateKey(LogicalKeyboardKey k) =>
    k == LogicalKeyboardKey.select ||
    k == LogicalKeyboardKey.enter ||
    k == LogicalKeyboardKey.numpadEnter ||
    k == LogicalKeyboardKey.space ||
    k == LogicalKeyboardKey.gameButtonA;

/// 更新确认弹窗按钮：与退出确认弹窗同款胶囊样式（取消灰底 / 确认祖母绿，聚焦白细描边 + 1.04 缩放 + 柔光晕）
class _PromptButton extends StatelessWidget {
  final FocusNode focusNode;
  final String label;
  final bool primary;
  final bool tv;
  final VoidCallback onTap;
  const _PromptButton({required this.focusNode, required this.label, required this.primary, required this.tv, required this.onTap});

  @override
  Widget build(BuildContext context) {
    const green = Color(0xFF00B574);
    const greenFocus = Color(0xFF00C67B);
    return Focus(
      focusNode: focusNode,
      onKeyEvent: (node, e) {
        if (e is KeyDownEvent && _isUpdatePromptActivateKey(e.logicalKey)) {
          onTap();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: ListenableBuilder(
        listenable: focusNode,
        builder: (context, _) {
          final focused = focusNode.hasFocus;
          final bg = primary
              ? (focused ? greenFocus : green)
              : (focused ? const Color(0xFF4D525C) : const Color(0xFF363942));
          final border = focused ? Colors.white.withValues(alpha: 0.9) : Colors.transparent;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: AnimatedScale(
              scale: focused ? 1.04 : 1.0,
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: border, width: focused ? 1.6 : 1),
                  boxShadow: focused ? [BoxShadow(color: (primary ? green : Colors.black).withValues(alpha: 0.32), blurRadius: 16)] : null,
                ),
                child: Text(label, style: TextStyle(color: Colors.white, fontSize: tv ? 14.5 : 14, fontWeight: primary || focused ? FontWeight.w700 : FontWeight.w600)),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _UpdateCard extends StatelessWidget {
  final AppUpdateController controller;
  final FocusNode? primaryNode;
  final FocusNode? secondaryNode;
  const _UpdateCard({required this.controller, this.primaryNode, this.secondaryNode});

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final accent = const Color(0xFF00B574);
    final isError = c.phase == UpdatePhase.error;
    final isAvailable = c.phase == UpdatePhase.available;
    final isReady = c.phase == UpdatePhase.ready;
    final busy = c.phase == UpdatePhase.downloading || c.phase == UpdatePhase.verifying || c.phase == UpdatePhase.installing;
    return Material(
      color: const Color(0xF2161D26),
      elevation: 18,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.fromLTRB(18, 14, 16, 14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(isError ? Icons.error_outline_rounded : Icons.system_update_rounded,
                    color: isError ? const Color(0xFFFF8178) : accent, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isAvailable && c.latestVersion != null ? '发现新版本 v${c.latestVersion}' : '应用更新',
                    style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              c.statusText,
              style: TextStyle(color: isError ? const Color(0xFFFF9B95) : const Color(0xFFB8C4D4), fontSize: 12.5, height: 1.5),
            ),
            if (busy || (c.phase == UpdatePhase.downloading && c.total > 0)) ...[
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  minHeight: 5,
                  value: c.total > 0 ? c.progress.clamp(0.0, 1.0) : null,
                  backgroundColor: Colors.white.withValues(alpha: 0.1),
                  valueColor: AlwaysStoppedAnimation<Color>(accent),
                ),
              ),
            ],
            if (!c.isTv) ...[
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (isError) ...[
                    TextButton(
                      onPressed: () {
                        if (c.asset != null) {
                          unawaited(c.downloadAndInstall());
                        } else {
                          unawaited(c.check(manual: true));
                        }
                      },
                      child: const Text('重试'),
                    ),
                    TextButton(onPressed: c.dismiss, child: const Text('关闭')),
                  ] else if (isReady) ...[
                    if (!c.mandatory) TextButton(onPressed: c.dismiss, child: const Text('稍后')),
                    const SizedBox(width: 4),
                    FilledButton(
                      onPressed: () => unawaited(c.installReady()),
                      style: FilledButton.styleFrom(backgroundColor: accent, foregroundColor: Colors.white),
                      child: const Text('立即安装'),
                    ),
                  ] else if (isAvailable) ...[
                    if (!c.mandatory) TextButton(onPressed: c.dismiss, child: const Text('稍后')),
                    const SizedBox(width: 4),
                    FilledButton(
                      onPressed: () => unawaited(c.downloadAndInstall()),
                      style: FilledButton.styleFrom(backgroundColor: accent, foregroundColor: Colors.white),
                      child: const Text('立即更新'),
                    ),
                  ],
                ],
              ),
            ] else if ((isError || isReady) && primaryNode != null && secondaryNode != null) ...[
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (isError) ...[
                    SizedBox(
                      width: 124,
                      child: _PromptButton(
                        focusNode: primaryNode!,
                        label: '重试',
                        primary: true,
                        tv: true,
                        onTap: () {
                          if (c.asset != null) {
                            unawaited(c.downloadAndInstall());
                          } else {
                            unawaited(c.check(manual: true));
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 108,
                      child: _PromptButton(
                        focusNode: secondaryNode!,
                        label: '关闭',
                        primary: false,
                        tv: true,
                        onTap: c.dismiss,
                      ),
                    ),
                  ] else if (isReady) ...[
                    SizedBox(
                      width: 136,
                      child: _PromptButton(
                        focusNode: primaryNode!,
                        label: '继续安装',
                        primary: true,
                        tv: true,
                        onTap: () => unawaited(c.installReady()),
                      ),
                    ),
                    if (!c.mandatory) ...[
                      const SizedBox(width: 12),
                      SizedBox(
                        width: 108,
                        child: _PromptButton(
                          focusNode: secondaryNode!,
                          label: '稍后',
                          primary: false,
                          tv: true,
                          onTap: c.dismiss,
                        ),
                      ),
                    ],
                  ],
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
