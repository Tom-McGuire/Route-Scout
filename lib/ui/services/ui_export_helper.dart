import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import '../../data/services/export_service.dart';
import '../../domain/models/network_edge.dart';
import '../../domain/models/network_node.dart';
import '../../domain/models/topology_snapshot.dart';
import '../../domain/models/trace_result.dart';

/// UI-layer helpers for FilePicker dialogs and system Clipboard access,
/// keeping `lib/data/` 100% pure-Dart for `route_scout_cli`.
class UiExportHelper {
  static Future<String?> exportTopologyToJsonFile({
    required Map<String, NetworkNode> nodes,
    required Map<String, NetworkEdge> edges,
    required List<TraceResult> traces,
    required String localHostIp,
  }) async {
    final jsonString = ExportService.encodeTopologyJson(
      nodes: nodes,
      edges: edges,
      traces: traces,
      localHostIp: localHostIp,
    );
    final bytes = Uint8List.fromList(utf8.encode(jsonString));

    try {
      final defaultName =
          'network_topology_${DateTime.now().toIso8601String().replaceAll(':', '-').split('.').first}.json';
      final uri = await FilePicker.saveFile(
        dialogTitle: 'Export Network Topology JSON',
        fileName: defaultName,
        bytes: bytes,
      );
      if (uri != null) {
        try {
          return uri.toFilePath();
        } catch (_) {
          return uri.path;
        }
      }
    } catch (_) {}
    return null;
  }

  static Future<void> copyTopologyJsonToClipboard({
    required Map<String, NetworkNode> nodes,
    required Map<String, NetworkEdge> edges,
    required List<TraceResult> traces,
    required String localHostIp,
  }) async {
    final jsonString = ExportService.encodeTopologyJson(
      nodes: nodes,
      edges: edges,
      traces: traces,
      localHostIp: localHostIp,
    );
    await Clipboard.setData(ClipboardData(text: jsonString));
  }

  static Future<String?> exportBaselineSnapshotToFile(
    TopologySnapshot snapshot,
  ) async {
    final jsonString =
        const JsonEncoder.withIndent('  ').convert(snapshot.toJson());
    final bytes = Uint8List.fromList(utf8.encode(jsonString));

    try {
      final safeName = snapshot.name
          .trim()
          .replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_')
          .replaceAll(RegExp(r'^_+|_+$'), '');
      final prefix =
          safeName.isEmpty ? 'baseline_snapshot' : safeName.toLowerCase();
      final timestamp = snapshot.createdAt
          .toIso8601String()
          .replaceAll(':', '-')
          .split('.')
          .first;
      final defaultName = '${prefix}_$timestamp.json';

      final uri = await FilePicker.saveFile(
        dialogTitle: 'Export Baseline Topology Snapshot',
        fileName: defaultName,
        bytes: bytes,
      );

      if (uri != null) {
        try {
          return uri.toFilePath();
        } catch (_) {
          return uri.path;
        }
      }
    } catch (_) {}
    return null;
  }

  static Future<TopologySnapshot?> importBaselineSnapshotFromFile() async {
    try {
      final files = await FilePicker.pickFiles(
        dialogTitle: 'Import Baseline Topology Snapshot',
        type: FileType.custom,
        allowedExtensions: const ['json'],
      );
      if (files.isEmpty) return null;

      final picked = files.first;
      String raw;
      try {
        final bytes = await picked.readAsBytes();
        raw = utf8.decode(bytes);
      } catch (_) {
        final path = picked.path;
        if (path == null) return null;
        raw = await File(path).readAsString();
      }

      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic> &&
          (decoded.containsKey('nodes') || decoded.containsKey('edges'))) {
        return TopologySnapshot.fromJson(decoded);
      }
    } catch (_) {}
    return null;
  }
}
