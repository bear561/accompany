import 'package:flutter/material.dart';

import '../core/format.dart';

class StatusTab extends StatelessWidget {
  const StatusTab({
    super.key,
    required this.me,
    required this.today,
    this.error,
    this.notificationsEnabled = true,
    this.onFixPermissions,
    this.chatNotificationsWeak = false,
    this.onFixChatNotifications,
  });

  final Map<String, dynamic>? me;
  final Map<String, dynamic>? today;
  final String? error;
  final bool notificationsEnabled;
  final VoidCallback? onFixPermissions;
  final bool chatNotificationsWeak;
  final VoidCallback? onFixChatNotifications;

  static Map<String, dynamic>? _map(dynamic value) =>
      value is Map ? Map<String, dynamic>.from(value) : null;

  @override
  Widget build(BuildContext context) {
    final partner = _map(me?['partner']);
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
      children: [
        if (error != null) _ErrorBanner(code: error!),
        if (!notificationsEnabled)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
            decoration: BoxDecoration(
              color: Colors.amber.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.notifications_off_outlined,
                  size: 16,
                  color: Colors.amber.shade900,
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    '通知权限未开启，收不到上线和消息提醒',
                    style: TextStyle(fontSize: 12.5),
                  ),
                ),
                TextButton(
                  onPressed: onFixPermissions,
                  child: const Text('去开启'),
                ),
              ],
            ),
          ),
        if (notificationsEnabled && chatNotificationsWeak)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
            decoration: BoxDecoration(
              color: Colors.amber.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.notifications_paused_outlined,
                  size: 16,
                  color: Colors.amber.shade900,
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    '聊天通知被系统设为静音，可能收不到提醒',
                    style: TextStyle(fontSize: 12.5),
                  ),
                ),
                TextButton(
                  onPressed: onFixChatNotifications,
                  child: const Text('去调整'),
                ),
              ],
            ),
          ),
        if (me == null)
          const Padding(
            padding: EdgeInsets.only(top: 80),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (partner == null)
          _waitingCard(context)
        else
          _partnerCard(context, partner),
        const SizedBox(height: 16),
        _todaySummary(context),
        const SizedBox(height: 16),
        _privacyNote(context),
      ],
    );
  }

  Widget _waitingCard(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SectionCard(
      child: Column(
        children: [
          Icon(Icons.hourglass_empty, size: 34, color: scheme.primary),
          const SizedBox(height: 12),
          const Text('等待对方加入', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(
            '把配对码发给她，在她的手机上输入后，这里就会显示她的状态。',
            textAlign: TextAlign.center,
            style: TextStyle(color: scheme.outline, height: 1.5, fontSize: 13),
          ),
        ],
      ),
    );
  }

  Widget _partnerCard(BuildContext context, Map<String, dynamic> partner) {
    final scheme = Theme.of(context).colorScheme;
    final sharing = partner['sharing_enabled'] == true;
    final presence = _map(today?['presence']);
    final online = presence?['online'] == 1;
    final screenOn = presence?['screen_on'] == 1;
    final label = presence?['foreground_label']?.toString();
    final battery = presence?['battery'];
    final charging = presence?['charging'] == true;
    final updatedAt = presence?['updated_at'] as int?;
    final name = partner['name']?.toString() ?? 'TA';

    final (String statusText, Color statusColor) = !sharing
        ? ('已暂停共享', Colors.orange.shade700)
        : online && screenOn
            ? ('在线', Colors.green.shade600)
            : online
                ? ('息屏', Colors.amber.shade700)
                : ('离线', scheme.outline);

    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 26,
                backgroundColor: scheme.primary.withValues(alpha: 0.12),
                child: Text(
                  appInitial(name, name),
                  style: TextStyle(
                    color: scheme.primary,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 4),
                    StatusPill(text: statusText, color: statusColor),
                  ],
                ),
              ),
              if (battery != null)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Row(
                      children: [
                        Icon(
                          charging ? Icons.battery_charging_full : Icons.battery_5_bar_outlined,
                          size: 17,
                          color: scheme.outline,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          '$battery%',
                          style: TextStyle(color: scheme.outline, fontSize: 13),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      timeAgo(updatedAt),
                      style: TextStyle(color: scheme.outline, fontSize: 11),
                    ),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 18),
          Divider(color: scheme.outlineVariant.withValues(alpha: 0.5), height: 1),
          const SizedBox(height: 18),
          if (!sharing)
            Text(
              '对方暂停了共享，暂时看不到新状态。等她恢复后会自动同步。',
              style: TextStyle(color: scheme.outline, height: 1.5, fontSize: 13),
            )
          else ...[
            Text(
              '正在使用',
              style: TextStyle(color: scheme.outline, fontSize: 12),
            ),
            const SizedBox(height: 6),
            Text(
              online && screenOn ? (label ?? '桌面或系统界面') : '—',
              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );
  }

  Widget _todaySummary(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final stats = _map(today?['stats']);
    final usage = (today?['usage'] as List?) ?? const [];
    final top = usage.isEmpty ? null : _map(usage.first);

    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('今日概览', style: TextStyle(fontWeight: FontWeight.w700)),
              const Spacer(),
              Text(
                today?['day']?.toString() ?? '',
                style: TextStyle(color: scheme.outline, fontSize: 12),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _stat(
                  context,
                  '亮屏',
                  formatDuration((stats?['screen_on_ms'] as num?)?.toInt() ?? 0),
                  Icons.visibility_outlined,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _stat(
                  context,
                  '解锁',
                  '${(stats?['unlock_count'] as num?)?.toInt() ?? 0} 次',
                  Icons.lock_open_outlined,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _stat(
                  context,
                  '用得最多',
                  top?['label']?.toString() ?? '—',
                  Icons.star_outline,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _stat(BuildContext context, String label, String value, IconData icon) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: [
          Icon(icon, size: 18, color: scheme.primary),
          const SizedBox(height: 8),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
          ),
          const SizedBox(height: 3),
          Text(label, style: TextStyle(color: scheme.outline, fontSize: 11)),
        ],
      ),
    );
  }

  Widget _privacyNote(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.shield_outlined, size: 15, color: scheme.outline),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              '只共享在线状态、当前 App、使用时长与设备指标。双方都能随时暂停，解除配对会清空服务端数据。',
              style: TextStyle(color: scheme.outline, fontSize: 11.5, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.code});

  final String code;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = switch (code) {
      'unauthorized' => '登录已失效，请重新配对',
      'network' => '暂时连不上服务器，显示的是最后一次数据',
      _ => '同步失败（$code）',
    };
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.cloud_off, size: 16, color: scheme.onErrorContainer),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(color: scheme.onErrorContainer, fontSize: 12.5),
            ),
          ),
        ],
      ),
    );
  }
}