import 'dart:async';
import 'dart:io';
import 'package:network_suite_shared/network_suite_shared_core.dart';
import '../../domain/models/cancellation_token.dart';

class IcmpPingResult {
  final String ip;
  final bool reachable;
  final double? rttMs;
  final int? ttl;

  const IcmpPingResult({
    required this.ip,
    required this.reachable,
    this.rttMs,
    this.ttl,
  });
}

class IcmpService {
  final Set<Process> _activeProcesses = {};
  bool _isCancelled = false;

  bool get isCancelled => _isCancelled;

  void cancel() {
    _isCancelled = true;
    for (final p in _activeProcesses.toList()) {
      try {
        p.kill(ProcessSignal.sigkill);
      } catch (_) {}
    }
    _activeProcesses.clear();
  }

  /// Resolves the appropriate ping binary for the platform.
  static String _resolvePingBinary() {
    return 'ping';
  }

  /// Checks if a string is a valid IPv4 address.
  static bool isValidIpv4(String ip) {
    final parts = ip.trim().split('.');
    if (parts.length != 4) return false;
    for (final part in parts) {
      final n = int.tryParse(part);
      if (n == null || n < 0 || n > 255) return false;
    }
    return true;
  }

  /// Checks if two IPv4 addresses share the same /24 subnet prefix.
  static bool isSameSubnet(String ip1, String ip2) {
    try {
      final p1 = ip1.trim().split('.');
      final p2 = ip2.trim().split('.');
      if (p1.length != 4 || p2.length != 4) return false;
      return p1[0] == p2[0] && p1[1] == p2[1] && p1[2] == p2[2];
    } catch (_) {
      return false;
    }
  }

  /// Converts IPv4 to 32-bit unsigned integer.
  static int ipv4ToInt(String ip) {
    final parts = ip.split('.').map(int.parse).toList();
    return (parts[0] << 24) | (parts[1] << 16) | (parts[2] << 8) | parts[3];
  }

  /// Converts 32-bit integer to IPv4 address string.
  static String intToIpv4(int num) {
    return '${(num >> 24) & 0xFF}.${(num >> 16) & 0xFF}.${(num >> 8) & 0xFF}.${num & 0xFF}';
  }

  /// Parses a single- or multi-range IPv4 target specification using the
  /// shared [TargetRangeParser] (supports `,`, `&`, `;`, and newline delimiters,
  /// standard & shorthand 3-octet CIDRs, short/full hyphenated ranges, and single IPs).
  static TargetExpansionResult parseTargetSpec(
    String input, {
    int maxHosts = TargetRangeParser.defaultMaxHosts,
  }) {
    return TargetRangeParser.parse(input, maxHosts: maxHosts);
  }

  /// Calculates total unique hosts in a single- or multi-range target specification without capping.
  static int calculateTargetCount(String input) {
    return TargetRangeParser.parse(input, maxHosts: 0).totalUncappedCount;
  }

  /// Expands single- or multi-range CIDR, hyphenated range, or single IPv4 targets
  /// via [TargetRangeParser.parse], deduplicating overlapping ranges and enforcing [maxHosts].
  static List<String> expandTargetSpec(
    String input, {
    int maxHosts = TargetRangeParser.defaultMaxHosts,
  }) {
    return TargetRangeParser.parse(input, maxHosts: maxHosts).hosts;
  }

  /// Sends a single ICMP echo probe to [ip].
  Future<IcmpPingResult> pingHost(
    String ip, {
    int timeoutMs = 400,
    String? sourceIp,
    CancellationToken? cancelToken,
  }) async {
    if (_isCancelled || (cancelToken != null && cancelToken.isCancelled) || !isValidIpv4(ip)) {
      return IcmpPingResult(ip: ip, reachable: false);
    }

    Process? proc;
    void onCancel() {
      try {
        proc?.kill(ProcessSignal.sigkill);
      } catch (_) {}
    }

    cancelToken?.onCancel(onCancel);

    try {
      final bin = _resolvePingBinary();
      final args = <String>[];
      if (Platform.isWindows) {
        // NOTE: Windows ping.exe "-S" flag is strictly IPv6-only. Passing -S with an IPv4
        // address causes ping to fail instantly with "Bad value for option -S."
        // Windows kernel routing automatically binds outgoing packets to the matching adapter interface.
        args.addAll(['-n', '1', '-w', '$timeoutMs', ip]);
      } else if (Platform.isMacOS) {
        args.addAll(['-c', '1', '-W', '$timeoutMs']);
        if (sourceIp != null &&
            sourceIp.isNotEmpty &&
            sourceIp != '0.0.0.0' &&
            !sourceIp.startsWith('127.') &&
            isSameSubnet(sourceIp, ip)) {
          args.addAll(['-S', sourceIp]);
        }
        args.add(ip);
      } else {
        // Linux: ping -c 1 -W 1 [-I <source>] <ip>
        args.addAll(['-c', '1', '-W', '1']);
        if (sourceIp != null &&
            sourceIp.isNotEmpty &&
            sourceIp != '0.0.0.0' &&
            !sourceIp.startsWith('127.') &&
            isSameSubnet(sourceIp, ip)) {
          args.addAll(['-I', sourceIp]);
        }
        args.add(ip);
      }

      final sw = Stopwatch()..start();
      proc = await Process.start(bin, args);
      _activeProcesses.add(proc);

      // Drain stderr to prevent blocking child process on full pipe
      proc.stderr.drain<void>().catchError((_) {});

      final stdoutFuture = proc.stdout.transform(const SystemEncoding().decoder).join();
      final exitCode = await proc.exitCode.timeout(
        Duration(milliseconds: timeoutMs + 600),
        onTimeout: () {
          try {
            proc?.kill(ProcessSignal.sigkill);
          } catch (_) {}
          return -1;
        },
      );
      sw.stop();
      _activeProcesses.remove(proc);

      if (_isCancelled || (cancelToken != null && cancelToken.isCancelled) || exitCode != 0) {
        return IcmpPingResult(ip: ip, reachable: false);
      }

      final output = await stdoutFuture;
      // Windows ping returns exitCode 0 even when "Destination host unreachable"
      final ttlMatch = RegExp(r'ttl[=<](\d+)', caseSensitive: false).firstMatch(output);
      if (ttlMatch == null && Platform.isWindows) {
        return IcmpPingResult(ip: ip, reachable: false);
      }

      final ttl = ttlMatch != null ? int.tryParse(ttlMatch.group(1)!) : null;
      final timeMatch = RegExp(r'time[=<](\d+(?:\.\d+)?)\s*ms', caseSensitive: false).firstMatch(output);
      final rtt = timeMatch != null
          ? double.tryParse(timeMatch.group(1)!)
          : sw.elapsedMilliseconds.toDouble();

      return IcmpPingResult(ip: ip, reachable: true, rttMs: rtt, ttl: ttl);
    } catch (_) {
      if (proc != null) _activeProcesses.remove(proc);
      return IcmpPingResult(ip: ip, reachable: false);
    } finally {
      cancelToken?.removeListener(onCancel);
    }
  }

  /// Sweeps [targetIps] with a queue-based concurrency worker pool.
  /// Calls [onProgress] as results arrive.
  Future<List<String>> sweepActiveHosts(
    List<String> targetIps, {
    int concurrency = 16,
    int timeoutMs = 350,
    String? sourceIp,
    CancellationToken? cancelToken,
    void Function(int completed, int total, String currentIp, bool reached)? onProgress,
  }) async {
    final activeHosts = <String>[];
    var completed = 0;
    final total = targetIps.length;
    var currentIndex = 0;

    final activeCancel = cancelToken;

    Future<void> worker() async {
      while (true) {
        if (_isCancelled || (activeCancel != null && activeCancel.isCancelled)) break;
        if (currentIndex >= targetIps.length) break;
        final ip = targetIps[currentIndex++];

        final res = await pingHost(
          ip,
          timeoutMs: timeoutMs,
          sourceIp: sourceIp,
          cancelToken: activeCancel,
        );

        completed++;
        if (res.reachable) {
          activeHosts.add(res.ip);
        }
        onProgress?.call(completed, total, res.ip, res.reachable);
      }
    }

    final poolSize = concurrency.clamp(1, targetIps.length);
    final workers = List.generate(poolSize, (_) => worker());
    await Future.wait(workers);

    return activeHosts;
  }
}
