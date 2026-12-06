import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:route_scout/core/app_theme.dart';
import 'package:route_scout/ui/view_models/topology_view_model.dart';
import 'package:route_scout/ui/views/main_screen.dart';
import 'package:route_scout/ui/views/widgets/top_control_bar.dart';

void main() {
  group('Interactive Demo Spotlight Walkthrough (Issue #1)', () {
    test('startDemoWalkthrough loads in-memory demo data and endDemoWalkthrough clears it', () {
      final vm = TopologyViewModel();
      addTearDown(vm.dispose);

      expect(vm.isDemoMode, isFalse);
      expect(vm.nodes.length, lessThanOrEqualTo(1));

      vm.startDemoWalkthrough();
      expect(vm.isDemoMode, isTrue);
      expect(vm.nodes.length, greaterThan(5));
      expect(vm.edges.isNotEmpty, isTrue);

      vm.endDemoWalkthrough();
      expect(vm.isDemoMode, isFalse);
      expect(vm.nodes.length, lessThanOrEqualTo(1));
      expect(vm.edges.isEmpty, isTrue);
      expect(vm.selectedNodeId, isNull);
    });

    testWidgets('clicking Demo starts 5-step spotlight tour and Finish & Clear clears demo data',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final vm = TopologyViewModel();
      addTearDown(vm.dispose);

      await tester.pumpWidget(
        ChangeNotifierProvider<TopologyViewModel>.value(
          value: vm,
          child: MaterialApp(
            theme: AppTheme.darkTheme(),
            home: const MainScreen(),
          ),
        ),
      );
      await tester.pump();

      // Idle state: Demo button visible
      expect(find.text('Demo'), findsOneWidget);
      expect(find.text('Exit Demo'), findsNothing);

      // Start Demo Walkthrough (scroll TopControlBar horizontally if needed)
      await tester.ensureVisible(find.text('Demo'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Demo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Demo'));
      await tester.pumpAndSettle();

      expect(vm.isDemoMode, isTrue);
      expect(vm.nodes.length, greaterThan(5));
      expect(find.text('Exit Demo'), findsOneWidget);
      expect(find.text('DEMO WALKTHROUGH • STEP 1 OF 5'), findsOneWidget);

      // Step through Steps 2 -> 5
      for (var step = 2; step <= 5; step++) {
        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();
        expect(find.text('DEMO WALKTHROUGH • STEP $step OF 5'), findsOneWidget);
        if (step == 4) {
          // Step 4 auto-selects a demo switch/router node to open the Inspector
          expect(vm.selectedNodeId, isNotNull);
        }
      }

      // Final step shows Finish & Clear
      expect(find.text('Finish & Clear'), findsOneWidget);
      await tester.tap(find.text('Finish & Clear'));
      await tester.pumpAndSettle();

      // Demo mode ended and all demo nodes/edges automatically cleared
      expect(vm.isDemoMode, isFalse);
      expect(vm.nodes.length, lessThanOrEqualTo(1));
      expect(vm.edges.isEmpty, isTrue);
      expect(find.text('DEMO WALKTHROUGH • STEP 1 OF 5'), findsNothing);
      expect(find.text('Demo'), findsOneWidget);
    });

    testWidgets('pressing Escape exits demo tour and clears demo data',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final vm = TopologyViewModel();
      addTearDown(vm.dispose);

      await tester.pumpWidget(
        ChangeNotifierProvider<TopologyViewModel>.value(
          value: vm,
          child: MaterialApp(
            theme: AppTheme.darkTheme(),
            home: const MainScreen(),
          ),
        ),
      );
      await tester.pump();

      await tester.ensureVisible(find.text('Demo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Demo'));
      await tester.pumpAndSettle();
      expect(vm.isDemoMode, isTrue);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(vm.isDemoMode, isFalse);
      expect(vm.nodes.length, lessThanOrEqualTo(1));
    });
  });

  group('TopControlBar User Manual Help Link (Issue #9)', () {
    testWidgets('renders User Manual (PDF) help icon button', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final vm = TopologyViewModel();
      addTearDown(vm.dispose);

      await tester.pumpWidget(
        ChangeNotifierProvider<TopologyViewModel>.value(
          value: vm,
          child: MaterialApp(
            theme: AppTheme.darkTheme(),
            home: const Scaffold(
              body: TopControlBar(),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byIcon(Icons.help_outline), findsOneWidget);
      expect(find.byTooltip('User Manual (PDF)'), findsOneWidget);
    });
  });
}
