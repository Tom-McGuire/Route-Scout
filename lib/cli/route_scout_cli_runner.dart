import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:network_suite_shared/network_suite_shared_core.dart';

import '../core/constants.dart';
import '../data/repositories/topology_repository.dart';
import '../data/services/arp_service.dart';
import '../data/services/baseline_storage_service.dart';
import '../data/services/export_service.dart';
import '../data/services/icmp_service.dart';
import '../data/services/network_adapter_service.dart';
import '../data/services/shared_device_service.dart';
import '../data/services/snmp_switch_service.dart';
import '../data/services/topology_diff_engine.dart';
import '../data/services/traceroute_service.dart';
import '../domain/models/network_adapter_info.dart';
import '../domain/models/network_edge.dart';
import '../domain/models/network_node.dart';
import '../domain/models/switch_discovery_info.dart';
import '../domain/models/topology_diff_result.dart';
import '../domain/models/topology_snapshot.dart';
import '../domain/models/trace_hop.dart';
import '../domain/models/trace_result.dart';

/// Callback signature for SNMPv2c switch topology discovery (injectable in tests).
typedef SnmpDiscoverCallback = Future<SwitchDiscoveryResult> Function({
  required String targetIp,
  required String community,
  required int port,
});

/// Callback signature for enumerating local IPv4 adapters (injectable in tests).
typedef AdaptersProvider = Future<List<NetworkAdapterInfo>> Function();

/// Pure-Dart CLI runner for `route_scout_cli` (zero Flutter imports).
class RouteScoutCliRunner extends SuiteCliRunner {
  RouteScoutCliRunner({
    IcmpService? icmpService,
    TracerouteService? tracerouteService,
    ArpService? arpService,
    SnmpDiscoverCallback? snmpDiscoverer,
    AdaptersProvider? adaptersProvider,
    this.runtimeRegistry,
    super.outSink,
    super.errSink,
    super.hasTerminal,
    super.environment,
    super.onShutdown,
  }) : _errSinkForPrint = errSink ?? stderr,
       _icmpService = icmpService ?? IcmpService(),
       _tracerouteService = tracerouteService ?? TracerouteService(),
       _arpService = arpService ?? ArpService(),
       _snmpDiscoverer =
           snmpDiscoverer ??
           (({
             required String targetIp,
             required String community,
             required int port,
           }) => SnmpSwitchService.discoverSwitchTopology(
             targetIp: targetIp,
             community: community,
             port: port,
           )),
       _adaptersProvider =
           adaptersProvider ?? NetworkAdapterService.getAvailableAdapters,
       super(
         appId: 'route-scout',
         appName: 'Route Scout',
         version: AppConstants.appVersion,
         executableName: 'route_scout_cli',
         description:
             'Headless & GUI-connected multi-hop traceroute, SNMPv2c switch topology, and STP/VLAN baseline diff worker.',
         defaultControlPort: SuiteControlPorts.routeScout,
         supportedModes: const ['headless', 'connect'],
       ) {
    addCommand(_AdaptersCommand());
    addCommand(_TraceCommand());
    addCommand(_PingCommand());
    addCommand(_BaselineCommand());
    addCommand(_ClearCommand());
    addCommand(_GuiCommand());
  }

  final StringSink _errSinkForPrint;
  final IcmpService _icmpService;
  final TracerouteService _tracerouteService;
  final ArpService _arpService;
  final SnmpDiscoverCallback _snmpDiscoverer;
  final AdaptersProvider _adaptersProvider;
  final SuiteRuntimeRegistry? runtimeRegistry;

  /// Defense-in-depth: redirect any stray third-party `print()` calls (such as
  /// `package:logging` listeners) to stderr so stdout remains pure JSON.
  @override
  Future<int> run(Iterable<String> args) {
    return runZoned(
      () => super.run(args),
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) => _errSinkForPrint.writeln(line),
      ),
    );
  }

  IcmpService get icmpService => _icmpService;
  TracerouteService get tracerouteService => _tracerouteService;
  ArpService get arpService => _arpService;
  SnmpDiscoverCallback get snmpDiscoverer => _snmpDiscoverer;
  AdaptersProvider get adaptersProvider => _adaptersProvider;

  SuiteControlClient resolveControlClient() {
    return SuiteControlClient.resolve(
      appIdOrAlias: appId,
      hostOverride: controlHost,
      portOverride: controlPortOption,
      tokenOverride: controlToken,
      runtimeRegistry: runtimeRegistry ?? SuiteRuntimeRegistry(),
      timeout: timeoutDuration ?? const Duration(seconds: 5),
    );
  }

  /// Sends `POST /action/<actionName>` with an explicit `Content-Length` header
  /// so dual-protocol `SuiteControlServer` (`onLegacyTcpJson != null`) parses
  /// the JSON body without `Transfer-Encoding: chunked`.
  Future<SuiteCliEnvelope> invokeControlAction(
    String actionName, [
    Map<String, dynamic> params = const {},
  ]) async {
    final resolved = resolveControlClient();
    final client = HttpClient()..connectionTimeout = resolved.timeout;
    try {
      final uri = Uri(
        scheme: 'http',
        host: resolved.host,
        port: resolved.port,
        path: '/action/${Uri.encodeComponent(actionName)}',
      );
      final encoded = utf8.encode(jsonEncode(params));
      final req = await client.postUrl(uri).timeout(resolved.timeout);
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      req.headers.contentType = ContentType.json;
      req.contentLength = encoded.length;
      final token = resolved.authToken?.trim();
      if (token != null && token.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      req.add(encoded);

      final res = await req.close().timeout(resolved.timeout);
      final raw = await utf8.decoder.bind(res).join().timeout(resolved.timeout);
      if (res.statusCode == HttpStatus.unauthorized ||
          res.statusCode == HttpStatus.forbidden) {
        throw SuiteCliException(
          exitCode: SuiteExitCode.controlUnreachable,
          code: 'UNAUTHORIZED',
          message:
              'SuiteControlServer at ${resolved.host}:${resolved.port} rejected credentials (HTTP ${res.statusCode}).',
        );
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        throw SuiteCliException(
          exitCode: SuiteExitCode.runtimeError,
          code: 'INVALID_RESPONSE',
          message:
              'Unexpected non-object JSON response from ${resolved.host}:${resolved.port}.',
        );
      }
      return SuiteCliEnvelope.fromJson(decoded);
    } on SuiteCliException {
      rethrow;
    } on SocketException catch (e) {
      throw SuiteCliException(
        exitCode: SuiteExitCode.controlUnreachable,
        code: 'CONTROL_UNREACHABLE',
        message:
            'Could not connect to SuiteControlServer at ${resolved.host}:${resolved.port}: ${e.message}',
      );
    } on TimeoutException {
      throw SuiteCliException(
        exitCode: SuiteExitCode.controlUnreachable,
        code: 'CONTROL_TIMEOUT',
        message:
            'Timed out waiting for SuiteControlServer at ${resolved.host}:${resolved.port}.',
      );
    } finally {
      client.close(force: true);
    }
  }

  /// Resolves the preferred local adapter based on `--adapter-ip` / `--adapter-name`.
  Future<NetworkAdapterInfo?> resolveSelectedAdapter() async {
    final adapters = await _adaptersProvider();
    if (adapters.isEmpty) return null;

    final wantedIp = adapterIp;
    if (wantedIp != null) {
      for (final a in adapters) {
        if (a.ipAddress == wantedIp) return a;
      }
    }
    final wantedName = adapterName?.toLowerCase();
    if (wantedName != null) {
      for (final a in adapters) {
        if (a.name.toLowerCase() == wantedName ||
            a.displayName.toLowerCase().contains(wantedName)) {
          return a;
        }
      }
    }
    return adapters.firstWhere(
      (a) => !a.isLoopback,
      orElse: () => adapters.first,
    );
  }

  /// Executes a headless multi-hop discovery sweep (ICMP + traceroute + ARP +
  /// optional SNMPv2c switch topology discovery) and returns the populated
  /// [TopologyRepository].
  Future<TopologyRepository> runHeadlessDiscovery({
    required String targetSpec,
    int maxHops = AppConstants.defaultMaxHops,
    int concurrency = AppConstants.defaultConcurrency,
    String? snmpCommunity,
    int snmpPort = 161,
  }) async {
    final parsed = IcmpService.parseTargetSpec(
      targetSpec,
      maxHosts: AppConstants.maxSweepHosts,
    );
    if (parsed.hosts.isEmpty) {
      throw SuiteCliException(
        exitCode: SuiteExitCode.usageError,
        code: 'INVALID_TARGET',
        message:
            'Invalid target specification "$targetSpec". Provide a valid IPv4, CIDR, or multi-range.',
      );
    }

    final repo = TopologyRepository();
    final adapter = await resolveSelectedAdapter();
    final localIp = adapter?.ipAddress ?? '127.0.0.1';
    repo.setLocalHost(
      localIp,
      gatewayIp: adapter?.gatewayIp,
      macAddress: adapter?.macAddress,
      vendor: adapter?.vendor,
    );

    final targetIps = parsed.hosts;
    final List<String> liveHosts;
    if (targetIps.length == 1) {
      liveHosts = targetIps;
    } else {
      liveHosts = await _icmpService.sweepActiveHosts(
        targetIps,
        concurrency: concurrency.clamp(1, 32),
        sourceIp: adapter?.ipAddress,
      );
    }

    for (final host in liveHosts) {
      final trace = await _tracerouteService.traceTarget(
        host,
        maxHops: maxHops,
        sourceIp: adapter?.ipAddress,
      );
      repo.ingestTraceResult(trace);
    }

    try {
      final arpMap = await _arpService.readSystemArpCache();
      repo.enrichNodes(
        arpCache: arpMap,
        sharedDeviceService: SharedDeviceService(),
      );
    } catch (_) {}

    final cleanCommunity = snmpCommunity?.trim();
    if (cleanCommunity != null && cleanCommunity.isNotEmpty) {
      final snmpTargets = <String>{
        ...targetIps.take(16),
        ...repo.nodes.keys.where((ip) => ip != localIp),
      };
      for (final ip in snmpTargets) {
        try {
          final snmpRes = await _snmpDiscoverer(
            targetIp: ip,
            community: cleanCommunity,
            port: snmpPort,
          );
          if (!repo.nodes.containsKey(ip)) {
            repo.ingestTraceResult(
              TraceResult(
                targetIp: ip,
                hops: [
                  TraceHop(
                    depth: 1,
                    ip: ip,
                    rttMs: 1.0,
                    isTimeout: false,
                  ),
                ],
                isReachable: true,
                finalRttMs: 1.0,
                completedAt: DateTime.now().toUtc(),
              ),
            );
          }
          repo.applyStpAndIgmpFromSnmp(ip, snmpRes);
        } catch (_) {}
      }
    }

    return repo;
  }

  /// Extracts standardized STP / VLAN L2 diagnostic summaries from [nodes] and [edges].
  static Map<String, dynamic> extractL2Diagnostics({
    required Map<String, NetworkNode> nodes,
    required Map<String, NetworkEdge> edges,
    Map<String, NetworkNode>? baselineNodes,
    TopologyDiffResult? diff,
  }) {
    String? findRootId(Iterable<NetworkNode> list) {
      for (final n in list) {
        if (n.isStpRootBridge) {
          return n.stpBridgeId ?? n.stpDesignatedRootId ?? n.ip;
        }
      }
      for (final n in list) {
        if (n.stpDesignatedRootId != null && n.stpDesignatedRootId!.isNotEmpty) {
          return n.stpDesignatedRootId;
        }
      }
      return null;
    }

    final liveStpRootId = findRootId(nodes.values);
    final baselineStpRootId =
        baselineNodes != null ? findRootId(baselineNodes.values) : null;

    var stpRootChanged = false;
    if (baselineNodes != null) {
      if (baselineStpRootId != null &&
          liveStpRootId != null &&
          baselineStpRootId != liveStpRootId) {
        stpRootChanged = true;
      } else if (diff != null &&
          diff.items.any(
            (i) =>
                i.type == DiffChangeType.roleChanged &&
                i.title.toLowerCase().contains('stp'),
          )) {
        stpRootChanged = true;
      }
    }

    final blockingEdges = edges.values
        .where((e) => e.stpState == LinkStpState.blocking)
        .map(
          (e) => {
            'id': e.edgeId,
            'sourceIp': e.sourceIp,
            'targetIp': e.targetIp,
            if (e.sourcePortName != null) 'sourcePortName': e.sourcePortName,
            if (e.targetPortName != null) 'targetPortName': e.targetPortName,
            if (e.blockingSwitchId != null)
              'blockingSwitchId': e.blockingSwitchId,
            if (e.blockingPortName != null)
              'blockingPortName': e.blockingPortName,
          },
        )
        .toList();

    final vlanMismatches = edges.values
        .where((e) => e.hasVlanMismatch)
        .map(
          (e) => {
            'id': e.edgeId,
            'sourceIp': e.sourceIp,
            'targetIp': e.targetIp,
            if (e.vlanMismatch != null) 'vlanMismatch': e.vlanMismatch!.toJson(),
          },
        )
        .toList();

    return {
      'stpRootId': liveStpRootId,
      if (baselineNodes != null) 'baselineStpRootId': baselineStpRootId,
      'stpRootChanged': stpRootChanged,
      'blockingEdges': blockingEdges,
      'vlanMismatches': vlanMismatches,
    };
  }
}

class _AdaptersCommand extends SuiteCliCommand {
  @override
  String get name => 'adapters';

  @override
  String get description =>
      'List local IPv4 network adapters available for routing and sweeps.';

  @override
  Future<int> run() async {
    final cli = suiteRunner as RouteScoutCliRunner;
    final adapters = await cli.adaptersProvider();
    final rows = adapters
        .map(
          (a) => {
            'id': a.id,
            'name': a.name,
            'ipAddress': a.ipAddress,
            'prefixLength': a.prefixLength,
            'subnetCidr': a.subnetCidr,
            if (a.gatewayIp != null) 'gatewayIp': a.gatewayIp,
            if (a.macAddress != null) 'macAddress': a.macAddress,
            'displayName': a.displayName,
            'isLoopback': a.isLoopback,
          },
        )
        .toList();

    return emitSuccess(
      {'count': rows.length, 'adapters': rows},
      tableRenderer: (_) {
        if (rows.isEmpty) return 'No active IPv4 adapters found.';
        final buf = StringBuffer();
        buf.writeln('INTERFACE            IP ADDRESS       SUBNET CIDR        GATEWAY');
        for (final r in rows) {
          buf.writeln(
            '${(r['name'] as String).padRight(20)} '
            '${(r['ipAddress'] as String).padRight(16)} '
            '${(r['subnetCidr'] as String).padRight(18)} '
            '${r['gatewayIp'] ?? '-'}',
          );
        }
        return buf.toString().trimRight();
      },
    );
  }
}

class _TraceCommand extends SuiteCliCommand {
  _TraceCommand() {
    argParser
      ..addOption(
        'target',
        abbr: 't',
        mandatory: true,
        valueHelp: 'ip|cidr',
        help: 'Target IPv4, CIDR, hyphenated range, or multi-range spec.',
      )
      ..addOption(
        'max-hops',
        defaultsTo: '${AppConstants.defaultMaxHops}',
        valueHelp: 'n',
        help: 'Maximum traceroute TTL hops.',
      )
      ..addOption(
        'concurrency',
        defaultsTo: '${AppConstants.defaultConcurrency}',
        valueHelp: 'n',
        help: 'Concurrent worker count for pre-flight ICMP sweep.',
      )
      ..addOption(
        'snmp-community',
        valueHelp: 'community',
        help: 'Optional SNMPv2c read community for L2 switch/STP/VLAN discovery.',
      )
      ..addOption(
        'snmp-port',
        defaultsTo: '161',
        valueHelp: 'port',
        help: 'SNMP UDP port (default 161; e.g. 1161 for unprivileged E2E tests).',
      );
  }

  @override
  String get name => 'trace';

  @override
  String get description =>
      'Run multi-hop traceroute and optional SNMPv2c switch topology discovery.';

  @override
  Future<int> run() async {
    final cli = suiteRunner as RouteScoutCliRunner;
    final target = (argResults!.option('target') ?? '').trim();
    final maxHops =
        int.tryParse(argResults!.option('max-hops') ?? '') ??
        AppConstants.defaultMaxHops;
    final concurrency =
        int.tryParse(argResults!.option('concurrency') ?? '') ??
        AppConstants.defaultConcurrency;
    final snmpCommunity = argResults!.option('snmp-community')?.trim();
    final snmpPort = int.tryParse(argResults!.option('snmp-port') ?? '') ?? 161;

    if (cli.forceConnect) {
      final env = await cli.invokeControlAction('trace', {
        'target': target,
        'maxHops': maxHops,
        if (snmpCommunity != null && snmpCommunity.isNotEmpty)
          'snmpCommunity': snmpCommunity,
        'snmpPort': snmpPort,
      });
      if (!env.ok) {
        return emitFailure(
          exitCode: SuiteExitCode.runtimeError,
          code: env.error?.code ?? 'TRACE_FAILED',
          message: env.error?.message ?? 'GUI trace action failed.',
        );
      }
      return emitSuccess(env.data);
    }

    final repo = await cli.runHeadlessDiscovery(
      targetSpec: target,
      maxHops: maxHops,
      concurrency: concurrency,
      snmpCommunity: snmpCommunity,
      snmpPort: snmpPort,
    );

    final exportData = ExportService.buildTopologyExportData(
      nodes: repo.nodes,
      edges: repo.edges,
      traces: repo.traces,
      localHostIp: repo.localHostIp,
    );
    final l2 = RouteScoutCliRunner.extractL2Diagnostics(
      nodes: repo.nodes,
      edges: repo.edges,
    );

    final payload = <String, dynamic>{
      ...exportData,
      ...l2,
    };

    return emitSuccess(
      payload,
      tableRenderer: (_) {
        final buf = StringBuffer();
        buf.writeln(
          'Discovered ${repo.nodes.length} nodes, ${repo.edges.length} edges across ${repo.traces.length} target(s).',
        );
        if (l2['stpRootId'] != null) {
          buf.writeln('STP Root Bridge: ${l2['stpRootId']}');
        }
        final blk = l2['blockingEdges'] as List;
        final vlans = l2['vlanMismatches'] as List;
        if (blk.isNotEmpty) {
          buf.writeln('Blocking STP Edges: ${blk.length}');
        }
        if (vlans.isNotEmpty) {
          buf.writeln('VLAN Mismatches: ${vlans.length}');
        }
        return buf.toString().trimRight();
      },
    );
  }
}

class _PingCommand extends SuiteCliCommand {
  _PingCommand() {
    argParser
      ..addOption(
        'target',
        abbr: 't',
        mandatory: true,
        valueHelp: 'ip',
        help: 'Target IPv4 address to ping.',
      )
      ..addOption(
        'count',
        abbr: 'c',
        defaultsTo: '1',
        valueHelp: 'n',
        help: 'Number of ICMP echo probes to send (1-20).',
      );
  }

  @override
  String get name => 'ping';

  @override
  String get description => 'Send ICMP echo probes to a target IPv4 address.';

  @override
  Future<int> run() async {
    final cli = suiteRunner as RouteScoutCliRunner;
    final target = (argResults!.option('target') ?? '').trim();
    if (!IcmpService.isValidIpv4(target)) {
      return emitFailure(
        exitCode: SuiteExitCode.usageError,
        code: 'INVALID_TARGET',
        message: 'Invalid IPv4 address: "$target".',
      );
    }

    if (cli.forceConnect) {
      final env = await cli.invokeControlAction('ping', {'target': target});
      if (!env.ok) {
        return emitFailure(
          exitCode: SuiteExitCode.runtimeError,
          code: env.error?.code ?? 'PING_FAILED',
          message: env.error?.message ?? 'GUI ping action failed.',
        );
      }
      return emitSuccess(env.data);
    }

    final count = (int.tryParse(argResults!.option('count') ?? '') ?? 1).clamp(1, 20);
    final adapter = await cli.resolveSelectedAdapter();
    final samples = <Map<String, dynamic>>[];
    final rtts = <double>[];
    var received = 0;

    for (var i = 0; i < count; i++) {
      final res = await cli.icmpService.pingHost(
        target,
        sourceIp: adapter?.ipAddress,
      );
      if (res.reachable) {
        received++;
        if (res.rttMs != null) rtts.add(res.rttMs!);
      }
      samples.add({
        'seq': i + 1,
        'reachable': res.reachable,
        'rttMs': res.rttMs,
        'ttl': res.ttl,
      });
    }

    rtts.sort();
    final double? minRtt = rtts.isEmpty ? null : rtts.first;
    final double? maxRtt = rtts.isEmpty ? null : rtts.last;
    final double? avgRtt =
        rtts.isEmpty ? null : rtts.reduce((a, b) => a + b) / rtts.length;
    final lossPercent = ((count - received) / count) * 100.0;

    return emitSuccess(
      {
        'target': target,
        'reachable': received > 0,
        'sent': count,
        'received': received,
        'lossPercent': lossPercent,
        'minRttMs': minRtt,
        'avgRttMs': avgRtt,
        'maxRttMs': maxRtt,
        'samples': samples,
      },
      tableRenderer: (_) =>
          '$target: $received/$count received (${lossPercent.toStringAsFixed(0)}% loss)'
          '${avgRtt != null ? ', avg ${avgRtt.toStringAsFixed(2)} ms' : ''}',
    );
  }
}

class _BaselineCommand extends SuiteCliCommand {
  _BaselineCommand() {
    addSubcommand(_BaselineSaveCommand());
    addSubcommand(_BaselineDiffCommand());
  }

  @override
  String get name => 'baseline';

  @override
  String get description =>
      'Save signed-off topology baseline snapshots or diff live topology drift.';
}

class _BaselineSaveCommand extends SuiteCliCommand {
  _BaselineSaveCommand() {
    argParser
      ..addOption(
        'name',
        mandatory: true,
        valueHelp: 'label',
        help: 'Human-readable label for the baseline snapshot.',
      )
      ..addOption(
        'file',
        valueHelp: 'path',
        help: 'Optional explicit output path for the baseline JSON file.',
      )
      ..addOption(
        'target',
        valueHelp: 'ip|cidr',
        help: 'Optional target to sweep headlessly before saving the baseline.',
      )
      ..addOption(
        'snmp-community',
        valueHelp: 'community',
        help: 'Optional SNMPv2c read community when sweeping headlessly.',
      )
      ..addOption(
        'snmp-port',
        defaultsTo: '161',
        valueHelp: 'port',
        help: 'SNMP UDP port (default 161).',
      );
  }

  @override
  String get name => 'save';

  @override
  String get description => 'Save a baseline topology snapshot to disk.';

  @override
  Future<int> run() async {
    final cli = suiteRunner as RouteScoutCliRunner;
    final label = (argResults!.option('name') ?? '').trim();
    final filePath = argResults!.option('file')?.trim();

    if (cli.forceConnect) {
      final env = await cli.invokeControlAction('baseline_save', {
        'name': label,
        if (filePath != null && filePath.isNotEmpty) 'file': filePath,
      });
      if (!env.ok) {
        return emitFailure(
          exitCode: SuiteExitCode.runtimeError,
          code: env.error?.code ?? 'BASELINE_SAVE_FAILED',
          message: env.error?.message ?? 'GUI baseline save failed.',
        );
      }
      return emitSuccess(env.data);
    }

    final target = argResults!.option('target')?.trim();
    final snmpCommunity = argResults!.option('snmp-community')?.trim();
    final snmpPort = int.tryParse(argResults!.option('snmp-port') ?? '') ?? 161;

    TopologyRepository repo;
    if (target != null && target.isNotEmpty) {
      repo = await cli.runHeadlessDiscovery(
        targetSpec: target,
        snmpCommunity: snmpCommunity,
        snmpPort: snmpPort,
      );
    } else {
      repo = TopologyRepository();
      final existing = await BaselineStorageService.loadBaseline();
      if (existing != null) {
        final now = DateTime.now().toUtc();
        final cloned = TopologySnapshot(
          id: 'baseline_${now.millisecondsSinceEpoch}',
          name: label,
          createdAt: now,
          adapterName: existing.adapterName,
          nodes: existing.nodes,
          edges: existing.edges,
        );
        final dest = (filePath != null && filePath.isNotEmpty)
            ? await BaselineStorageService.writeSnapshotToPath(cloned, filePath)
            : () {
                return BaselineStorageService.getBaselineFile().path;
              }();
        if (filePath == null || filePath.isEmpty) {
          await BaselineStorageService.saveBaseline(cloned);
        }
        return emitSuccess({
          'saved': true,
          'name': cloned.name,
          'path': dest,
          'nodeCount': cloned.nodes.length,
          'edgeCount': cloned.edges.length,
        });
      }
    }

    final now = DateTime.now().toUtc();
    final snapshot = TopologySnapshot(
      id: 'baseline_${now.millisecondsSinceEpoch}',
      name: label,
      createdAt: now,
      adapterName: 'CLI Headless Sweep',
      nodes: repo.nodes.values.toList(),
      edges: repo.edges.values.toList(),
    );

    final String savedPath;
    if (filePath != null && filePath.isNotEmpty) {
      savedPath =
          await BaselineStorageService.writeSnapshotToPath(snapshot, filePath);
    } else {
      await BaselineStorageService.saveBaseline(snapshot);
      savedPath = BaselineStorageService.getBaselineFile().path;
    }

    return emitSuccess({
      'saved': true,
      'name': snapshot.name,
      'path': savedPath,
      'nodeCount': snapshot.nodes.length,
      'edgeCount': snapshot.edges.length,
    });
  }
}

class _BaselineDiffCommand extends SuiteCliCommand {
  _BaselineDiffCommand() {
    argParser
      ..addOption(
        'baseline',
        mandatory: true,
        valueHelp: 'path',
        help: 'Path to the signed-off baseline JSON snapshot.',
      )
      ..addOption(
        'target',
        mandatory: true,
        valueHelp: 'ip|cidr',
        help: 'Target IPv4, CIDR, or multi-range to sweep and compare.',
      )
      ..addOption(
        'max-hops',
        defaultsTo: '${AppConstants.defaultMaxHops}',
        valueHelp: 'n',
        help: 'Maximum traceroute TTL hops.',
      )
      ..addOption(
        'snmp-community',
        valueHelp: 'community',
        help: 'Optional SNMPv2c read community for live switch polling.',
      )
      ..addOption(
        'snmp-port',
        defaultsTo: '161',
        valueHelp: 'port',
        help: 'SNMP UDP port (default 161; e.g. 1161 for unprivileged E2E tests).',
      );
  }

  @override
  String get name => 'diff';

  @override
  String get description =>
      'Compare live network topology and L2 STP/VLAN telemetry against a baseline snapshot.';

  @override
  Future<int> run() async {
    final cli = suiteRunner as RouteScoutCliRunner;
    final baselinePath = (argResults!.option('baseline') ?? '').trim();
    final target = (argResults!.option('target') ?? '').trim();
    final maxHops =
        int.tryParse(argResults!.option('max-hops') ?? '') ??
        AppConstants.defaultMaxHops;
    final snmpCommunity = argResults!.option('snmp-community')?.trim();
    final snmpPort = int.tryParse(argResults!.option('snmp-port') ?? '') ?? 161;

    if (cli.forceConnect) {
      final env = await cli.invokeControlAction('baseline_diff', {
        'baseline': baselinePath,
        'target': target,
        if (snmpCommunity != null && snmpCommunity.isNotEmpty)
          'snmpCommunity': snmpCommunity,
        'snmpPort': snmpPort,
      });
      if (!env.ok) {
        return emitFailure(
          exitCode: SuiteExitCode.runtimeError,
          code: env.error?.code ?? 'BASELINE_DIFF_FAILED',
          message: env.error?.message ?? 'GUI baseline diff failed.',
        );
      }
      return emitSuccess(env.data);
    }

    final baseline =
        await BaselineStorageService.readSnapshotFromPath(baselinePath);
    if (baseline == null) {
      return emitFailure(
        exitCode: SuiteExitCode.usageError,
        code: 'BASELINE_NOT_FOUND',
        message: 'Could not read baseline snapshot at "$baselinePath".',
      );
    }

    final repo = await cli.runHeadlessDiscovery(
      targetSpec: target,
      maxHops: maxHops,
      snmpCommunity: snmpCommunity,
      snmpPort: snmpPort,
    );

    final diff = TopologyDiffEngine.compare(
      baseline: baseline,
      currentNodes: repo.nodes,
      currentEdges: repo.edges,
    );

    final baselineNodeMap = {for (final n in baseline.nodes) n.id: n};
    final l2 = RouteScoutCliRunner.extractL2Diagnostics(
      nodes: repo.nodes,
      edges: repo.edges,
      baselineNodes: baselineNodeMap,
      diff: diff,
    );

    final items = diff.items
        .map(
          (i) => {
            'type': i.type.name,
            'title': i.title,
            'targetId': i.targetId,
            'baselineValue': i.baselineValue,
            'currentValue': i.currentValue,
            'isCritical': i.isCritical,
            'isEdge': i.isEdge,
          },
        )
        .toList();

    return emitSuccess(
      {
        'baselineName': baseline.name,
        'baselinePath': baselinePath,
        'hasDrift': diff.hasDrift,
        'criticalCount': diff.criticalCount,
        'missingCount':
            diff.items.where((i) => i.type == DiffChangeType.missing).length,
        'addedCount':
            diff.items.where((i) => i.type == DiffChangeType.added).length,
        'driftedCount': diff.items
            .where((i) =>
                i.type != DiffChangeType.missing &&
                i.type != DiffChangeType.added &&
                i.type != DiffChangeType.unchanged)
            .length,
        'items': items,
        ...l2,
      },
      tableRenderer: (_) {
        final buf = StringBuffer();
        buf.writeln(
          'Baseline "${baseline.name}": ${diff.hasDrift ? 'DRIFT DETECTED (${diff.items.length} item(s))' : 'MATCH'}',
        );
        if (l2['stpRootId'] != null) {
          buf.writeln(
            'STP Root: ${l2['stpRootId']}${l2['stpRootChanged'] == true ? ' (CHANGED from ${l2['baselineStpRootId']})' : ''}',
          );
        }
        for (final item in diff.items) {
          buf.writeln(
            '  [${item.type.name.toUpperCase()}] ${item.title}: ${item.baselineValue} -> ${item.currentValue}',
          );
        }
        return buf.toString().trimRight();
      },
    );
  }
}

class _ClearCommand extends SuiteCliCommand {
  @override
  String get name => 'clear';

  @override
  String get description =>
      'Clear the live GUI topology graph (--connect) or persisted headless baseline.';

  @override
  Future<int> run() async {
    final cli = suiteRunner as RouteScoutCliRunner;
    if (cli.forceConnect) {
      final env = await cli.invokeControlAction('clear');
      if (!env.ok) {
        return emitFailure(
          exitCode: SuiteExitCode.runtimeError,
          code: env.error?.code ?? 'CLEAR_FAILED',
          message: env.error?.message ?? 'GUI clear action failed.',
        );
      }
      return emitSuccess(env.data);
    }
    await BaselineStorageService.clearBaseline();
    return emitSuccess({'cleared': true});
  }
}

class _GuiCommand extends SuiteCliCommand {
  _GuiCommand() {
    addSubcommand(_GuiStatusCommand());
    addSubcommand(_GuiResultsCommand());
    addSubcommand(_GuiShutdownCommand());
  }

  @override
  String get name => 'gui';

  @override
  String get description =>
      'Query or control a running Route Scout GUI instance via SuiteControlServer.';
}

class _GuiStatusCommand extends SuiteCliCommand {
  @override
  String get name => 'status';

  @override
  String get description => 'Fetch live status from a running Route Scout GUI.';

  @override
  Future<int> run() async {
    final cli = suiteRunner as RouteScoutCliRunner;
    final client = cli.resolveControlClient();
    final env = await client.getStatus();
    return emitSuccess(env.data);
  }
}

class _GuiResultsCommand extends SuiteCliCommand {
  @override
  String get name => 'results';

  @override
  String get description => 'Fetch current topology JSON results from a running GUI.';

  @override
  Future<int> run() async {
    final cli = suiteRunner as RouteScoutCliRunner;
    final client = cli.resolveControlClient();
    final env = await client.getResults();
    return emitSuccess(env.data);
  }
}

class _GuiShutdownCommand extends SuiteCliCommand {
  @override
  String get name => 'shutdown';

  @override
  String get description => 'Gracefully shut down a running Route Scout GUI.';

  @override
  Future<int> run() async {
    final cli = suiteRunner as RouteScoutCliRunner;
    final client = cli.resolveControlClient();
    final env = await client.shutdown();
    return emitSuccess(env.data);
  }
}
