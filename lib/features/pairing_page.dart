import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api_client.dart';
import '../core/format.dart';
import '../core/native_bridge.dart';

class PairingPage extends StatefulWidget {
  const PairingPage({super.key, required this.status, required this.onPaired});

  final Map<String, dynamic> status;
  final VoidCallback onPaired;

  @override
  State<PairingPage> createState() => _PairingPageState();
}

class _PairingPageState extends State<PairingPage> {
  late final TextEditingController _server =
      TextEditingController(text: widget.status['server_url']?.toString() ?? '');
  final TextEditingController _code = TextEditingController();

  bool _joinMode = false;
  bool _busy = false;
  String? _error;
  String? _createdCode;
  String? _createdToken;
  Timer? _poll;

  @override
  void dispose() {
    _poll?.cancel();
    _server.dispose();
    _code.dispose();
    super.dispose();
  }

  String get _deviceName => widget.status['device_name']?.toString() ?? 'Android';

  String? _validateServer() {
    final url = _server.text.trim();
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      return '服务器地址要以 http:// 或 https:// 开头';
    }
    return null;
  }

  String _friendlyError(Object error) {
    if (error is ApiException) {
      return switch (error.code) {
        'invalid_code' => '配对码格式不对',
        'code_not_found' => '配对码不存在',
        'code_used' => '这个配对码已经被用过了',
        'code_expired' => '配对码已过期，让她重新生成一个',
        'pair_full' => '这一对已经有两个人了',
        'too_many_attempts' => '尝试次数太多，等一分钟再试',
        'unauthorized' => '登录已失效，请重新配对',
        _ => '服务器返回错误（${error.code}）',
      };
    }
    return '连不上服务器，检查地址和网络后重试';
  }

  Future<void> _create() async {
    final invalid = _validateServer();
    if (invalid != null) {
      setState(() => _error = invalid);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final url = _server.text.trim();
    try {
      final api = ApiClient(baseUrl: url);
      final res = await api.createPair(_deviceName);
      await NativeBridge.savePairing(
        serverUrl: url,
        token: res['token'].toString(),
        deviceId: res['device_id'].toString(),
        pairId: res['pair_id'].toString(),
      );
      await NativeBridge.startSharing();
      if (!mounted) return;
      setState(() {
        _createdCode = res['code'].toString();
        _createdToken = res['token'].toString();
        _busy = false;
      });
      _startPolling(url, _createdToken!);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _friendlyError(e);
      });
    }
  }

  void _startPolling(String url, String token) {
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 3), (_) async {
      try {
        final me = await ApiClient(baseUrl: url, token: token).me();
        if (me['partner'] != null) {
          _poll?.cancel();
          if (mounted) widget.onPaired();
        }
      } catch (_) {
        // 网络抖动时继续等下一次
      }
    });
  }

  Future<void> _join() async {
    final invalid = _validateServer();
    if (invalid != null) {
      setState(() => _error = invalid);
      return;
    }
    final code = _code.text.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (code.length != 6) {
      setState(() => _error = '请输入 6 位配对码');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final url = _server.text.trim();
    try {
      final api = ApiClient(baseUrl: url);
      final res = await api.joinPair(code, _deviceName);
      await NativeBridge.savePairing(
        serverUrl: url,
        token: res['token'].toString(),
        deviceId: res['device_id'].toString(),
        pairId: res['pair_id'].toString(),
      );
      await NativeBridge.startSharing();
      if (mounted) widget.onPaired();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _friendlyError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('配对')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_createdCode != null) _waitingView(scheme) else _pairingView(scheme),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pairingView(ColorScheme scheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '先连接服务器',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Text(
          '两台手机要填同一个地址。自己用的话，先填电脑的局域网地址或 adb reverse 的 127.0.0.1。',
          style: TextStyle(color: scheme.outline, height: 1.5, fontSize: 13),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _server,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            labelText: '服务器地址',
            hintText: 'http://192.168.1.10:8787',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 22),
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              Expanded(
                child: _segment(
                  label: '我来创建',
                  selected: !_joinMode,
                  onTap: () => setState(() => _joinMode = false),
                ),
              ),
              Expanded(
                child: _segment(
                  label: '我有配对码',
                  selected: _joinMode,
                  onTap: () => setState(() => _joinMode = true),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        if (!_joinMode) ...[
          SectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('创建一个 6 位配对码', style: TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Text(
                  '生成后把这 6 位码告诉她，在她的手机上输入即可。配对码 10 分钟内有效。',
                  style: TextStyle(color: scheme.outline, height: 1.5, fontSize: 13),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            height: 52,
            child: FilledButton(
              onPressed: _busy ? null : _create,
              child: _busy
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('生成配对码'),
            ),
          ),
        ] else ...[
          TextField(
            controller: _code,
            textCapitalization: TextCapitalization.characters,
            maxLength: 6,
            style: const TextStyle(fontSize: 24, letterSpacing: 8, fontWeight: FontWeight.w700),
            decoration: const InputDecoration(
              labelText: '6 位配对码',
              border: OutlineInputBorder(),
              counterText: '',
            ),
            onSubmitted: (_) => _join(),
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            height: 52,
            child: FilledButton(
              onPressed: _busy ? null : _join,
              child: _busy
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('加入'),
            ),
          ),
        ],
        if (_error != null) ...[
          const SizedBox(height: 16),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: scheme.errorContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              _error!,
              style: TextStyle(color: scheme.onErrorContainer, fontSize: 13),
            ),
          ),
        ],
      ],
    );
  }

  Widget _waitingView(ColorScheme scheme) {
    return Column(
      children: [
        const SizedBox(height: 30),
        Container(
          width: 74,
          height: 74,
          decoration: BoxDecoration(
            color: scheme.primary.withValues(alpha: 0.12),
            shape: BoxShape.circle,
          ),
          child: Icon(Icons.favorite, color: scheme.primary, size: 34),
        ),
        const SizedBox(height: 22),
        const Text(
          '把配对码告诉她',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Text(
          '让她在自己的手机上选择「我有配对码」并输入',
          style: TextStyle(color: scheme.outline, fontSize: 13),
        ),
        const SizedBox(height: 26),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 26),
          decoration: BoxDecoration(
            color: scheme.primary.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: scheme.primary.withValues(alpha: 0.25)),
          ),
          child: Column(
            children: [
              Text(
                _createdCode!,
                style: TextStyle(
                  fontSize: 40,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 10,
                  color: scheme.primary,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '10 分钟内有效',
                style: TextStyle(color: scheme.outline, fontSize: 12),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: _createdCode!));
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('已复制配对码')),
                  );
                },
                icon: const Icon(Icons.copy, size: 18),
                label: const Text('复制'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () {
                  _poll?.cancel();
                  setState(() {
                    _createdCode = null;
                    _createdToken = null;
                  });
                },
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('重新开始'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 26),
        const SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        const SizedBox(height: 10),
        Text(
          '等待对方加入…',
          style: TextStyle(color: scheme.outline, fontSize: 13),
        ),
      ],
    );
  }

  Widget _segment({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: selected ? scheme.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(11),
          boxShadow: selected
              ? [BoxShadow(color: Colors.black.withValues(alpha: 0.06), blurRadius: 8)]
              : null,
        ),
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? scheme.onSurface : scheme.outline,
            ),
          ),
        ),
      ),
    );
  }
}