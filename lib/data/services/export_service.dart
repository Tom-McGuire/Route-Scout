import 'dart:convert';
import '../../domain/models/network_edge.dart';
import '../../domain/models/network_node.dart';
import '../../domain/models/trace_result.dart';

/// Pure-Dart topology JSON serialization helper.
class ExportService {
  /// Builds the structured payload dictionary for topology exports.
  static Map<String, dynamic> buildTopologyExportData({
    required Map<String, NetworkNode> nodes,
    required Map<String, NetworkEdge> edges,
    required List<TraceResult> traces,
    required String localHostIp,
  }) {
    return {
      'exported_at': DateTime.now().toUtc().toIso8601String(),
      'app': 'Route Scout',
      'local_host_ip': localHostIp,
      'statistics': {
        'total_nodes': nodes.length,
        'total_edges': edges.length,
        'total_targets': traces.length,
      },
      'nodes': nodes.values.map((n) => n.toJson()).toList(),
      'edges': edges.values.map((e) => e.toJson()).toList(),
      'traces': traces.map((t) => t.toJson()).toList(),
    };
  }

  /// Encodes the topology export payload as formatted JSON.
  static String encodeTopologyJson({
    required Map<String, NetworkNode> nodes,
    required Map<String, NetworkEdge> edges,
    required List<TraceResult> traces,
    required String localHostIp,
  }) {
    final exportData = buildTopologyExportData(
      nodes: nodes,
      edges: edges,
      traces: traces,
      localHostIp: localHostIp,
    );
    return const JsonEncoder.withIndent('  ').convert(exportData);
  }
}
