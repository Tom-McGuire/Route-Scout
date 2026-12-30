import 'dart:io';

import 'package:route_scout/cli/route_scout_cli_runner.dart';

Future<void> main(List<String> args) async {
  final runner = RouteScoutCliRunner();
  exitCode = await runner.run(args);
}
