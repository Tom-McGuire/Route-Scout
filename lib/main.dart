import 'dart:async';
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:network_suite_shared/network_suite_shared.dart';
import 'package:provider/provider.dart';
import 'core/app_theme.dart';
import 'core/constants.dart';
import 'data/services/baseline_storage_service.dart';
import 'data/services/export_service.dart';
import 'data/services/icmp_service.dart';
import 'data/services/inter_app_ipc_service.dart';
import 'data/services/topology_diff_engine.dart';
import 'domain/models/inter_app_arguments.dart';
import 'domain/models/topology_diff_result.dart';
import 'ui/view_models/topology_view_model.dart';
import 'ui/views/main_screen.dart';

void main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  final initialArgs = InterAppArguments.fromArgs(args);

  // Honor explicit --data-dir sandbox before initializing shared DB / registry
  if (initialArgs.dataDir != null && initialArgs.dataDir!.trim().isNotEmpty) {
    SuitePaths.setDataDirOverride(initialArgs.dataDir!.trim());
  }

  // Safely initialize shared database and synchronize initial theme mode
  try {
    await SharedDeviceDatabase.instance.init();
    final mode = await SharedDeviceDatabase.instance.getThemeMode();
    AppTheme.isDark = (mode == 'dark');
  } catch (e) {
    debugPrint('Shared device database fallback: $e');
  }

  // If another instance of Route Scout is already running, attempt warm handoff
  if (initialArgs.hasCommand) {
    final delivered = await InterAppIpcService.sendCommand(
      port: initialArgs.controlPort ?? SuiteControlPorts.routeScout,
      payload: initialArgs.toJson(),
    );
    if (delivered) {
      exit(0);
    }
  }

  final viewModel = TopologyViewModel(initialArgs: initialArgs);

  SuiteControlServer? controlServer;
  if (!initialArgs.noControlServer) {
    final controlPort = initialArgs.controlPort ?? SuiteControlPorts.routeScout;
    final controlHost = initialArgs.controlHost?.trim().isNotEmpty == true
        ? initialArgs.controlHost!.trim()
        : '127.0.0.1';
    final controlToken = initialArgs.controlToken?.trim().isNotEmpty == true
        ? initialArgs.controlToken!.trim()
        : Platform.environment['SCOUT_CONTROL_TOKEN'];

    controlServer = SuiteControlServer(
      appId: 'route-scout',
      version: AppConstants.appVersion,
      port: controlPort,
      host: controlHost,
      mode: 'gui',
      authToken: controlToken,
      runtimeRegistry: SuiteRuntimeRegistry(),
      onStatus: () => {
        'isScanning': viewModel.isScanning,
        'phase': viewModel.scanProgress.phase,
        'targetInput': viewModel.targetInput,
        'localHostIp': viewModel.localHostIp,
        'nodeCount': viewModel.nodes.length,
        'edgeCount': viewModel.edges.length,
        'traceCount': viewModel.traces.length,
        'hasBaseline': viewModel.activeBaseline != null,
        'compareToBaseline': viewModel.compareToBaseline,
      },
      onCapabilities: () => {
        'appId': 'route-scout',
        'version': AppConstants.appVersion,
        'mode': 'gui',
        'defaultControlPort': SuiteControlPorts.routeScout,
        'actions': const ['trace', 'ping', 'baseline_save', 'baseline_diff', 'clear'],
      },
      onResults: () => ExportService.buildTopologyExportData(
        nodes: viewModel.nodes,
        edges: viewModel.edges,
        traces: viewModel.traces,
        localHostIp: viewModel.localHostIp,
      ),
      onLegacyTcpJson: (payload) {
        final incoming = InterAppArguments.fromJson(payload);
        viewModel.handleIncomingCommand(
          target: incoming.effectiveTarget,
          adapterIp: incoming.adapterIp,
          adapterName: incoming.adapterName,
          autoStart: incoming.autoStart,
        );
      },
      onAction: (actionName, params) async {
        switch (actionName) {
          case 'trace':
            final target = (params['target'] as String?)?.trim();
            if (target == null || target.isEmpty) {
              throw ArgumentError('Missing required "target" parameter.');
            }
            final maxHops = params['maxHops'] as int?;
            if (maxHops != null && maxHops > 0) {
              viewModel.setMaxHops(maxHops);
            }
            viewModel.setTargetInput(target);
            await viewModel.startSweep();
            return ExportService.buildTopologyExportData(
              nodes: viewModel.nodes,
              edges: viewModel.edges,
              traces: viewModel.traces,
              localHostIp: viewModel.localHostIp,
            );
          case 'ping':
            final target = (params['target'] as String?)?.trim();
            if (target == null || target.isEmpty) {
              throw ArgumentError('Missing required "target" parameter.');
            }
            final res = await IcmpService().pingHost(
              target,
              sourceIp: viewModel.selectedAdapter?.ipAddress,
            );
            return {
              'target': res.ip,
              'reachable': res.reachable,
              'rttMs': res.rttMs,
              'ttl': res.ttl,
            };
          case 'baseline_save':
            final name = (params['name'] as String?)?.trim();
            final snap = await viewModel.saveCurrentAsBaseline(
              name: (name != null && name.isNotEmpty) ? name : null,
            );
            final filePath = (params['file'] as String?)?.trim();
            String savedPath = BaselineStorageService.getBaselineFile().path;
            if (filePath != null && filePath.isNotEmpty) {
              savedPath = await BaselineStorageService.writeSnapshotToPath(snap, filePath);
            }
            return {
              'saved': true,
              'name': snap.name,
              'path': savedPath,
              'nodeCount': snap.nodes.length,
              'edgeCount': snap.edges.length,
            };
          case 'baseline_diff':
            final baselinePath = (params['baseline'] as String?)?.trim();
            final baseline = (baselinePath != null && baselinePath.isNotEmpty)
                ? await BaselineStorageService.readSnapshotFromPath(baselinePath)
                : viewModel.activeBaseline;
            if (baseline == null) {
              throw ArgumentError('No baseline snapshot available to diff against.');
            }
            final target = (params['target'] as String?)?.trim();
            if (target != null && target.isNotEmpty) {
              viewModel.setTargetInput(target);
              await viewModel.startSweep();
            }
            final diff = TopologyDiffEngine.compare(
              baseline: baseline,
              currentNodes: viewModel.nodes,
              currentEdges: viewModel.edges,
            );
            return {
              'baselineName': baseline.name,
              'hasDrift': diff.hasDrift,
              'criticalCount': diff.criticalCount,
              'missingCount': diff.items.where((i) => i.type == DiffChangeType.missing).length,
              'addedCount': diff.items.where((i) => i.type == DiffChangeType.added).length,
              'driftedCount': diff.items
                  .where((i) =>
                      i.type != DiffChangeType.missing &&
                      i.type != DiffChangeType.added &&
                      i.type != DiffChangeType.unchanged)
                  .length,
              'items': diff.items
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
                  .toList(),
            };
          case 'clear':
            viewModel.clearGraph();
            return {'cleared': true};
          default:
            throw ArgumentError('Unsupported action: $actionName');
        }
      },
      onShutdown: () async {
        if (viewModel.isScanning) {
          await viewModel.cancelSweep();
        }
        await controlServer?.stop();
        Future<void>.delayed(const Duration(milliseconds: 50), () => exit(0));
      },
    );

    try {
      await controlServer.start();
    } catch (e) {
      debugPrint('Could not start SuiteControlServer on $controlHost:$controlPort: $e');
    }
  }

  runApp(NetRouteScoutApp(viewModel: viewModel, controlServer: controlServer));
}

class NetRouteScoutApp extends StatefulWidget {
  const NetRouteScoutApp({super.key, this.viewModel, this.controlServer});

  final TopologyViewModel? viewModel;
  final SuiteControlServer? controlServer;

  @override
  State<NetRouteScoutApp> createState() => _NetRouteScoutAppState();
}

class _NetRouteScoutAppState extends State<NetRouteScoutApp> {
  late String _themeMode;
  StreamSubscription<void>? _dbSub;

  @override
  void initState() {
    super.initState();
    _themeMode = AppTheme.isDark ? 'dark' : 'light';
    _dbSub = SharedDeviceDatabase.instance.onDatabaseChanged.listen((_) {
      _syncTheme();
    });
  }

  Future<void> _syncTheme() async {
    try {
      final mode = await SharedDeviceDatabase.instance.getThemeMode();
      if (mode != _themeMode && mounted) {
        setState(() {
          _themeMode = mode;
          AppTheme.isDark = (mode == 'dark');
        });
      }
    } catch (e) {
      debugPrint('Failed to sync theme mode: $e');
    }
  }

  @override
  void dispose() {
    _dbSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = MaterialApp(
      title: AppConstants.appTitle,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme(),
      darkTheme: AppTheme.darkTheme(),
      themeMode: _themeMode == 'dark' ? ThemeMode.dark : ThemeMode.light,
      home: KeyedSubtree(
        key: ValueKey(_themeMode),
        child: MainScreen(controlServer: widget.controlServer),
      ),
    );

    if (widget.viewModel != null) {
      return ChangeNotifierProvider<TopologyViewModel>.value(
        value: widget.viewModel!,
        child: app,
      );
    }

    return ChangeNotifierProvider<TopologyViewModel>(
      create: (_) => TopologyViewModel(),
      child: app,
    );
  }
}
