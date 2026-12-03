import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:route_scout/core/app_theme.dart';
import 'package:route_scout/core/constants.dart';
import 'package:route_scout/data/services/icmp_service.dart';
import 'package:route_scout/data/services/route_tracer_preferences_service.dart';
import 'package:route_scout/ui/view_models/topology_view_model.dart';
import 'package:route_scout/ui/views/widgets/multi_range_target_dialog.dart';
import 'package:route_scout/ui/views/widgets/top_control_bar.dart';

void main() {
  group('Multi-Range Target Parsing (IcmpService -> TargetRangeParser)', () {
    test('AppConstants.maxSweepHosts is 2048', () {
      expect(AppConstants.maxSweepHosts, 2048);
    });

    test('expands multi-range CIDR with & delimiter and shorthand 3-octet CIDR', () {
      const input = '10.101.1.0/25 & 10.101.50.0/24 & 10.101.100/23';
      final result = IcmpService.parseTargetSpec(input);

      expect(result.isValid, isTrue);
      expect(result.isMultiRange, isTrue);
      expect(result.wasTruncated, isFalse);
      expect(result.totalUncappedCount, 890); // 126 + 254 + 510
      expect(result.hosts.length, 890);
      expect(result.segments.map((s) => s.normalized).toList(), [
        '10.101.1.0/25',
        '10.101.50.0/24',
        '10.101.100.0/23',
      ]);
      expect(IcmpService.calculateTargetCount(input), 890);
      expect(IcmpService.expandTargetSpec(input).length, 890);
    });

    test('deduplicates overlapping ranges across delimiters', () {
      const input = '10.101.1.0/24, 10.101.1.1-50; 10.101.1.25';
      final result = IcmpService.parseTargetSpec(input);

      expect(result.isValid, isTrue);
      expect(result.totalUncappedCount, 254);
      expect(result.hosts.length, 254);
    });

    test('enforces maxSweepHosts cap and flags truncation', () {
      final result = IcmpService.parseTargetSpec(
        '10.101.0.0/16',
        maxHosts: AppConstants.maxSweepHosts,
      );

      expect(result.wasTruncated, isTrue);
      expect(result.totalUncappedCount, 65534);
      expect(result.hosts.length, 2048);
    });

    test('reports invalid tokens without throwing', () {
      final result = IcmpService.parseTargetSpec('10.101.1.0/25, bad-token, 999.1.1.1');

      expect(result.isValid, isFalse);
      expect(result.hosts.length, 126);
      expect(result.invalidTokens, ['bad-token', '999.1.1.1']);
    });
  });

  group('RouteTracerPreferences savedTargetProfiles persistence', () {
    test('round-trips savedTargetProfiles via JSON', () {
      const prefs = RouteTracerPreferences(
        savedTargetProfiles: {
          'Main Stage /16': '10.101.1.0/25, 10.101.50.0/24',
          'Audio VLAN': '10.101.100.0/23',
        },
      );

      final restored = RouteTracerPreferences.fromJson(prefs.toJson());
      expect(restored.savedTargetProfiles, prefs.savedTargetProfiles);
    });
  });

  group('MultiRangeTargetDialog Widget Tests', () {
    testWidgets('adds, removes ranges, shows live host count, and applies canonical string',
        (WidgetTester tester) async {
      String? applied;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme(),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  applied = await MultiRangeTargetDialog.show(
                    context,
                    initialTarget: '10.101.1.0/25',
                    localHostIp: '10.101.5.10',
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // Initial segment chip and live count
      expect(find.text('10.101.1.0/25 • 126 hosts'), findsOneWidget);
      expect(find.text('Total: 126 unique hosts (max 2,048)'), findsOneWidget);

      // Quick /16 chip adds 10.101.50.0/24
      await tester.tap(find.text('+ 10.101.50.0/24'));
      await tester.pumpAndSettle();
      expect(find.text('10.101.50.0/24 • 254 hosts'), findsOneWidget);
      expect(find.text('Total: 380 unique hosts (max 2,048)'), findsOneWidget);

      // Add via text field with shorthand CIDR
      await tester.enterText(find.byType(TextField).first, '10.101.100/23');
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      expect(find.text('10.101.100.0/23 • 510 hosts'), findsOneWidget);
      expect(find.text('Total: 890 unique hosts (max 2,048)'), findsOneWidget);

      // Apply Target returns canonical comma-separated string
      await tester.tap(find.text('Apply Target'));
      await tester.pumpAndSettle();
      expect(applied, '10.101.1.0/25, 10.101.50.0/24, 10.101.100.0/23');
    });

    testWidgets('shows truncation warning and invalid token error banners',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme(),
          home: const Scaffold(
            body: MultiRangeTargetDialog(
              initialTarget: '10.101.0.0/16, not-an-ip',
              maxHosts: 2048,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Capped at 2,048 of 65,534 hosts — narrow ranges to avoid skipped IPs'),
        findsOneWidget,
      );
      expect(find.text('Unrecognized token(s): not-an-ip'), findsOneWidget);
    });

    testWidgets('TopControlBar exposes Multi-Range Builder button (Icons.playlist_add)',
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
            home: const Scaffold(
              body: TopControlBar(),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byIcon(Icons.playlist_add), findsOneWidget);
      await tester.tap(find.byIcon(Icons.playlist_add));
      await tester.pumpAndSettle();

      expect(find.text('Multi-Range Target Builder'), findsOneWidget);
    });
  });
}
