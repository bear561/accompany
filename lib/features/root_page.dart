import 'package:flutter/material.dart';

import '../core/native_bridge.dart';
import 'home_page.dart';
import 'onboarding_page.dart';
import 'pairing_page.dart';

/// 根据本机状态决定显示引导、配对还是主页。
class RootPage extends StatefulWidget {
  const RootPage({super.key});

  @override
  State<RootPage> createState() => _RootPageState();
}

class _RootPageState extends State<RootPage> with WidgetsBindingObserver {
  Map<String, dynamic>? _status;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    try {
      final status = await NativeBridge.status();
      // 配对后如果后台服务被系统停掉，打开 App 时重新拉起。
      if (status['paired'] == true && status['service_running'] != true) {
        try {
          await NativeBridge.startSharing();
        } catch (_) {
          // 服务启动失败不应阻塞界面；用户可以在设置页重试。
        }
      }
      if (!mounted) return;
      setState(() {
        _status = status;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_error != null && _status == null) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline, size: 40),
                const SizedBox(height: 12),
                Text('初始化失败：$_error', textAlign: TextAlign.center),
                const SizedBox(height: 16),
                FilledButton(onPressed: _load, child: const Text('重试')),
              ],
            ),
          ),
        ),
      );
    }

    final status = _status!;
    if (status['onboarding_done'] != true) {
      return OnboardingPage(onDone: _load);
    }
    // 引导走完后权限被撤销：直接回到使用情况访问这一步。
    if (status['has_usage_access'] != true) {
      return OnboardingPage(startAt: 2, onDone: _load);
    }
    if (status['paired'] != true) {
      return PairingPage(status: status, onPaired: _load);
    }
    return HomePage(status: status, onUnpaired: _load);
  }
}