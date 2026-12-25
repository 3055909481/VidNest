// 局域网自动发现 VidNest 服务器：UDP 广播探测（默认端口 41234），服务端回复名称/版本/HTTP 端口。
// 电视/手机端无需手动输入 IP，点选发现到的服务器即可。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'models.dart';

const int lanDiscoveryPort = 41234;
const String lanProbePayload = '{"vidnest":"discover","v":1}';

class LanServer {
  final String name;
  final String url;
  final String address;
  final int port;
  final String version;
  final bool authRequired;

  const LanServer({
    required this.name,
    required this.url,
    required this.address,
    required this.port,
    this.version = '',
    this.authRequired = true,
  });

  @override
  String toString() => '$name ($url)';
}

/// 解析服务端发现应答；非 VidNest 应答或格式错误返回 null（便于单测）
LanServer? parseLanDiscoveryReply(List<int> data, String fromAddress) {
  try {
    final j = jsonDecode(utf8.decode(data, allowMalformed: true));
    if (j is! Map) return null;
    if (j['service'] != 'vidnest' || j['type'] != 'discovery_response') return null;
    final port = asInt(j['http_port'], 8080);
    if (port <= 0 || port > 65535) return null;
    final scheme = str(j['scheme'], 'http') == 'https' ? 'https' : 'http';
    final address = fromAddress.trim();
    if (address.isEmpty) return null;
    final host = address.contains(':') ? '[$address]' : address;
    final rawName = str(j['name']).trim();
    return LanServer(
      name: rawName.isEmpty ? 'VidNest 服务端' : rawName,
      url: '$scheme://$host:$port',
      address: address,
      port: port,
      version: str(j['version']),
      authRequired: asBool(j['auth_required'], true),
    );
  } catch (_) {
    return null;
  }
}

Future<List<InternetAddress>> _defaultProbeTargets() async {
  final out = <String>{'255.255.255.255'};
  try {
    final ifaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
      includeLinkLocal: false,
    );
    for (final i in ifaces) {
      for (final a in i.addresses) {
        final parts = a.address.split('.');
        // 常见家庭局域网均为 /24，补发子网广播提高某些 Android 设备上的到达率
        if (parts.length == 4) out.add('${parts[0]}.${parts[1]}.${parts[2]}.255');
      }
    }
  } catch (_) {
    // 无法枚举网卡时仅发受限广播
  }
  return out.map(InternetAddress.new).toList();
}

/// 在局域网广播探测并收集 VidNest 服务端（严格有界返回已发现列表，任何异常/网卡枚举挂起都不抛错不卡死）
Future<List<LanServer>> discoverLanServers({
  int udpPort = lanDiscoveryPort,
  Duration timeout = const Duration(milliseconds: 1800),
  List<InternetAddress>? targets,
}) async {
  final found = <String, LanServer>{};
  RawDatagramSocket? sock;
  StreamSubscription<RawSocketEvent>? sub;
  final timers = <Timer>[];
  try {
    // 整体硬超时兜底：加上 2 秒网卡枚举余量上限，超过即完成返回已收集到的服务端
    return await Future<List<LanServer>>.sync(() async {
      sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0, reuseAddress: true)
          .timeout(const Duration(seconds: 2), onTimeout: () => throw TimeoutException('bind timeout'));
      final s = sock!;
      s.broadcastEnabled = true;
      final probe = utf8.encode(lanProbePayload);
      sub = s.listen((event) {
        if (event != RawSocketEvent.read) return;
        Datagram? dg;
        try {
          while ((dg = s.receive()) != null) {
            final server = parseLanDiscoveryReply(dg!.data, dg.address.address);
            if (server != null) found[server.url] = server;
          }
        } catch (_) {}
      });

      // 网卡枚举加独立超时，防止部分 Android TV 虚拟网卡列表卡住而永远走不到超时计时器
      final effectiveTargets = targets ??
          await _defaultProbeTargets().timeout(
            const Duration(milliseconds: 700),
            onTimeout: () => [InternetAddress('255.255.255.255')],
          );
      void sendProbe() {
        if (sock == null) return;
        for (final t in effectiveTargets) {
          try {
            s.send(probe, t, udpPort);
          } catch (_) {}
        }
      }

      sendProbe();
      timers.add(Timer(const Duration(milliseconds: 550), sendProbe));
      timers.add(Timer(const Duration(milliseconds: 1100), sendProbe));
      await Future<void>.delayed(timeout);
      final list = found.values.toList()..sort((a, b) => a.name.compareTo(b.name));
      return list;
    }).timeout(timeout + const Duration(seconds: 2), onTimeout: () {
      final list = found.values.toList()..sort((a, b) => a.name.compareTo(b.name));
      return list;
    });
  } catch (_) {
    final list = found.values.toList()..sort((a, b) => a.name.compareTo(b.name));
    return list;
  } finally {
    for (final t in timers) {
      t.cancel();
    }
    try {
      await sub?.cancel();
    } catch (_) {}
    try {
      sock?.close();
    } catch (_) {}
  }
}

/// 判断服务端地址是否是回环/本机地址（TV 上用 127.0.0.1 会指向电视自身，手机扫码无法打开）
bool isLoopbackServerUrl(String url) {
  final trimmed = url.trim();
  if (trimmed.isEmpty) return true;
  final uri = Uri.tryParse(trimmed.contains('://') ? trimmed : 'http://$trimmed');
  final host = (uri?.host ?? '').toLowerCase();
  return host.isEmpty || host == 'localhost' || host == '127.0.0.1' || host == '0.0.0.0' || host == '::1' || host == '::';
}
