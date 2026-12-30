import 'dart:ui';
import 'package:material_ui/material_ui.dart';
import 'package:network_suite_shared/network_suite_shared.dart';
import 'package:provider/provider.dart';
import '../view_models/topology_view_model.dart';
import '../widgets/guided_tour_overlay.dart';
import 'widgets/alert_banner.dart';
import 'widgets/detail_inspector_panel.dart';
import 'widgets/diff_summary_drawer.dart';
import 'widgets/filter_toolbar.dart';
import 'widgets/l2_capture_permission_dialog.dart';
import 'widgets/route_table_view.dart';
import 'widgets/top_control_bar.dart';
import 'widgets/topology_canvas.dart';

class MainScreen extends StatefulWidget {
  const MainScreen({super.key, this.controlServer});

  final SuiteControlServer? controlServer;

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> with WidgetsBindingObserver {
  bool _isShowingL2PermissionDialog = false;

  // Guided Demo Walkthrough spotlight target keys
  final GlobalKey _zone2TargetKey = GlobalKey();
  final GlobalKey _zone3StartSweepKey = GlobalKey();
  final GlobalKey _canvasKey = GlobalKey();
  final GlobalKey _inspectorKey = GlobalKey();
  final GlobalKey _zone5ExportKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    final vm = Provider.of<TopologyViewModel>(context, listen: false);
    if (vm.isScanning) {
      await vm.cancelSweep();
    }
    await widget.controlServer?.stop();
    return AppExitResponse.exit;
  }

  List<GuidedTourStep> _buildDemoSteps(TopologyViewModel vm) {
    return [
      GuidedTourStep(
        targetKey: _zone2TargetKey,
        title: 'Zone 2: Interface & Target / Multi-Range Input',
        description:
            'Select your source network adapter and enter a single IPv4, CIDR subnet (e.g. 10.101.1.0/24), hyphenated range, or combine multiple ranges using the Multi-Range Target Builder.',
      ),
      GuidedTourStep(
        targetKey: _zone3StartSweepKey,
        title: 'Zone 3: Start Sweep & Discovery Pipeline',
        description:
            'Click Start Sweep to run a concurrent pre-flight ICMP discovery pass followed by multi-hop traceroutes and background passive Layer 2 STP & IGMP Querier listening.',
      ),
      GuidedTourStep(
        targetKey: _canvasKey,
        title: 'Interactive Topology Canvas',
        description:
            'Pan and zoom the discovered network graph, inspect color-coded hop RTT latencies, spot VLAN trunk mismatches, STP ring splits, PoE budget bars, and interface error badges.',
        onStepEnter: () {
          vm.setViewMode(TopologyViewMode.graph);
          vm.clearSelection();
        },
      ),
      GuidedTourStep(
        targetKey: _inspectorKey,
        title: 'Node Inspector Drawer',
        description:
            'Select any host, router, or switch to inspect hop RTT metrics, MAC/vendor identity, STP ports, PoE draw, VLAN trunk config, edit its shared device name, or launch ARP Scout on its subnet.',
        onStepEnter: () {
          // Select a rich demo switch/router node so the inspector drawer expands
          final switchNode = vm.nodes.values.where((n) => n.isSwitch).firstOrNull;
          final fallbackNode = vm.nodes.values.where((n) => !n.isLocalHost).firstOrNull;
          final chosen = switchNode ?? fallbackNode;
          if (chosen != null) {
            vm.selectNode(chosen.id);
          }
        },
      ),
      GuidedTourStep(
        targetKey: _zone5ExportKey,
        title: 'Cross-App Actions, Baselines & Export',
        description:
            'Save signed-off baseline snapshots to diff live drift, clear the workspace, or export the complete topology graph to JSON or the clipboard.',
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<TopologyViewModel>();
    final permissionIssue = vm.l2PermissionIssue;
    if (permissionIssue != null && !_isShowingL2PermissionDialog) {
      _isShowingL2PermissionDialog = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        vm.consumeL2PermissionIssue();
        if (mounted) {
          await L2CapturePermissionDialog.show(context, permissionIssue);
        }
        if (mounted) {
          _isShowingL2PermissionDialog = false;
        }
      });
    }

    return GuidedTourOverlay(
      isActive: vm.isDemoMode,
      steps: _buildDemoSteps(vm),
      onFinish: vm.endDemoWalkthrough,
      child: Scaffold(
        body: Column(
          children: [
            // 1. Top Control Bar
            TopControlBar(
              zone2TargetKey: _zone2TargetKey,
              zone3StartSweepKey: _zone3StartSweepKey,
              zone5ExportKey: _zone5ExportKey,
            ),

            // 2. Global Alert / Progress Banner
            const AlertBanner(),

            // 3. Filter & Target Input Toolbar
            const FilterToolbar(),

            // 4. Primary Data Workspace (Expanded) + Optional Baseline Diff Drawer
            Expanded(
              child: Row(
                children: [
                  Expanded(
                    key: _canvasKey,
                    child: _buildWorkspace(vm.viewMode),
                  ),
                  if (vm.compareToBaseline &&
                      vm.showDiffDrawer &&
                      vm.activeBaseline != null &&
                      vm.activeDiffResult != null)
                    DiffSummaryDrawer(
                      baseline: vm.activeBaseline!,
                      diffResult: vm.activeDiffResult!,
                      onFocusTarget: (targetId) {
                        if (vm.nodes.containsKey(targetId)) {
                          vm.selectNode(targetId);
                        } else if (targetId.contains('->')) {
                          final src = targetId.split('->').first;
                          if (vm.nodes.containsKey(src)) {
                            vm.selectNode(src);
                          }
                        }
                      },
                      onClose: () => vm.toggleDiffDrawer(false),
                      onExportBaseline: () async {
                        final path = await vm.exportBaselineJson();
                        if (path != null && context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Baseline exported to $path')),
                          );
                        }
                      },
                    ),
                ],
              ),
            ),

            // 5. Collapsible Detail Inspector & Status Bar
            KeyedSubtree(
              key: _inspectorKey,
              child: const DetailInspectorPanel(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWorkspace(TopologyViewMode mode) {
    switch (mode) {
      case TopologyViewMode.graph:
        return const TopologyCanvas();
      case TopologyViewMode.table:
        return const RouteTableView();
      case TopologyViewMode.split:
        return const Row(
          children: [
            Expanded(
              flex: 3,
              child: TopologyCanvas(),
            ),
            VerticalDivider(width: 1),
            Expanded(
              flex: 2,
              child: RouteTableView(),
            ),
          ],
        );
    }
  }
}
