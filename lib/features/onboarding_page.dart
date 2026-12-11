import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/native_bridge.dart';

class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> with WidgetsBindingObserver {
  bool _hasAccess = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final granted = await NativeBridge.hasUsageAccess();
    if (mounted) setState(() => _hasAccess = granted);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 32),
          child: Column(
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
              const SizedBox(height: 18),
              SectionCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          _hasAccess ? Icons.check_circle : Icons.lock_outline,
                          color: _hasAccess ? Colors.green : scheme.primary,
                        ),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Text(
                            '使用情况访问权限',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        StatusPill(
                          text: _hasAccess ? '已开启' : '未开启',
                          color: _hasAccess ? Colors.green : scheme.error,
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      '安卓要求手动开启这个权限，App 无法自己获取。开启后按返回键回到这里即可。',
                      style: TextStyle(color: scheme.outline, height: 1.5, fontSize: 13),
                    ),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.tonal(
                        onPressed: NativeBridge.openUsageAccess,
                        child: const Text('去开启使用情况访问'),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: NativeBridge.openBatterySettings,
                      icon: const Icon(Icons.battery_saver, size: 18),
                      label: const Text('电池优化'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: NativeBridge.requestNotificationPermission,
                      icon: const Icon(Icons.notifications_none, size: 18),
                      label: const Text('通知权限'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 26),
              SizedBox(
                width: double.infinity,
                height: 52,
                child: FilledButton(
                  onPressed: _hasAccess ? widget.onDone : null,
                  child: Text(_hasAccess ? '继续' : '开启权限后继续'),
                ),
              ),
              const SizedBox(height: 8),
              Center(
                child: TextButton(
                  onPressed: _check,
                  child: const Text('重新检查权限'),
                ),
              ),
            ],
          ),
        ),
      ),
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