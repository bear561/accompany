import 'package:flutter/services.dart';

/// 与 Kotlin 层的桥接。采集、长连接、通知、凭据都由原生持有。
class NativeBridge {
  static const MethodChannel _control = MethodChannel('accompany/control');
  static const EventChannel _events = EventChannel('accompany/events');

  static Stream<Map<String, dynamic>> get events => _events
      .receiveBroadcastStream()
      .map((event) => Map<String, dynamic>.from(event as Map));

  static Future<Map<String, dynamic>> status() async {
    final raw = await _control.invokeMethod<Map<dynamic, dynamic>>('getStatus');
    return Map<String, dynamic>.from(raw ?? const {});
  }

  static Future<String> deviceName() async =>
      await _control.invokeMethod<String>('getDeviceName') ?? 'Android';

  static Future<void> savePairing({
    required String serverUrl,
    required String token,
    required String deviceId,
    required String pairId,
  }) =>
      _control.invokeMethod('savePairing', {
        'serverUrl': serverUrl,
        'token': token,
        'deviceId': deviceId,
        'pairId': pairId,
      });

  static Future<void> clearPairing() => _control.invokeMethod('clearPairing');

  static Future<void> setServerUrl(String url) =>
      _control.invokeMethod('setServerUrl', {'url': url});

  static Future<void> startSharing() => _control.invokeMethod('startSharing');

  static Future<void> stopSharing() => _control.invokeMethod('stopSharing');

  static Future<void> pauseSharing() => _control.invokeMethod('pauseSharing');

  static Future<void> resumeSharing() => _control.invokeMethod('resumeSharing');

  static Future<void> openUsageAccess() =>
      _control.invokeMethod('openUsageAccessSettings');

  static Future<void> openBatterySettings() =>
      _control.invokeMethod('openBatterySettings');

  static Future<void> openNotificationSettings() =>
      _control.invokeMethod('openNotificationSettings');

  static Future<bool> requestNotificationPermission() async =>
      await _control.invokeMethod<bool>('requestNotificationPermission') ?? false;

  static Future<bool> areNotificationsEnabled() async =>
      await _control.invokeMethod<bool>('areNotificationsEnabled') ?? false;

  static Future<void> setChatVisible(bool visible) =>
      _control.invokeMethod('setChatVisible', {'visible': visible});

  static Future<void> markChatRead({required int until}) =>
      _control.invokeMethod('markChatRead', {'until': until});

  static Future<int> unreadCount() async =>
      await _control.invokeMethod<int>('getUnread') ?? 0;

  static Future<Map<String, dynamic>> notificationStatus() async {
    final raw = await _control
        .invokeMethod<Map<dynamic, dynamic>>('getNotificationStatus');
    return Map<String, dynamic>.from(raw ?? const {});
  }

  static Future<void> openChannelSettings(String channelId) =>
      _control.invokeMethod('openChannelSettings', {'channelId': channelId});

  static Future<void> sendTestNotification() =>
      _control.invokeMethod('testNotification');

  static Future<String?> consumePendingTab() async =>
      await _control.invokeMethod<String>('consumePendingTab');

  static Future<bool> isBatteryUnrestricted() async =>
      await _control.invokeMethod<bool>('isBatteryUnrestricted') ?? false;

  static Future<void> completeOnboarding() =>
      _control.invokeMethod('completeOnboarding');

  static Future<bool> hasUsageAccess() async =>
      await _control.invokeMethod<bool>('hasUsageAccess') ?? false;

  static Future<void> setFocusAllowed(bool allowed) =>
      _control.invokeMethod('setFocusAllowed', {'allowed': allowed});

  static Future<void> setStrictFocusAllowed(bool allowed) =>
      _control.invokeMethod('setStrictFocusAllowed', {'allowed': allowed});

  static Future<void> startLocalFocus({required bool strict, required int endsAt}) =>
      _control.invokeMethod('startLocalFocus', {'strict': strict, 'endsAt': endsAt});

  static Future<void> endLocalFocus() =>
      _control.invokeMethod('endLocalFocus');

  static Future<Map<String, dynamic>> appVersion() async {
    final raw = await _control.invokeMethod<Map<dynamic, dynamic>>('getAppVersion');
    return Map<String, dynamic>.from(raw ?? const {});
  }

  static Future<String> deviceAbi() async =>
      await _control.invokeMethod<String>('getDeviceAbi') ?? 'arm64-v8a';

  static Future<bool> canInstallPackages() async =>
      await _control.invokeMethod<bool>('canInstallPackages') ?? false;

  static Future<void> openInstallSettings() =>
      _control.invokeMethod('openInstallSettings');

  static Future<void> downloadUpdate({
    required String url,
    required String sha256,
    required String fileName,
  }) =>
      _control.invokeMethod('downloadUpdate', {
        'url': url,
        'sha256': sha256,
        'fileName': fileName,
      });

  static Future<int> lastUpdateCheckAt() async =>
      await _control.invokeMethod<int>('getLastUpdateCheckAt') ?? 0;

  static Future<void> setLastUpdateCheckAt(int ms) =>
      _control.invokeMethod('setLastUpdateCheckAt', {'ms': ms});

  static Future<bool> isAdminActive() async =>
      await _control.invokeMethod<bool>('isAdminActive') ?? false;

  static Future<bool> activateAdmin() async =>
      await _control.invokeMethod<bool>('activateAdmin') ?? false;

  static Future<bool> lockScreen() async =>
      await _control.invokeMethod<bool>('lockScreen') ?? false;
}