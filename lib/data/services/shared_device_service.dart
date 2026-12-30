import 'dart:async';
import 'dart:io';
import 'package:network_suite_shared/network_suite_shared_core.dart';
import '../../core/constants.dart';

class SharedDeviceResolvedInfo {
  final SharedDevice device;
  final String friendlyName;
  final String categoryKey;
  final String categoryLabel;

  const SharedDeviceResolvedInfo({
    required this.device,
    required this.friendlyName,
    required this.categoryKey,
    required this.categoryLabel,
  });
}

class SharedDeviceService {
  StreamSubscription<void>? _dbSubscription;
  final StreamController<void> _changeNotifier = StreamController<void>.broadcast();

  Stream<void> get onDatabaseChanged => _changeNotifier.stream;

  Future<void> init() async {
    try {
      if (!SharedDeviceDatabase.instance.isInitialized) {
        await SharedDeviceDatabase.instance.init();
      }
      _dbSubscription = SharedDeviceDatabase.instance.onDatabaseChanged.listen((_) {
        _changeNotifier.add(null);
      });
    } catch (e) {
      stderr.writeln('SharedDeviceDatabase init warning: $e');
    }
  }

  void dispose() {
    _dbSubscription?.cancel();
    _changeNotifier.close();
  }

  /// Looks up a device in `shared_devices.db` by MAC address.
  SharedDevice? getDeviceByMac(String rawMac) {
    if (!SharedDeviceDatabase.instance.isInitialized) return null;
    final normalized = SharedDevice.normalizeMac(rawMac);
    try {
      return SharedDeviceDatabase.instance.getDeviceByMac(normalized);
    } catch (_) {
      return null;
    }
  }

  /// Resolves unified category key/label and friendly name for a MAC address (pure Dart).
  SharedDeviceResolvedInfo? resolveDeviceInfo(String rawMac) {
    final dev = getDeviceByMac(rawMac);
    if (dev == null) return null;

    final rawKey = (dev.deviceType ?? 'other').trim().toLowerCase();
    final label = DeviceCategory.fromKey(rawKey).label;

    return SharedDeviceResolvedInfo(
      device: dev,
      friendlyName: dev.name,
      categoryKey: rawKey.isNotEmpty ? rawKey : 'other',
      categoryLabel: label,
    );
  }

  /// Updates full metadata (name, device type, vendor, notes).
  void updateDeviceDetails(
    String rawMac, {
    String? name,
    String? deviceType,
    String? vendor,
    String? notes,
  }) {
    if (!SharedDeviceDatabase.instance.isInitialized) return;
    final normalized = SharedDevice.normalizeMac(rawMac);
    SharedDeviceDatabase.instance.updateDeviceDetails(
      normalized,
      name: name?.trim(),
      deviceType: deviceType,
      vendor: vendor?.trim(),
      notes: notes?.trim(),
    );
    _changeNotifier.add(null);
  }

  /// Registers a newly discovered device in `shared_devices.db`.
  void registerDevice({
    required String rawMac,
    required String name,
    String? vendor,
    String? deviceType,
    String? notes,
    String sourceApp = AppConstants.sourceAppName,
  }) {
    if (!SharedDeviceDatabase.instance.isInitialized) return;
    final normalized = SharedDevice.normalizeMac(rawMac);
    final now = DateTime.now().toUtc();
    final device = SharedDevice(
      macAddress: normalized,
      name: name.trim().isNotEmpty ? name.trim() : 'Device $normalized',
      vendor: vendor,
      deviceType: deviceType ?? 'other',
      notes: notes,
      sourceApp: sourceApp,
      createdAt: now,
      updatedAt: now,
    );
    SharedDeviceDatabase.instance.upsertDevice(device);
    _changeNotifier.add(null);
  }

  /// Flags [rawMac] as an active IGMP Querier in `shared_devices.db`.
  void markIgmpQuerier(
    String rawMac, {
    DateTime? seenAt,
    String? igmpVersion,
    String? name,
    String? vendor,
    bool exclusive = false,
  }) {
    if (!SharedDeviceDatabase.instance.isInitialized) return;
    final normalized = SharedDevice.normalizeMac(rawMac);
    if (!SharedDevice.isValidMac(normalized)) return;
    SharedDeviceDatabase.instance.markIgmpQuerier(
      normalized,
      seenAt: seenAt,
      igmpVersion: igmpVersion,
      name: name,
      vendor: vendor,
      sourceApp: AppConstants.sourceAppName,
      exclusive: exclusive,
    );
    _changeNotifier.add(null);
  }

  /// Retrieves devices flagged as IGMP Queriers in `shared_devices.db`.
  List<SharedDevice> getIgmpQueriers({Duration? activeWithin}) {
    if (!SharedDeviceDatabase.instance.isInitialized) return const [];
    return SharedDeviceDatabase.instance.getIgmpQueriers(activeWithin: activeWithin);
  }
}
