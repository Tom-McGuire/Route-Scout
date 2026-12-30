import 'dart:convert';
import 'dart:io';
import 'package:network_suite_shared/network_suite_shared_core.dart';
import 'package:path/path.dart' as p;
import '../../domain/models/topology_snapshot.dart';

/// Pure-Dart persistence for signed-off baseline topology snapshots,
/// routed through [SuitePaths] (honoring `SCOUT_DATA_DIR` / `--data-dir`).
class BaselineStorageService {
  static const String baselineFileName = 'active_baseline_snapshot.json';

  static File getBaselineFile() {
    final dir = SuitePaths.rootDataDir();
    return File(p.join(dir, baselineFileName));
  }

  static Future<void> saveBaseline(TopologySnapshot snapshot) async {
    try {
      await writeSnapshotToPath(snapshot, getBaselineFile().path);
    } catch (_) {}
  }

  static Future<TopologySnapshot?> loadBaseline() async {
    return readSnapshotFromPath(getBaselineFile().path);
  }

  static Future<void> clearBaseline() async {
    try {
      final file = getBaselineFile();
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }

  static Future<String> writeSnapshotToPath(
    TopologySnapshot snapshot,
    String filePath,
  ) async {
    final file = File(filePath);
    if (!file.parent.existsSync()) {
      file.parent.createSync(recursive: true);
    }
    final jsonString =
        const JsonEncoder.withIndent('  ').convert(snapshot.toJson());
    await file.writeAsString(jsonString);
    return file.path;
  }

  static Future<TopologySnapshot?> readSnapshotFromPath(String filePath) async {
    try {
      final file = File(filePath);
      if (!await file.exists()) return null;
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic> &&
          (decoded.containsKey('nodes') || decoded.containsKey('edges'))) {
        return TopologySnapshot.fromJson(decoded);
      }
    } catch (_) {}
    return null;
  }
}
