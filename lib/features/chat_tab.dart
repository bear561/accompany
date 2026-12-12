import 'dart:async';

import 'package:flutter/material.dart';

import '../core/api_client.dart';
import '../core/format.dart';
import '../core/presence.dart';

class ChatTab extends StatefulWidget {
  const ChatTab({
    super.key,
    required this.api,
    required this.selfDeviceId,
    required this.messageStream,
    this.partnerName,
    this.active = true,
    this.presence,
    this.partnerSharing = true,
    this.partnerLastSeenAt,
    this.onRead,
  });

  final ApiClient api;
  final String? selfDeviceId;
  final Stream<Map<String, dynamic>> messageStream;
  final String? partnerName;
  final bool active;
  final Map<String, dynamic>? presence;
  final bool partnerSharing;
  final int? partnerLastSeenAt;
  final ValueChanged<int>? onRead;

  @override
  State<ChatTab> createState() => _ChatTabState();
}

class _ChatTabState extends State<ChatTab> {
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final List<Map<String, dynamic>> _messages = [];
  StreamSubscription<Map<String, dynamic>>? _sub;
  Timer? _timer;
  bool _sending = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
    _sub = widget.messageStream.listen(_onIncoming);
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _load());
  }

  @override
  void didUpdateWidget(covariant ChatTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) _markReadIfActive();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _timer?.cancel();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final res = await widget.api.messages(limit: 100);
      final rows = (res['messages'] as List?) ?? const [];
      if (!mounted) return;
      setState(() {
        _messages
          ..clear()
          ..addAll(rows.map((e) => Map<String, dynamic>.from(e as Map)));
        _loading = false;
      });
      _jumpToBottom();
      _markReadIfActive();
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _onIncoming(Map<String, dynamic> payload) {
    final id = payload['id']?.toString();
    if (id == null || _messages.any((m) => m['id'] == id)) return;
    setState(() => _messages.add(payload));
    _jumpToBottom();
    _markReadIfActive();
  }

  void _markReadIfActive() {
    if (!widget.active) return;
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    var maxAt = 0;
    for (final message in _messages) {
      final at = (message['created_at'] as num?)?.toInt() ?? 0;
      if (at > maxAt) maxAt = at;
    }
    if (maxAt > 0) widget.onRead?.call(maxAt);
  }

  void _jumpToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      final res = await widget.api.sendMessage(text);
      final message = Map<String, dynamic>.from(res['message'] as Map);
      if (!mounted) return;
      _input.clear();
      setState(() {
        if (!_messages.any((m) => m['id'] == message['id'])) {
          _messages.add(message);
        }
        _sending = false;
      });
      _jumpToBottom();
    } catch (_) {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        _presenceHeader(),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _messages.isEmpty
                  ? Center(
                      child: Text(
                        '还没有消息，说点什么吧',
                        style: TextStyle(color: scheme.outline),
                      ),
                    )
                  : ListView.builder(
                      controller: _scroll,
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                      itemCount: _messages.length,
                      itemBuilder: (context, i) => _bubble(_messages[i]),
                    ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _input,
                    minLines: 1,
                    maxLines: 4,
                    maxLength: 2000,
                    decoration: InputDecoration(
                      hintText: '给 ${widget.partnerName ?? '对方'} 发消息…',
                      counterText: '',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                    ),
                    onSubmitted: (_) => _send(),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  onPressed: _sending ? null : _send,
                  icon: _sending
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.send),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _presenceHeader() {
    final scheme = Theme.of(context).colorScheme;
    final sharing = widget.partnerSharing;
    final online = widget.presence?['online'] == 1;
    final screenOn = widget.presence?['screen_on'] == 1;
    final updatedAt = (widget.presence?['updated_at'] as num?)?.toInt();

    final dotColor = !sharing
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
      lastSeenAt: widget.partnerLastSeenAt,
    );
    final detail = online && updatedAt != null ? ' · ${timeAgo(updatedAt)}更新' : '';

    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 6, 18, 6),
      child: Row(
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              '$text$detail',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: scheme.outline),
            ),
          ),
        ],
      ),
    );
  }

  Widget _bubble(Map<String, dynamic> m) {
    final scheme = Theme.of(context).colorScheme;
    final mine = m['sender_device_id'] == widget.selfDeviceId;
    final text = m['text']?.toString() ?? '';
    final at = (m['created_at'] as num?)?.toInt();
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        constraints: const BoxConstraints(maxWidth: 280),
        decoration: BoxDecoration(
          color: mine ? scheme.primary : scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment:
              mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            Text(
              text,
              style: TextStyle(
                color: mine ? scheme.onPrimary : scheme.onSurface,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              clockOf(at),
              style: TextStyle(
                fontSize: 10,
                color: mine
                    ? scheme.onPrimary.withValues(alpha: 0.7)
                    : scheme.outline,
              ),
            ),
          ],
        ),
      ),
    );
  }
}