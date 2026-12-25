import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:vidnest_core/vidnest_core.dart';

class _SlowServers implements MediaServerGateway {
  int running = 0;
  int maxConcurrent = 0;
  final Completer<void> gate = Completer<void>();

  @override
  Future<LibraryImport> importLibrary(MediaServer ms) async {
    running++;
    if (running > maxConcurrent) maxConcurrent = running;
    try {
      await gate.future.timeout(const Duration(seconds: 2), onTimeout: () {});
      return LibraryImport(server: ms, items: const []);
    } finally {
      running--;
    }
  }

  @override
  Future<StreamTicket> streamTicket(MediaServer ms, LibraryItem item) async => StreamTicket(url: '', headers: const {});
  @override
  Future<ServerProbeInfo> test(MediaServer ms) async =>
      const ServerProbeInfo(protocol: 'emby', product: 'Emby', version: '', serverName: '', folders: 0, protocolInfo: '');
}

class _NoopStorage implements StorageGateway {
  @override
  Future<int> test(FileSource source) async => 0;
  @override
  Future<List<LibraryItem>> scan(FileSource source) async => const [];
  @override
  Future<StreamTicket> streamTicket(FileSource source, LibraryItem item) async => StreamTicket(url: '', headers: const {});
}

void main() {
  test('Preferences 不再包含 sourceFilter，避免手机端同步覆盖桌面 Web 的首页来源过滤', () {
    final p = Preferences(srvActiveServer: 'm1');
    final j = p.toJson();
    expect(j.containsKey('sourceFilter'), isFalse);
    expect(j['srvActiveServer'], 'm1');
    // 即使云端 preferences 带来 sourceFilter（Web 写入），Flutter 也不存也不回传
    final roundTrip = Preferences.fromJson({...j, 'sourceFilter': 'server:web1'}).toJson();
    expect(roundTrip.containsKey('sourceFilter'), isFalse);
    expect(roundTrip['srvActiveServer'], 'm1');
    expect(jsonEncode(roundTrip), isNot(contains('sourceFilter')));
  });

  test('refreshServer 有并发锁：导入进行中再次刷新抛 StateError，批量刷新不并发重叠', () async {
    final gw = _SlowServers();
    final state = VidNestAppState(
      storage: AppStorage(MemoryStore()),
      servers: gw,
      storageGateway: _NoopStorage(),
    );
    await state.init();
    final ms1 = MediaServer(id: 'm1', name: 'S1', kind: ServerKind.emby, host: '127.0.0.1', port: 8096, scheme: 'http');
    final ms2 = MediaServer(id: 'm2', name: 'S2', kind: ServerKind.emby, host: '127.0.0.1', port: 8096, scheme: 'http');
    state.cfg.mediaServers.addAll([ms1, ms2]);
    state.cfg.preferences.srvActiveServer = 'm2';

    final f1 = state.refreshServer(ms1);
    expect(state.importing, isTrue);
    await expectLater(state.refreshServer(ms2), throwsA(isA<StateError>()));
    await expectLater(state.refreshAllServers(), throwsA(isA<StateError>()));
    gw.gate.complete();
    await f1;
    expect(state.importing, isFalse);
    expect(gw.maxConcurrent, 1);

    await state.deleteServers(['m2']);
    expect(state.cfg.preferences.srvActiveServer, isEmpty);
    expect(state.cfg.mediaServers.map((m) => m.id), ['m1']);
  });
}
