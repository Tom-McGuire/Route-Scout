import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:network_suite_shared/network_suite_shared_core.dart';
import 'package:route_scout/cli/route_scout_cli_runner.dart';
import 'package:route_scout/data/services/arp_service.dart';
import 'package:route_scout/data/services/icmp_service.dart';
import 'package:route_scout/data/services/inter_app_ipc_service.dart';
import 'package:route_scout/data/services/traceroute_service.dart';
import 'package:route_scout/domain/models/cancellation_token.dart';
import 'package:route_scout/domain/models/network_adapter_info.dart';
import 'package:route_scout/domain/models/stp_port_info.dart';
import 'package:route_scout/domain/models/switch_discovery_info.dart';
import 'package:route_scout/domain/models/trace_hop.dart';
import 'package:route_scout/domain/models/trace_result.dart';

class _FakeIcmpService extends IcmpService {
  @override
  Future<IcmpPingResult> pingHost(
    String ip, {
    int timeoutMs = 400,
    String? sourceIp,
    CancellationToken? cancelToken,
  }) async {
    return IcmpPingResult(ip: ip, reachable: true, rttMs: 1.5, ttl: 64);
  }

  @override
  Future<List<String>> sweepActiveHosts(
    List<String> targetIps, {
    int concurrency = 16,
    int timeoutMs = 350,
    String? sourceIp,
    CancellationToken? cancelToken,
    void Function(int completed, int total, String currentIp, bool reached)?
    onProgress,
  }) async {
    return targetIps;
  }
}

class _FakeTracerouteService extends TracerouteService {
  @override
  Future<TraceResult> traceTarget(
    String targetIp, {
    int maxHops = 15,
    int timeoutMs = 1000,
    String? sourceIp,
    CancellationToken? cancelToken,
    void Function(TraceHop hop)? onHopDiscovered,
  }) async {
    final hop = TraceHop(depth: 1, ip: targetIp, rttMs: 1.2);
    onHopDiscovered?.call(hop);
    return TraceResult(
      targetIp: targetIp,
      hops: [hop],
      isReachable: true,
      finalRttMs: 1.2,
      completedAt: DateTime.now().toUtc(),
    );
  }
}

class _FakeArpService extends ArpService {
  @override
  Future<Map<String, ArpCacheEntry>> readSystemArpCache() async => const {};
}

void main() {
  final fakeAdapter = NetworkAdapterInfo(
    id: 'eth0',
    name: 'eth0',
    ipAddress: '10.0.2.100',
    prefixLength: 24,
    subnetCidr: '10.0.2.0/24',
    gatewayIp: '10.0.2.1',
  );

  group('RouteScoutCliRunner headless commands', () {
    test('version and capabilities emit valid SuiteCliEnvelope JSON', () async {
      final out = StringBuffer();
      final err = StringBuffer();
      final runner = RouteScoutCliRunner(
        icmpService: _FakeIcmpService(),
        tracerouteService: _FakeTracerouteService(),
        arpService: _FakeArpService(),
        adaptersProvider: () async => [fakeAdapter],
        outSink: out,
        errSink: err,
        hasTerminal: false,
      );

      final code = await runner.run(['version', '--json']);
      expect(code, SuiteExitCode.ok);
      final verJson = jsonDecode(out.toString()) as Map<String, dynamic>;
      expect(verJson['ok'], isTrue);
      expect(verJson['appId'], 'route-scout');
      expect((verJson['data'] as Map)['defaultControlPort'], 44101);

      out.clear();
      final capCode = await runner.run(['capabilities', '--json']);
      expect(capCode, SuiteExitCode.ok);
      final capJson = jsonDecode(out.toString()) as Map<String, dynamic>;
      final cmdNames = ((capJson['data'] as Map)['commands'] as List)
          .map((c) => (c as Map)['name'])
          .toSet();
      expect(
        cmdNames,
        containsAll(['version', 'capabilities', 'adapters', 'trace', 'ping', 'baseline', 'clear', 'gui']),
      );
    });

    test('ping returns RTT stats in JSON envelope', () async {
      final out = StringBuffer();
      final runner = RouteScoutCliRunner(
        icmpService: _FakeIcmpService(),
        tracerouteService: _FakeTracerouteService(),
        arpService: _FakeArpService(),
        adaptersProvider: () async => [fakeAdapter],
        outSink: out,
        errSink: StringBuffer(),
        hasTerminal: false,
      );

      final code = await runner.run(['ping', '--target', '10.0.2.1', '--count', '2', '--json']);
      expect(code, SuiteExitCode.ok);
      final payload = jsonDecode(out.toString()) as Map<String, dynamic>;
      final data = payload['data'] as Map<String, dynamic>;
      expect(data['reachable'], isTrue);
      expect(data['sent'], 2);
      expect(data['received'], 2);
      expect(data['avgRttMs'], 1.5);
    });

    test('trace passes --snmp-port 1161 and reports stpRootId and blockingEdges', () async {
      int? capturedPort;
      String? capturedCommunity;

      final out = StringBuffer();
      final runner = RouteScoutCliRunner(
        icmpService: _FakeIcmpService(),
        tracerouteService: _FakeTracerouteService(),
        arpService: _FakeArpService(),
        adaptersProvider: () async => [fakeAdapter],
        snmpDiscoverer: ({
          required String targetIp,
          required String community,
          required int port,
        }) async {
          capturedPort = port;
          capturedCommunity = community;
          return SwitchDiscoveryResult(
            switchIp: targetIp,
            sysName: 'Mock-Core-Switch',
            stpBridgeMac: 'AA:BB:CC:DD:EE:01',
            stpPriority: 4096,
            stpDesignatedRootId: '4096:AA:BB:CC:DD:EE:01',
            stpDesignatedRootMac: 'AA:BB:CC:DD:EE:01',
            stpRootCost: 0,
            stpPorts: const [
              StpPortInfo(
                bridgePort: 1,
                ifIndex: 1,
                interfaceName: 'Gi1/0/1',
                state: StpPortState.forwarding,
              ),
            ],
          );
        },
        outSink: out,
        errSink: StringBuffer(),
        hasTerminal: false,
      );

      final code = await runner.run([
        'trace',
        '--target',
        '10.0.2.1',
        '--snmp-community',
        'lab-ro',
        '--snmp-port',
        '1161',
        '--json',
      ]);
      expect(code, SuiteExitCode.ok);
      expect(capturedPort, 1161);
      expect(capturedCommunity, 'lab-ro');

      final payload = jsonDecode(out.toString()) as Map<String, dynamic>;
      final data = payload['data'] as Map<String, dynamic>;
      expect(data['stpRootId'], isNotNull);
      expect(data['stpRootChanged'], isFalse);
      expect(data['blockingEdges'], isA<List>());
      expect(data['vlanMismatches'], isA<List>());
    });

    test('baseline save & diff detects STP root bridge change via --snmp-port 1161', () async {
      final tmpDir = await Directory.systemTemp.createTemp('route_scout_cli_test_');
      addTearDown(() => tmpDir.delete(recursive: true));
      final baselinePath = '${tmpDir.path}/baseline.json';

      var rootMac = 'AA:BB:CC:DD:EE:01';
      var rootCost = 0;

      RouteScoutCliRunner makeRunner(StringBuffer out) => RouteScoutCliRunner(
            icmpService: _FakeIcmpService(),
            tracerouteService: _FakeTracerouteService(),
            arpService: _FakeArpService(),
            adaptersProvider: () async => [fakeAdapter],
            snmpDiscoverer: ({
              required String targetIp,
              required String community,
              required int port,
            }) async {
              expect(port, 1161);
              return SwitchDiscoveryResult(
                switchIp: targetIp,
                sysName: 'Mock-Core-Switch',
                stpBridgeMac: 'AA:BB:CC:DD:EE:01',
                stpPriority: rootCost == 0 ? 4096 : 32768,
                stpDesignatedRootId:
                    '${rootCost == 0 ? 4096 : 4096}:$rootMac',
                stpDesignatedRootMac: rootMac,
                stpRootCost: rootCost,
              );
            },
            outSink: out,
            errSink: StringBuffer(),
            hasTerminal: false,
          );

      // 1. Save baseline with original root
      final saveOut = StringBuffer();
      final saveCode = await makeRunner(saveOut).run([
        'baseline',
        'save',
        '--name',
        'Pre-Show',
        '--file',
        baselinePath,
        '--target',
        '10.0.2.1',
        '--snmp-community',
        'public',
        '--snmp-port',
        '1161',
        '--json',
      ]);
      expect(saveCode, SuiteExitCode.ok);
      expect(File(baselinePath).existsSync(), isTrue);

      // 2. Inject STP root change fault and run baseline diff
      rootMac = 'AA:BB:CC:DD:EE:99';
      rootCost = 20000;

      final diffOut = StringBuffer();
      final diffCode = await makeRunner(diffOut).run([
        'baseline',
        'diff',
        '--baseline',
        baselinePath,
        '--target',
        '10.0.2.1',
        '--snmp-community',
        'public',
        '--snmp-port',
        '1161',
        '--json',
      ]);
      expect(diffCode, SuiteExitCode.ok);
      final diffData =
          (jsonDecode(diffOut.toString()) as Map<String, dynamic>)['data']
              as Map<String, dynamic>;
      expect(diffData['stpRootChanged'], isTrue);
      expect(diffData['hasDrift'], isTrue);
      expect(diffData['blockingEdges'], isA<List>());
      expect(diffData['vlanMismatches'], isA<List>());
    });

    test('zoned print() output is redirected to stderr so stdout stays pure JSON (Issue #17)', () async {
      final out = StringBuffer();
      final err = StringBuffer();
      final runner = RouteScoutCliRunner(
        icmpService: _FakeIcmpService(),
        tracerouteService: _FakeTracerouteService(),
        arpService: _FakeArpService(),
        adaptersProvider: () async => [fakeAdapter],
        snmpDiscoverer: ({
          required String targetIp,
          required String community,
          required int port,
        }) async {
          // Simulate dart_snmp / third-party package:logging print() calls
          // ignore: avoid_print
          print('INFO: 2026-12-30 10:51:31.598470: Snmp v2c session initialized.');
          // ignore: avoid_print
          print('INFO: 2026-12-30 10:51:31.902226: Socket on $targetIp:$port closed.');
          return SwitchDiscoveryResult(
            switchIp: targetIp,
            sysName: 'Mock-Switch',
          );
        },
        outSink: out,
        errSink: err,
        hasTerminal: false,
      );

      final code = await runner.run([
        'trace',
        '--target',
        '10.0.2.1',
        '--snmp-community',
        'public',
        '--snmp-port',
        '1161',
        '--json',
      ]);
      expect(code, SuiteExitCode.ok);

      // stdout must parse cleanly as a single valid JSON object with no INFO lines
      final stdoutText = out.toString().trim();
      expect(stdoutText.startsWith('{'), isTrue);
      expect(stdoutText, isNot(contains('INFO:')));
      final decoded = jsonDecode(stdoutText) as Map<String, dynamic>;
      expect(decoded['ok'], isTrue);

      // Stray print() lines must be routed to stderr
      expect(err.toString(), contains('Snmp v2c session initialized.'));
    });
  });

  group('SuiteControlServer dual-protocol & legacy IPC compatibility', () {
    test('serves HTTP --connect commands and legacy raw-TCP JSON on the same port', () async {
      final legacyCompleter = Completer<Map<String, dynamic>>();
      var cleared = false;

      final server = SuiteControlServer(
        appId: 'route-scout',
        version: 'v0.9.0.Beta',
        port: 0,
        mode: 'gui',
        onStatus: () => {'nodeCount': 4, 'isScanning': false},
        onLegacyTcpJson: (payload) {
          if (!legacyCompleter.isCompleted) {
            legacyCompleter.complete(payload);
          }
        },
        onAction: (action, params) {
          if (action == 'clear') {
            cleared = true;
            return {'cleared': true};
          }
          throw ArgumentError('Unknown action: $action');
        },
      );
      final boundPort = await server.start();
      addTearDown(server.stop);

      // 1. Legacy raw-TCP JSON handoff from ARP Scout
      final delivered = await InterAppIpcService.sendCommand(
        port: boundPort,
        payload: {'target': '10.10.10.1', 'autoStart': true},
      );
      expect(delivered, isTrue);
      final received = await legacyCompleter.future.timeout(
        const Duration(seconds: 2),
      );
      expect(received['target'], '10.10.10.1');
      expect(received['autoStart'], isTrue);

      // 2. HTTP SuiteControlServer --connect gui status & clear
      final statusOut = StringBuffer();
      final cli = RouteScoutCliRunner(
        outSink: statusOut,
        errSink: StringBuffer(),
        hasTerminal: false,
      );
      final statusCode = await cli.run([
        '--control-port',
        '$boundPort',
        'gui',
        'status',
        '--json',
      ]);
      expect(statusCode, SuiteExitCode.ok);
      final statusData =
          (jsonDecode(statusOut.toString()) as Map<String, dynamic>)['data']
              as Map<String, dynamic>;
      expect(statusData['nodeCount'], 4);

      final clearOut = StringBuffer();
      final clearCli = RouteScoutCliRunner(
        outSink: clearOut,
        errSink: StringBuffer(),
        hasTerminal: false,
      );
      final clearCode = await clearCli.run([
        '--connect',
        '--control-port',
        '$boundPort',
        'clear',
        '--json',
      ]);
      expect(clearCode, SuiteExitCode.ok);
      expect(cleared, isTrue);
    });
  });
}
