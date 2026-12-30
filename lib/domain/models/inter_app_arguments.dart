class InterAppArguments {
  final String? target;
  final String? subnet;
  final String? adapterIp;
  final String? adapterName;
  final bool autoStart;
  final int? controlPort;
  final String? controlHost;
  final String? controlToken;
  final bool noControlServer;
  final String? dataDir;

  const InterAppArguments({
    this.target,
    this.subnet,
    this.adapterIp,
    this.adapterName,
    this.autoStart = false,
    this.controlPort,
    this.controlHost,
    this.controlToken,
    this.noControlServer = false,
    this.dataDir,
  });

  String? get effectiveTarget =>
      (target != null && target!.trim().isNotEmpty)
          ? target
          : ((subnet != null && subnet!.trim().isNotEmpty) ? subnet : null);

  bool get hasCommand =>
      effectiveTarget != null ||
      adapterIp != null ||
      adapterName != null ||
      autoStart;

  /// Parses command line arguments (supports both `--flag value` and `--flag=value`).
  factory InterAppArguments.fromArgs(List<String> args) {
    String? target;
    String? subnet;
    String? adapterIp;
    String? adapterName;
    bool autoStart = false;
    int? controlPort;
    String? controlHost;
    String? controlToken;
    bool noControlServer = false;
    String? dataDir;

    String? readOpt(String flag, int index) {
      final arg = args[index];
      if (arg == flag && index + 1 < args.length) {
        return args[index + 1];
      }
      if (arg.startsWith('$flag=')) {
        return arg.substring(flag.length + 1);
      }
      return null;
    }

    for (int i = 0; i < args.length; i++) {
      final arg = args[i];
      if (arg == '--target' || arg.startsWith('--target=')) {
        target = readOpt('--target', i);
        if (arg == '--target' && i + 1 < args.length) i++;
      } else if (arg == '--subnet' || arg.startsWith('--subnet=')) {
        subnet = readOpt('--subnet', i);
        if (arg == '--subnet' && i + 1 < args.length) i++;
      } else if (arg == '--adapter-ip' || arg.startsWith('--adapter-ip=')) {
        adapterIp = readOpt('--adapter-ip', i);
        if (arg == '--adapter-ip' && i + 1 < args.length) i++;
      } else if (arg == '--adapter-name' || arg.startsWith('--adapter-name=')) {
        adapterName = readOpt('--adapter-name', i);
        if (arg == '--adapter-name' && i + 1 < args.length) i++;
      } else if (arg == '--auto-start') {
        autoStart = true;
      } else if (arg == '--control-port' || arg.startsWith('--control-port=')) {
        final raw = readOpt('--control-port', i);
        if (raw != null) controlPort = int.tryParse(raw.trim());
        if (arg == '--control-port' && i + 1 < args.length) i++;
      } else if (arg == '--control-host' || arg.startsWith('--control-host=')) {
        controlHost = readOpt('--control-host', i);
        if (arg == '--control-host' && i + 1 < args.length) i++;
      } else if (arg == '--control-token' || arg.startsWith('--control-token=')) {
        controlToken = readOpt('--control-token', i);
        if (arg == '--control-token' && i + 1 < args.length) i++;
      } else if (arg == '--no-control-server') {
        noControlServer = true;
      } else if (arg == '--data-dir' || arg.startsWith('--data-dir=')) {
        dataDir = readOpt('--data-dir', i);
        if (arg == '--data-dir' && i + 1 < args.length) i++;
      }
    }

    return InterAppArguments(
      target: target,
      subnet: subnet,
      adapterIp: adapterIp,
      adapterName: adapterName,
      autoStart: autoStart,
      controlPort: controlPort,
      controlHost: controlHost,
      controlToken: controlToken,
      noControlServer: noControlServer,
      dataDir: dataDir,
    );
  }

  /// Parses JSON payload received over loopback IPC socket.
  factory InterAppArguments.fromJson(Map<String, dynamic> json) {
    return InterAppArguments(
      target: json['target'] as String?,
      subnet: json['subnet'] as String?,
      adapterIp: json['adapterIp'] as String?,
      adapterName: json['adapterName'] as String?,
      autoStart: json['autoStart'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
    if (target != null) 'target': target,
    if (subnet != null) 'subnet': subnet,
    if (adapterIp != null) 'adapterIp': adapterIp,
    if (adapterName != null) 'adapterName': adapterName,
    'autoStart': autoStart,
  };
}
