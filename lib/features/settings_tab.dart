import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/native_bridge.dart';

class SettingsTab extends StatelessWidget {
  const SettingsTab({
    super.key,
    required this.status,
    required this.sharing,
    required this.onSharingChanged,
    required this.onUnpair,
    this.focus,
    required this.focusAllowed,
    required this.adminActive,
    required this.focusBusy,
    required this.strictFocusAllowed,
    required this.strictModeChoice,
    required this.onFocusAllowedChanged,
    required this.onStrictFocusAllowedChanged,
    required this.onStrictModeChanged,
    required this.onActivateAdmin,
    required this.onStartFocus,
    required this.onEndFocus,
    required this.usageAccess,
    required this.notificationsEnabled,
    required this.batteryUnrestricted,
    required this.appVersion,
    required this.onCheckUpdate,
    this.notificationStatus = const {},
    this.onTestNotification,
    this.onOpenChannelSettings,
  });

  final Map<String, dynamic> status;
  final bool sharing;
  final ValueChanged<bool> onSharingChanged;
  final Future<void> Function() onUnpair;
  final Map<String, dynamic>? focus;
  final bool focusAllowed;
  final bool adminActive;
  final bool focusBusy;
  final bool strictFocusAllowed;
  final bool strictModeChoice;
  final ValueChanged<bool> onFocusAllowedChanged;
  final ValueChanged<bool> onStrictFocusAllowedChanged;
  final ValueChanged<bool> onStrictModeChanged;
  final Future<void> Function() onActivateAdmin;
  final Future<void> Function(int, bool) onStartFocus;
  final Future<void> Function() onEndFocus;
  final bool usageAccess;
  final bool notificationsEnabled;
  final bool batteryUnrestricted;
  final String appVersion;
  final Future<void> Function() onCheckUpdate;
  final Map<String, dynamic> notificationStatus;
  final VoidCallback? onTestNotification;
  final ValueChanged<String>? onOpenChannelSettings;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
      children: [
        SectionCard(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              SwitchListTile(
                value: sharing,
                onChanged: onSharingChanged,
                title: const Text('共享我的状态', style: TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(
                  sharing ? '对方可以看到你的在线状态和使用情况' : '对方暂时看不到你的新数据',
                  style: TextStyle(color: scheme.outline, fontSize: 12.5),
                ),
                secondary: Icon(
                  sharing ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                  color: sharing ? scheme.primary : scheme.outline,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _permissionCard(context),
        if (onTestNotification != null) ...[
          const SizedBox(height: 14),
          _notificationCard(context),
        ],
        const SizedBox(height: 14),
        SectionCard(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: ListTile(
            leading: const Icon(Icons.system_update_outlined),
            title: const Text('检查更新', style: TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(
              appVersion.isEmpty ? '获取最新版本' : '当前版本 $appVersion',
              style: TextStyle(color: scheme.outline, fontSize: 12.5),
            ),
            trailing: const Icon(Icons.chevron_right, size: 20),
            onTap: onCheckUpdate,
          ),
        ),
        const SizedBox(height: 14),
        _focusCard(context, scheme),
        const SizedBox(height: 14),
        SectionCard(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.battery_saver_outlined),
                title: const Text('电池优化'),
                subtitle: const Text('设为「不限制」，避免后台服务被系统杀掉'),
                trailing: const Icon(Icons.chevron_right, size: 20),
                onTap: NativeBridge.openBatterySettings,
              ),
              Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.4)),
              ListTile(
                leading: const Icon(Icons.notifications_none),
                title: const Text('通知设置'),
                subtitle: const Text('对方上线 / 离线时提醒'),
                trailing: const Icon(Icons.chevron_right, size: 20),
                onTap: NativeBridge.openNotificationSettings,
              ),
              Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.4)),
              ListTile(
                leading: const Icon(Icons.phonelink_lock_outlined),
                title: const Text('重新检查权限'),
                subtitle: const Text('使用情况访问被系统关掉时，这里会显示'),
                trailing: const Icon(Icons.chevron_right, size: 20),
                onTap: NativeBridge.openUsageAccess,
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('连接信息', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 14),
              _kv(context, '服务器', status['server_url']?.toString() ?? '—'),
              const SizedBox(height: 8),
              _kv(context, '本机', status['device_name']?.toString() ?? '—'),
              const SizedBox(height: 8),
              _kv(context, '设备 ID', status['device_id']?.toString() ?? '—'),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Text(
            '这是一个双向、双方可见的工具：你看她，她也看你。任何一方都可以随时暂停共享或解除配对。'
            '不做隐蔽运行，不读取聊天内容、截图、键盘输入或位置。',
            style: TextStyle(color: scheme.outline, fontSize: 11.5, height: 1.6),
          ),
        ),
        const SizedBox(height: 22),
        OutlinedButton.icon(
          onPressed: () => _confirmUnpair(context),
          icon: Icon(Icons.link_off, color: scheme.error, size: 18),
          style: OutlinedButton.styleFrom(
            foregroundColor: scheme.error,
            side: BorderSide(color: scheme.error.withValues(alpha: 0.4)),
            minimumSize: const Size.fromHeight(48),
          ),
          label: const Text('解除配对'),
        ),
        const SizedBox(height: 8),
        Center(
          child: Text(
            '解除后双方 Token 失效，服务端数据会被清空',
            style: TextStyle(color: scheme.outline, fontSize: 11),
          ),
        ),
      ],
    );
  }

  Widget _permissionCard(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SectionCard(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        children: [
          _permissionRow(
            context,
            icon: Icons.query_stats,
            title: '使用情况访问',
            ok: usageAccess,
            onTap: NativeBridge.openUsageAccess,
          ),
          Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.4)),
          _permissionRow(
            context,
            icon: Icons.notifications_none,
            title: '通知提醒',
            ok: notificationsEnabled,
            onTap: NativeBridge.openNotificationSettings,
          ),
          Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.4)),
          _permissionRow(
            context,
            icon: Icons.battery_saver_outlined,
            title: '后台运行',
            ok: batteryUnrestricted,
            onTap: NativeBridge.openBatterySettings,
          ),
        ],
      ),
    );
  }

  Widget _notificationCard(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SectionCard(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        children: [
          ListTile(
            leading: const Icon(Icons.chat_bubble_outline),
            title: const Text('聊天消息'),
            subtitle: Text(
              importanceLabel(notificationStatus['chat']),
              style: TextStyle(color: scheme.outline, fontSize: 12.5),
            ),
            trailing: const Icon(Icons.chevron_right, size: 20),
            onTap: onOpenChannelSettings == null
                ? null
                : () => onOpenChannelSettings!('chat_v2'),
          ),
          Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.4)),
          ListTile(
            leading: const Icon(Icons.person_outline),
            title: const Text('上线提醒'),
            subtitle: Text(
              importanceLabel(notificationStatus['presence_online']),
              style: TextStyle(color: scheme.outline, fontSize: 12.5),
            ),
            trailing: const Icon(Icons.chevron_right, size: 20),
            onTap: onOpenChannelSettings == null
                ? null
                : () => onOpenChannelSettings!('presence_online_v2'),
          ),
          Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.4)),
          ListTile(
            leading: const Icon(Icons.notification_add_outlined),
            title: const Text('发送测试通知'),
            subtitle: const Text('确认响铃、震动和点击跳转都正常'),
            trailing: const Icon(Icons.chevron_right, size: 20),
            onTap: onTestNotification,
          ),
        ],
      ),
    );
  }

  Widget _permissionRow(
    BuildContext context, {
    required IconData icon,
    required String title,
    required bool ok,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            ok ? '已开启' : '未开启',
            style: TextStyle(
              color: ok ? Colors.green : scheme.error,
              fontSize: 12.5,
            ),
          ),
          const SizedBox(width: 4),
          Icon(Icons.chevron_right, size: 20, color: scheme.outline),
        ],
      ),
      onTap: onTap,
    );
  }

  Widget _focusCard(BuildContext context, ColorScheme scheme) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final endsAt = (focus?['ends_at'] as num?)?.toInt();
    final active = endsAt != null && endsAt > now;
    final remainMin = active ? ((endsAt - now) / 60000).ceil() : 0;

    return SectionCard(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        children: [
          SwitchListTile(
            value: focusAllowed,
            onChanged: onFocusAllowedChanged,
            title: const Text(
              '允许对方发起专注锁屏',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              '关闭后对方无法锁你的屏；锁屏后你随时可用自己的密码解锁',
              style: TextStyle(color: scheme.outline, fontSize: 12.5),
            ),
            secondary: Icon(
              Icons.self_improvement_outlined,
              color: focusAllowed ? scheme.primary : scheme.outline,
            ),
          ),
          SwitchListTile(
            value: strictFocusAllowed,
            onChanged: focusAllowed ? onStrictFocusAllowedChanged : null,
            title: const Text(
              '允许严格模式',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              '专注期间你解锁后用别的 App，几秒后会再锁回去；打开陪伴可结束',
              style: TextStyle(color: scheme.outline, fontSize: 12.5),
            ),
            secondary: Icon(
              Icons.lock_clock_outlined,
              color: strictFocusAllowed ? scheme.primary : scheme.outline,
            ),
          ),
          Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.4)),
          ListTile(
            leading: const Icon(Icons.admin_panel_settings_outlined),
            title: const Text('设备管理器'),
            subtitle: Text(
              adminActive ? '已激活，可用于专注锁屏' : '未激活：只开专注会话，不会真正锁屏',
              style: TextStyle(color: scheme.outline, fontSize: 12.5),
            ),
            trailing: adminActive
                ? const Icon(Icons.check_circle, color: Colors.green)
                : const Text('去激活'),
            onTap: adminActive ? null : onActivateAdmin,
          ),
          Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.4)),
          if (active)
            ListTile(
              leading: Icon(Icons.timer_outlined, color: scheme.primary),
              title: Text('专注中 · 剩余约 $remainMin 分钟'),
              subtitle: const Text('本机随时可用密码解锁'),
              trailing: TextButton(
                onPressed: focusBusy ? null : onEndFocus,
                child: const Text('结束'),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('开始一段一起专注', style: TextStyle(fontWeight: FontWeight.w600)),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: strictModeChoice,
                    onChanged: (focusAllowed && strictFocusAllowed)
                        ? onStrictModeChanged
                        : null,
                    title: const Text('本次使用严格模式'),
                    subtitle: Text(
                      strictFocusAllowed ? '专注期间反复锁屏' : '需要先打开「允许严格模式」',
                      style: TextStyle(color: scheme.outline, fontSize: 12),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final m in [15, 30, 60])
                        OutlinedButton(
                          onPressed: focusBusy ? null : () => onStartFocus(m, strictModeChoice),
                          child: Text('$m 分钟'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _kv(BuildContext context, String key, String value) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 66,
          child: Text(key, style: TextStyle(color: scheme.outline, fontSize: 12.5)),
        ),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(fontSize: 12.5),
            textAlign: TextAlign.right,
          ),
        ),
      ],
    );
  }

  Future<void> _confirmUnpair(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('解除配对？'),
        content: const Text('双方都会停止共享，服务端数据会被清空。之后需要重新生成配对码才能再次连接。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('解除'),
          ),
        ],
      ),
    );
    if (confirmed == true) await onUnpair();
  }
}

String importanceLabel(dynamic channel) {
  final importance = channel is Map ? (channel['importance'] as num?)?.toInt() : null;
  if (importance == null) return '未知';
  if (importance >= 4) return '强提醒（响铃+震动+横幅）';
  if (importance == 3) return '普通提醒（可能没有横幅）';
  return '已静音或关闭';
}