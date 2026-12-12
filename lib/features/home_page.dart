import 'dart:async';

import 'package:flutter/material.dart';

import '../core/api_client.dart';
import '../core/native_bridge.dart';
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
    WidgetsBinding.instance.addObserver(this);
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _refresh());
    _events = NativeBridge.events.listen(_onEvent);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _events?.cancel();
    _messageBus.close();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  void _onEvent(Map<String, dynamic> event) {
    final type = event['type']?.toString();
    if (type == 'unpaired') {
      widget.onUnpaired();
      return;
    }
    if (type == 'message') {
      final payload = event['payload'];
      if (payload is Map) {
        _messageBus.add(Map<String, dynamic>.from(payload));
      }
      return;
    }
    if (type == 'presence' || type == 'sharing' || type == 'paired' || type == 'focus') {
      final now = DateTime.now();
      if (_lastAutoRefresh != null &&
          now.difference(_lastAutoRefresh!).inMilliseconds < 2000) {
        return;
      }
      _lastAutoRefresh = now;
      _refresh();
    }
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
    await NativeBridge.activateAdmin();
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
      await _api.endFocus();
      await _refresh();
    } catch (_) {
      // ignore
    } finally {
      if (mounted) setState(() => _focusBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('陪伴'),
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
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: IndexedStack(
          index: _index,
          children: [
            StatusTab(
              me: _me,
              today: _today,
              error: _error,
              notificationsEnabled: _notificationsEnabled,
              onFixPermissions: () => setState(() => _index = 3),
            ),
            ChatTab(
              api: _api,
              selfDeviceId: widget.status['device_id']?.toString(),
              messageStream: _messageBus.stream,
              partnerName: _me?['partner']?['name']?.toString(),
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
              onStrictModeChanged: (v) => setState(() => _strictModeChoice = v),
              onActivateAdmin: _activateAdmin,
              onStartFocus: (minutes, strict) => _startFocus(minutes, strict: strict),
              onEndFocus: _endFocus,
              usageAccess: _usageAccess,
              notificationsEnabled: _notificationsEnabled,
              batteryUnrestricted: _batteryUnrestricted,
            ),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (value) => setState(() => _index = value),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.favorite_border), selectedIcon: Icon(Icons.favorite), label: '状态'),
          NavigationDestination(icon: Icon(Icons.chat_bubble_outline), selectedIcon: Icon(Icons.chat_bubble), label: '聊天'),
          NavigationDestination(icon: Icon(Icons.bar_chart), label: '使用'),
          NavigationDestination(icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings), label: '设置'),
        ],
      ),
    );
  }
}