import 'package:uuid/uuid.dart';

/// Provides a stable identifier for the current device across sync mutations.
abstract interface class DeviceIdentityProvider {
  /// Returns the unique identifier for this device.
  Future<String> getDeviceId();
}

/// In-memory [DeviceIdentityProvider] that generates and caches a UUID v4.
class InMemoryDeviceIdentityProvider implements DeviceIdentityProvider {
  String? _deviceId;

  InMemoryDeviceIdentityProvider({String? deviceId}) : _deviceId = deviceId;

  @override
  Future<String> getDeviceId() async {
    return _deviceId ??= const Uuid().v4();
  }
}
