import 'dart:async';
import 'dart:io';

import 'package:route_scout/cli/route_scout_cli_runner.dart';

Future<void> main(List<String> args) async {
  final runner = RouteScoutCliRunner();
  exitCode = await runZoned(
    () => runner.run(args),
    zoneSpecification: ZoneSpecification(
      print: (_, _, _, line) => stderr.writeln(line),
    ),
  );
}
