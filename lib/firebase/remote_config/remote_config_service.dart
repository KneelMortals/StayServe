import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/app_logger.dart';

final remoteConfigServiceProvider = Provider<RemoteConfigService>((ref) {
  return RemoteConfigService();
});

/// How often a cold app start may fetch a fresh Remote Config template.
///
/// Five minutes keeps an emergency update or maintenance switch responsive
/// without asking the network on every launch. Remote Config still serves
/// the cached values instantly when the interval has not elapsed.
const Duration remoteConfigMinimumFetchInterval = Duration(minutes: 5);

/// Parses a dotted app version (`1.0.3`, `v1.0.3`, `1.0.3+4`) into
/// `[major, minor, patch]`.
///
/// Returns `null` for a value that is not a plain dotted version, so a
/// malformed Remote Config value can never turn into a crash or block an
/// update check.
List<int>? parseAppVersion(String value) {
  var core = value.trim();
  if (core.startsWith('v') || core.startsWith('V')) {
    core = core.substring(1);
  }
  core = core.split('+').first.split('-').first.trim();
  if (core.isEmpty) return null;

  final parts = core.split('.');
  if (parts.length > 3) return null;

  final parsed = <int>[];
  for (final part in parts) {
    if (!RegExp(r'^\d+$').hasMatch(part)) return null;
    final number = int.tryParse(part);
    if (number == null || number < 0) return null;
    parsed.add(number);
  }
  while (parsed.length < 3) {
    parsed.add(0);
  }
  return parsed;
}

/// Compares two dotted app versions.
///
/// Returns `-1` when [current] is older, `1` when it is newer, and `0`
/// when they are equal (or either value is malformed — the update gate fails
/// open rather than locking users out of a working app).
int compareAppVersions(String current, String required) {
  final currentParts = parseAppVersion(current);
  final requiredParts = parseAppVersion(required);
  if (currentParts == null || requiredParts == null) return 0;

  for (var i = 0; i < 3; i++) {
    if (currentParts[i] < requiredParts[i]) return -1;
    if (currentParts[i] > requiredParts[i]) return 1;
  }
  return 0;
}

class RemoteConfigService {
  final FirebaseRemoteConfig _remoteConfig = FirebaseRemoteConfig.instance;

  Future<void> initialize() async {
    await _remoteConfig.setConfigSettings(
      RemoteConfigSettings(
        minimumFetchInterval: remoteConfigMinimumFetchInterval,
        fetchTimeout: const Duration(seconds: 10),
      ),
    );

    await _remoteConfig.setDefaults({
      'min_app_version': '1.0.0',
      'latest_version': '1.0.0',
      'force_update': false,
      'update_message':
          'A new version is available. Please update to continue.',
      'update_url_android': '',
      'update_url_ios': '',
      'maintenance_mode': false,
      'maintenance_message':
          'App is under maintenance. Please try again later.',
    });

    await fetchAndActivate();
  }

  Future<bool> fetchAndActivate() async {
    try {
      final fetched = await _remoteConfig.fetchAndActivate();
      return fetched;
    } catch (e) {
      AppLogger.warning('Remote Config fetch failed', error: e);
      return false;
    }
  }

  String getMinAppVersion() => _remoteConfig.getString('min_app_version');
  String getLatestVersion() => _remoteConfig.getString('latest_version');
  bool getForceUpdate() => _remoteConfig.getBool('force_update');
  String getUpdateMessage() => _remoteConfig.getString('update_message');
  String getUpdateUrlAndroid() => _remoteConfig.getString('update_url_android');
  String getUpdateUrlIos() => _remoteConfig.getString('update_url_ios');
  bool getMaintenanceMode() => _remoteConfig.getBool('maintenance_mode');
  String getMaintenanceMessage() =>
      _remoteConfig.getString('maintenance_message');

  // Version comparison helper
  int compareVersions(String current, String required) {
    return compareAppVersions(current, required);
  }

  bool isUpdateRequired(String currentVersion) {
    final minVersion = getMinAppVersion();
    return compareVersions(currentVersion, minVersion) < 0;
  }

  bool isForceUpdate(String currentVersion) {
    return getForceUpdate() && isUpdateRequired(currentVersion);
  }
}
