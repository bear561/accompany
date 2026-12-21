import 'dart:async';

import 'package:flutter/material.dart';

import '../core/api_client.dart';
import '../core/native_bridge.dart';
import '../core/presence.dart';
import '../core/update_info.dart';
import 'chat_tab.dart';
import 'settings_tab.dart';
import 'status_tab.dart';
import 'usage_tab.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.status, required this.onUnpaired});

  final Map<String, dynamic> status;
  final VoidCallback onUnpaired;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  late final ApiClient _api;
  Map<String, dynamic>? _me;
  Map<String, dynamic>? _today;
  List<dynamic> _sessions = const [];
  int _index = 0;
  int _unread = 0;
  Map<String, dynamic> _notificationStatus = const {};
  String? _bannerText;
  String? _bannerTarget;
  Timer? _bannerTimer;
  Timer? _timer;
  StreamSubscription<Map<String, dynamic>>? _events;
  bool _refreshing = false;
  bool _sharing = true;
  String? _error;
  DateTime? _lastAutoRefresh;
  Map<String, dynamic>? _focus;
  bool _focusAllowed = false;
  bool _strictFocusAllowed = false;
  bool _strictModeChoice = false;
  bool _adminActive = false;
  bool _focusBusy = false;
  bool _usageAccess = true;
  bool _notificationsEnabled = true;
  bool _batteryUnrestricted = true;
  String _appVersionName = '';
  final StreamController<Map<String, dynamic>> _messageBus =
      StreamController<Map<String, dynamic>>.broadcast();

  @override
  void initState() {
    super.initState();
    _api = ApiClient(
      baseUrl: widget.status['server_url']?.toString() ?? '',
      token: widget.status['token']?.toString(),
    );
    _sharing = widget.status['sharing_enabled'] == true;
    _strictFocusAllowed = widget.status['strict_focus_allowed'] == true;
    _unread = (widget.status['unread_count'] as num?)?.toInt() ?? 0;
    WidgetsBinding.instance.addObserver(this);
    NativeBridge.setChatVisible(false);
    _consumePendingTab();
    _refresh();
    _maybeCheckUpdate();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _refresh());
    _events = NativeBridge.events.listen(_onEvent);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _bannerTimer?.cancel();
    _events?.cancel();
    NativeBridge.setChatVisible(false);
    _messageBus.close();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refresh();
      if (_index == 1) NativeBridge.setChatVisible(true);
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      NativeBridge.setChatVisible(false);
    }
  }

  void _onEvent(Map<String, dynamic> event) {
    final type = event['type']?.toString();
    final payload = event['payload'] is Map
        ? Map<String, dynamic>.from(event['payload'] as Map)
        : const <String, dynamic>{};

    if (type == 'unpaired') {
      widget.onUnpaired();
      return;
    }
    if (type == 'navigate') {
      _handleNavigate(payload['tab']?.toString());
      return;
    }
    if (type == 'message') {
      _messageBus.add(payload);
      final unread = (payload['unread'] as num?)?.toInt();
      if (mounted) {
        setState(() {
          if (unread != null) _unread = unread;
        });
      }
      if (_index != 1 &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
          _chatNotificationsWeak) {
        final name = payload['name']?.toString() ?? 'TA';
        final text = payload['text']?.toString() ?? '';
        _showBanner('$name：$text', 'chat');
      }
      return;
    }
    if (type == 'partner_online') {
      final name = payload['name']?.toString() ?? 'TA';
      _showBanner('$name 上线了', 'status');
      return;
    }
    if (type == 'presence' ||
        type == 'sharing' ||
        type == 'paired' ||
        type == 'focus' ||
        type == 'connection') {
      final now = DateTime.now();
      if (_lastAutoRefresh != null &&
          now.difference(_lastAutoRefresh!).inMilliseconds < 2000) {
        return;
      }
      _lastAutoRefresh = now;
      _refresh();
    }
  }

  bool get _chatNotificationsWeak {
    if (_notificationStatus['enabled'] == false) return true;
    final chat = _notificationStatus['chat'];
    final importance = chat is Map ? (chat['importance'] as num?)?.toInt() : null;
    return importance != null && importance < 4;
  }

  void _showBanner(String text, String target) {
    if (!mounted) return;
    _bannerTimer?.cancel();
    setState(() {
      _bannerText = text;
      _bannerTarget = target;
    });
    _bannerTimer = Timer(const Duration(seconds: 6), () {
      if (!mounted) return;
      setState(() {
        _bannerText = null;
        _bannerTarget = null;
      });
    });
  }

  void _selectTab(int value) {
    if (!mounted) return;
    setState(() {
      _index = value;
      if (value == 1) _unread = 0;
    });
    NativeBridge.setChatVisible(value == 1);
  }

  void _markChatRead(int until) {
    if (_index != 1) return;
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    NativeBridge.markChatRead(until: until);
    if (mounted && _unread != 0) setState(() => _unread = 0);
  }

  Future<void> _handleNavigate(String? tab) async {
    _selectTab(tab == 'chat' ? 1 : 0);
    await NativeBridge.consumePendingTab();
  }

  Future<void> _consumePendingTab() async {
    final tab = await NativeBridge.consumePendingTab();
    if (!mounted || tab == null) return;
    _selectTab(tab == 'chat' ? 1 : 0);
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      final me = await _api.me();
      final today = await _api.partnerToday();
      final sessions = await _api.partnerSessions(limit: 30);
      final focus = await _api.focus();
      final adminActive = await NativeBridge.isAdminActive();
      final usageAccess = await NativeBridge.hasUsageAccess();
      final notificationsEnabled = await NativeBridge.areNotificationsEnabled();
      final batteryUnrestricted = await NativeBridge.isBatteryUnrestricted();
      final appVersion = await NativeBridge.appVersion();
      final unread = _index == 1 ? 0 : await NativeBridge.unreadCount();
      final notificationStatus = await NativeBridge.notificationStatus();
      if (!mounted) return;
      setState(() {
        _me = me;
        _today = today;
        _sessions = (sessions['sessions'] as List?) ?? const [];
        _focus = focus['session'] is Map
            ? Map<String, dynamic>.from(focus['session'] as Map)
            : null;
        _sharing = me['device']?['sharing_enabled'] == true;
        _focusAllowed = me['device']?['focus_allowed'] == true;
        _adminActive = adminActive;
        _usageAccess = usageAccess;
        _notificationsEnabled = notificationsEnabled;
        _batteryUnrestricted = batteryUnrestricted;
        _appVersionName = appVersion['name']?.toString() ?? '';
        _unread = unread;
        _notificationStatus = notificationStatus;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e is ApiException ? e.code : 'network');
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _setSharing(bool value) async {
    setState(() => _sharing = value);
    if (value) {
      await NativeBridge.resumeSharing();
    } else {
      await NativeBridge.pauseSharing();
    }
    await Future<void>.delayed(const Duration(milliseconds: 400));
    await _refresh();
  }

  Future<void> _unpair() async {
    try {
      await _api.unpair();
    } catch (_) {
      // 服务端不可达时也允许本机解除，避免被卡住
    }
    await NativeBridge.clearPairing();
    widget.onUnpaired();
  }

  Future<void> _setFocusAllowed(bool value) async {
    setState(() => _focusAllowed = value);
    try {
      await _api.setFocusAllowed(value);
    } catch (_) {
      // 本地也记录，重连后以服务端为准
    }
    await NativeBridge.setFocusAllowed(value);
    await _refresh();
  }

  Future<void> _activateAdmin() async {
    try {
      await NativeBridge.activateAdmin();
    } catch (_) {
      _toast('无法打开设备管理器设置');
      return;
    }
    // 用户从系统页面回来后，RootPage 会触发刷新；这里也主动检查一次。
    final active = await NativeBridge.isAdminActive();
    if (mounted) setState(() => _adminActive = active);
  }

  Future<void> _setStrictFocusAllowed(bool value) async {
    setState(() {
      _strictFocusAllowed = value;
      if (!value) _strictModeChoice = false;
    });
    await NativeBridge.setStrictFocusAllowed(value);
  }

  Future<void> _startFocus(int minutes, {bool strict = false}) async {
    if (_focusBusy) return;
    setState(() => _focusBusy = true);
    try {
      final res = await _api.startFocus(minutes, strict: strict);
      final session = Map<String, dynamic>.from(res['session'] as Map);
      await NativeBridge.startLocalFocus(
        strict: strict,
        endsAt: (session['ends_at'] as num?)?.toInt() ?? 0,
      );
      await _refresh();
    } catch (_) {
      // 失败时保持可重试
    } finally {
      if (mounted) setState(() => _focusBusy = false);
    }
  }

  Future<void> _endFocus() async {
    if (_focusBusy) return;
    setState(() => _focusBusy = true);
    try {
      try {
        await _api.endFocus();
      } catch (_) {
        // 服务端不可达时也先结束本机专注，避免继续锁屏
      }
      try {
        await NativeBridge.endLocalFocus();
      } catch (_) {
        // ignore
      }
      await _refresh();
    } finally {
      if (mounted) setState(() => _focusBusy = false);
    }
  }

  Future<void> _maybeCheckUpdate({bool manual = false}) async {
    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      final last = await NativeBridge.lastUpdateCheckAt();
      if (!manual && now - last < const Duration(hours: 24).inMilliseconds) {
        return;
      }

      final abi = await NativeBridge.deviceAbi();
      final current = await NativeBridge.appVersion();
      final json = await _api.latestVersion(abi);
      if (json == null) {
        if (manual) _toast('服务器上还没有发布版本');
        return;
      }
      await NativeBridge.setLastUpdateCheckAt(now);

      final info = UpdateInfo.fromJson(json, _api.baseUrl);
      final currentCode = (current['code'] as num?)?.toInt() ?? 0;
      if (!UpdateInfo.isNewer(info.versionCode, currentCode)) {
        if (manual) _toast('已是最新版本');
        return;
      }
      if (!mounted) return;
      await _showUpdateDialog(info);
    } catch (_) {
      if (manual) _toast('检查更新失败，请检查网络');
    }
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _showUpdateDialog(UpdateInfo info) async {
    final wantsUpdate = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('发现新版本 ${info.versionName}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (info.notes.isNotEmpty) ...[
              Text(info.notes),
              const SizedBox(height: 12),
            ],
            Text(
              info.sizeLabel.isEmpty ? '安装包已准备好' : '安装包 ${info.sizeLabel}',
              style: TextStyle(
                color: Theme.of(context).colorScheme.outline,
                fontSize: 12.5,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('稍后'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('更新'),
          ),
        ],
      ),
    );
    if (wantsUpdate != true || !mounted) return;

    final allowed = await NativeBridge.canInstallPackages();
    if (!mounted) return;
    if (!allowed) {
      final go = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('需要允许安装应用'),
          content: const Text(
            '系统会拦截安装。到打开的设置里允许「陪伴」安装未知应用，'
            '回到 App 后再点一次更新即可。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('去设置'),
            ),
          ],
        ),
      );
      if (go == true) await NativeBridge.openInstallSettings();
      return;
    }

    await _downloadUpdate(info);
  }

  Future<void> _downloadUpdate(UpdateInfo info) async {
    final fileName = info.url.split('/').last;
    final resultFuture = showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const UpdateProgressDialog(),
    );
    await NativeBridge.downloadUpdate(
      url: info.url,
      sha256: info.sha256,
      fileName: fileName.isEmpty ? 'update.apk' : fileName,
    );
    final result = await resultFuture;
    if (result != null && mounted) _toast(result);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: _title(context),
        actions: [
          IconButton(
            onPressed: _refresh,
            icon: _refreshing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_bannerText != null) _banner(context),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _refresh,
              child: IndexedStack(
                index: _index,
                children: [
                  StatusTab(
                    me: _me,
                    today: _today,
                    error: _error,
                    notificationsEnabled: _notificationsEnabled,
                    onFixPermissions: () => _selectTab(3),
                    chatNotificationsWeak: _chatNotificationsWeak,
                    onFixChatNotifications: () =>
                        NativeBridge.openChannelSettings('chat_v2'),
                  ),
                  ChatTab(
                    api: _api,
                    selfDeviceId: widget.status['device_id']?.toString(),
                    messageStream: _messageBus.stream,
                    partnerName: _me?['partner']?['name']?.toString(),
                    active: _index == 1,
                    presence: _today?['presence'] is Map
                        ? Map<String, dynamic>.from(_today!['presence'] as Map)
                        : null,
                    partnerSharing:
                        _me?['partner']?['sharing_enabled'] == true,
                    partnerLastSeenAt:
                        (_me?['partner']?['last_seen_at'] as num?)?.toInt(),
                    onRead: _markChatRead,
                  ),
                  UsageTab(today: _today, sessions: _sessions, error: _error),
                  SettingsTab(
                    status: widget.status,
                    sharing: _sharing,
                    onSharingChanged: _setSharing,
                    onUnpair: _unpair,
                    focus: _focus,
                    focusAllowed: _focusAllowed,
                    adminActive: _adminActive,
                    focusBusy: _focusBusy,
                    strictFocusAllowed: _strictFocusAllowed,
                    strictModeChoice: _strictModeChoice,
                    onFocusAllowedChanged: _setFocusAllowed,
                    onStrictFocusAllowedChanged: _setStrictFocusAllowed,
                    onStrictModeChanged: (v) =>
                        setState(() => _strictModeChoice = v),
                    onActivateAdmin: _activateAdmin,
                    onStartFocus: (minutes, strict) =>
                        _startFocus(minutes, strict: strict),
                    onEndFocus: _endFocus,
                    usageAccess: _usageAccess,
                    notificationsEnabled: _notificationsEnabled,
                    batteryUnrestricted: _batteryUnrestricted,
                    appVersion: _appVersionName,
                    onCheckUpdate: () => _maybeCheckUpdate(manual: true),
                    notificationStatus: _notificationStatus,
                    onTestNotification: () =>
                        NativeBridge.sendTestNotification(),
                    onOpenChannelSettings: (id) =>
                        NativeBridge.openChannelSettings(id),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: _selectTab,
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.favorite_border),
            selectedIcon: Icon(Icons.favorite),
            label: '状态',
          ),
          NavigationDestination(
            icon: _chatIcon(Icons.chat_bubble_outline),
            selectedIcon: _chatIcon(Icons.chat_bubble),
            label: '聊天',
          ),
          const NavigationDestination(icon: Icon(Icons.bar_chart), label: '使用'),
          const NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings),
            label: '设置',
          ),
        ],
      ),
    );
  }

  Widget _title(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final partner = _me?['partner'];
    if (partner is! Map) return const Text('陪伴');

    final sharing = partner['sharing_enabled'] == true;
    final presence = _today?['presence'];
    final online = presence is Map && presence['online'] == 1;
    final screenOn = presence is Map && presence['screen_on'] == 1;
    final color = !sharing
        ? Colors.orange.shade700
        : online && screenOn
            ? Colors.green.shade600
            : online
                ? Colors.amber.shade700
                : scheme.outline;
    final text = presenceText(
      sharing: sharing,
      online: online,
      screenOn: screenOn,
      lastSeenAt: (partner['last_seen_at'] as num?)?.toInt(),
    );

    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => _selectTab(0),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('陪伴'),
            const SizedBox(width: 7),
            Tooltip(
              message: text,
              child: Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chatIcon(IconData icon) {
    return Badge(
      label: Text(_unread >= 99 ? '99+' : '$_unread'),
      isLabelVisible: _unread > 0,
      child: Icon(icon),
    );
  }

  Widget _banner(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(
          children: [
            Icon(
              Icons.chat_bubble_outline,
              size: 16,
              color: scheme.onPrimaryContainer,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _bannerText!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: scheme.onPrimaryContainer),
              ),
            ),
            TextButton(
              onPressed: () {
                final target = _bannerTarget;
                _bannerTimer?.cancel();
                setState(() {
                  _bannerText = null;
                  _bannerTarget = null;
                });
                _selectTab(target == 'chat' ? 1 : 0);
              },
              child: Text(_bannerTarget == 'chat' ? '查看' : '看看'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 下载进度框。由原生层通过 EventChannel 推送 update_progress / update_ready / update_failed。
class UpdateProgressDialog extends StatefulWidget {
  const UpdateProgressDialog({super.key});

  @override
  State<UpdateProgressDialog> createState() => _UpdateProgressDialogState();
}

class _UpdateProgressDialogState extends State<UpdateProgressDialog> {
  StreamSubscription<Map<String, dynamic>>? _sub;
  double? _progress;
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    _sub = NativeBridge.events.listen(_onEvent);
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _onEvent(Map<String, dynamic> event) {
    final type = event['type']?.toString();
    final payload = event['payload'] is Map
        ? Map<String, dynamic>.from(event['payload'] as Map)
        : const <String, dynamic>{};

    if (type == 'update_progress') {
      final total = (payload['total'] as num?)?.toInt() ?? 0;
      final received = (payload['received'] as num?)?.toInt() ?? 0;
      if (total > 0 && mounted) {
        setState(() => _progress = (received / total).clamp(0.0, 1.0));
      }
      return;
    }
    if (type == 'update_ready') {
      _close('下载完成，请按系统提示安装');
      return;
    }
    if (type == 'update_failed') {
      _close(_failureText(payload['reason']?.toString()));
    }
  }

  String _failureText(String? reason) => switch (reason) {
        'checksum' => '安装包校验失败，已删除',
        'install_permission' => '需要允许安装未知应用',
        'install_error' => '无法打开系统安装器',
        'http' => '服务器返回错误，下载失败',
        _ => '下载失败，请稍后重试',
      };

  void _close(String message) {
    if (_closed || !mounted) return;
    _closed = true;
    Navigator.of(context).pop(message);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('正在下载更新'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LinearProgressIndicator(value: _progress),
          const SizedBox(height: 12),
          Text(
            _progress == null ? '准备中…' : '${(_progress! * 100).round()}%',
            style: TextStyle(color: scheme.outline, fontSize: 12.5),
          ),
        ],
      ),
    );
  }
}