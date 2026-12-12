import 'dart:async';

import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/native_bridge.dart';

class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key, required this.onDone, this.startAt = 1});

  final VoidCallback onDone;

  /// 1..5。使用情况访问被撤销时从第 2 步开始。
  final int startAt;

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> with WidgetsBindingObserver {
  late int _step;
  bool _usage = false;
  bool _notifications = false;
  bool _battery = false;
  bool _loading = true;
  bool _notificationsDenied = false;
  int? _pendingStep;
  Timer? _advanceTimer;

  @override
  void initState() {
    super.initState();
    _step = widget.startAt.clamp(1, 5);
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    _advanceTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh(allowAutoAdvance: true);
  }

  bool _granted(int step) => switch (step) {
        2 => _usage,
        3 => _notifications,
        4 => _battery,
        _ => true,
      };

  Future<void> _refresh({bool allowAutoAdvance = false}) async {
    final results = await Future.wait([
      NativeBridge.hasUsageAccess(),
      NativeBridge.areNotificationsEnabled(),
      NativeBridge.isBatteryUnrestricted(),
    ]);
    if (!mounted) return;
    setState(() {
      _usage = results[0];
      _notifications = results[1];
      _battery = results[2];
      _loading = false;
    });
    if (allowAutoAdvance && _pendingStep == _step && _granted(_step)) {
      _pendingStep = null;
      _advanceTimer?.cancel();
      _advanceTimer = Timer(const Duration(milliseconds: 300), () {
        if (mounted) _next();
      });
    }
  }

  void _next() {
    _pendingStep = null;
    if (_step < 5) setState(() => _step++);
  }

  void _back() {
    if (_step > widget.startAt) setState(() => _step--);
  }

  Future<void> _openUsage() async {
    _pendingStep = 2;
    await NativeBridge.openUsageAccess();
  }

  Future<void> _askNotifications() async {
    _pendingStep = 3;
    final granted = await NativeBridge.requestNotificationPermission();
    if (!mounted) return;
    if (!granted) setState(() => _notificationsDenied = true);
    await _refresh(allowAutoAdvance: true);
  }

  Future<void> _openBattery() async {
    _pendingStep = 4;
    await NativeBridge.openBatterySettings();
  }

  Future<void> _finish() async {
    await NativeBridge.completeOnboarding();
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final canBack = _step > widget.startAt;
    return PopScope(
      canPop: !canBack,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('设置权限'),
          leading: canBack
              ? IconButton(
                  onPressed: _back,
                  icon: const Icon(Icons.arrow_back),
                )
              : null,
        ),
        body: SafeArea(
          child: Column(
            children: [
              _stepDots(context),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
                  child: _loading
                      ? const Padding(
                          padding: EdgeInsets.only(top: 120),
                          child: Center(child: CircularProgressIndicator()),
                        )
                      : AnimatedSwitcher(
                          duration: const Duration(milliseconds: 180),
                          child: KeyedSubtree(
                            key: ValueKey(_step),
                            child: _stepBody(context),
                          ),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _stepDots(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = 1; i <= 5; i++)
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              margin: const EdgeInsets.symmetric(horizontal: 3),
              width: i == _step ? 18 : 6,
              height: 6,
              decoration: BoxDecoration(
                color: i <= _step ? scheme.primary : scheme.outlineVariant,
                borderRadius: BorderRadius.circular(99),
              ),
            ),
        ],
      ),
    );
  }

  Widget _stepBody(BuildContext context) {
    return switch (_step) {
      1 => _welcomeStep(context),
      2 => _usageStep(context),
      3 => _notificationsStep(context),
      4 => _batteryStep(context),
      _ => _doneStep(context),
    };
  }

  Widget _welcomeStep(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Center(
          child: Container(
            width: 84,
            height: 84,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [scheme.primary, scheme.tertiary],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.favorite, color: Colors.white, size: 40),
          ),
        ),
        const SizedBox(height: 24),
        const Center(
          child: Text(
            '只属于你们俩的陪伴',
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(height: 8),
        Center(
          child: Text(
            '互相看到在线状态和使用习惯。\n双方都可以随时暂停或解除。',
            textAlign: TextAlign.center,
            style: TextStyle(color: scheme.outline, height: 1.5),
          ),
        ),
        const SizedBox(height: 28),
        SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('会共享', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
              _bullet(context, '在线 / 息屏 / 离线与最后在线时间'),
              _bullet(context, '当前正在使用的 App'),
              _bullet(context, '当天各 App 的使用时长排行'),
              _bullet(context, '解锁次数、亮屏时长、电量'),
              const SizedBox(height: 18),
              const Text('不会共享', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
              _bullet(context, '聊天内容、截图、键盘输入', muted: true),
              _bullet(context, '位置、通讯录、相册', muted: true),
            ],
          ),
        ),
        const SizedBox(height: 24),
        _primaryButton(context, label: '继续', onPressed: _next),
      ],
    );
  }

  Widget _usageStep(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '使用情况访问',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Text(
          '安卓要求手动开启这个权限，App 无法自己获取。开启后按返回键回到这里即可。',
          style: TextStyle(color: scheme.outline, height: 1.5, fontSize: 13),
        ),
        const SizedBox(height: 20),
        _permissionStatusCard(
          context,
          icon: Icons.query_stats,
          title: '使用情况访问',
          ok: _usage,
          required: true,
        ),
        const SizedBox(height: 20),
        _primaryButton(
          context,
          label: _usage ? '继续' : '去开启使用情况访问',
          onPressed: _usage ? _next : _openUsage,
        ),
        if (!_usage) ...[
          const SizedBox(height: 6),
          Center(
            child: TextButton(onPressed: _refresh, child: const Text('重新检查')),
          ),
        ],
      ],
    );
  }

  Widget _notificationsStep(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '通知提醒',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Text(
          '对方上线、发消息时提醒你。不给通知权限，App 就只能等你打开时才知道。',
          style: TextStyle(color: scheme.outline, height: 1.5, fontSize: 13),
        ),
        const SizedBox(height: 20),
        _permissionStatusCard(
          context,
          icon: Icons.notifications_none,
          title: '通知提醒',
          ok: _notifications,
        ),
        const SizedBox(height: 20),
        if (_notifications)
          _primaryButton(context, label: '继续', onPressed: _next)
        else ...[
          _primaryButton(context, label: '立即开启', onPressed: _askNotifications),
          if (_notificationsDenied) ...[
            const SizedBox(height: 6),
            Text(
              '系统没有允许。可以在系统设置里手动打开。',
              style: TextStyle(color: scheme.outline, fontSize: 12.5),
            ),
            Center(
              child: TextButton(
                onPressed: NativeBridge.openNotificationSettings,
                child: const Text('打开系统通知设置'),
              ),
            ),
          ],
          Center(
            child: TextButton(onPressed: _next, child: const Text('稍后')),
          ),
        ],
      ],
    );
  }

  Widget _batteryStep(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '后台运行',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Text(
          '设为「不限制」，系统才不会在息屏后把 App 清理掉。部分国产 ROM 需要到省电策略里单独设置。',
          style: TextStyle(color: scheme.outline, height: 1.5, fontSize: 13),
        ),
        const SizedBox(height: 20),
        _permissionStatusCard(
          context,
          icon: Icons.battery_saver_outlined,
          title: '后台运行',
          ok: _battery,
        ),
        if (!_battery) ...[
          const SizedBox(height: 10),
          Text(
            '如果这里始终显示未开启，去 系统设置 → 电池 → 应用省电策略，设为「无限制」。',
            style: TextStyle(color: scheme.outline, height: 1.5, fontSize: 12),
          ),
        ],
        const SizedBox(height: 20),
        if (_battery)
          _primaryButton(context, label: '继续', onPressed: _next)
        else ...[
          _primaryButton(context, label: '关闭电池优化', onPressed: _openBattery),
          Center(
            child: TextButton(onPressed: _next, child: const Text('稍后')),
          ),
        ],
      ],
    );
  }

  Widget _doneStep(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '权限检查',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Text(
          '下面两项不影响基本使用，之后可以在设置里随时打开。',
          style: TextStyle(color: scheme.outline, height: 1.5, fontSize: 13),
        ),
        const SizedBox(height: 20),
        SectionCard(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 16),
          child: Column(
            children: [
              _doneRow(context, '使用情况访问', _usage),
              Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.4)),
              _doneRow(context, '通知提醒', _notifications),
              Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.4)),
              _doneRow(context, '后台运行', _battery),
            ],
          ),
        ),
        const SizedBox(height: 24),
        _primaryButton(
          context,
          label: '开始配对',
          onPressed: _usage ? _finish : null,
        ),
        if (!_usage) ...[
          const SizedBox(height: 8),
          Center(
            child: Text(
              '请先完成使用情况访问授权',
              style: TextStyle(color: scheme.error, fontSize: 12.5),
            ),
          ),
        ],
      ],
    );
  }

  Widget _permissionStatusCard(
    BuildContext context, {
    required IconData icon,
    required String title,
    required bool ok,
    bool required = false,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return SectionCard(
      child: Row(
        children: [
          Icon(icon, color: ok ? Colors.green : scheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
                if (required) ...[
                  const SizedBox(height: 2),
                  Text(
                    '必须开启',
                    style: TextStyle(color: scheme.outline, fontSize: 11.5),
                  ),
                ],
              ],
            ),
          ),
          StatusPill(
            text: ok ? '已开启' : '未开启',
            color: ok ? Colors.green : scheme.error,
          ),
        ],
      ),
    );
  }

  Widget _doneRow(BuildContext context, String title, bool ok) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          Icon(
            ok ? Icons.check_circle : Icons.radio_button_unchecked,
            size: 18,
            color: ok ? Colors.green : scheme.outline,
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(title, style: const TextStyle(fontSize: 14))),
          Text(
            ok ? '已开启' : '未开启',
            style: TextStyle(
              color: ok ? Colors.green : scheme.outline,
              fontSize: 12.5,
            ),
          ),
        ],
      ),
    );
  }

  Widget _primaryButton(
    BuildContext context, {
    required String label,
    VoidCallback? onPressed,
  }) {
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: FilledButton(onPressed: onPressed, child: Text(label)),
    );
  }

  Widget _bullet(BuildContext context, String text, {bool muted = false}) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: muted ? scheme.outlineVariant : scheme.primary,
                shape: BoxShape.circle,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                height: 1.4,
                color: muted ? scheme.outline : scheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}