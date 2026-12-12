import 'package:flutter/material.dart';

String formatDuration(int ms) {
  final minutes = (ms / 60000).round();
  if (minutes < 1) return '不到1分钟';
  if (minutes < 60) return '$minutes分钟';
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  return rest == 0 ? '$hours小时' : '$hours小时$rest分';
}

String timeAgo(int? ms) {
  if (ms == null || ms <= 0) return '未知';
  final diff = DateTime.now().millisecondsSinceEpoch - ms;
  if (diff < 0) return '刚刚';
  if (diff < 60000) return '刚刚';
  if (diff < 3600000) return '${diff ~/ 60000} 分钟前';
  if (diff < 86400000) return '${diff ~/ 3600000} 小时前';
  return '${diff ~/ 86400000} 天前';
}

String clockOf(int? ms) {
  if (ms == null || ms <= 0) return '--:--';
  final dt = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
}

/// 同一个包名始终得到同一种颜色，列表看起来更稳定。
Color colorForPackage(String pkg) {
  const palette = [
    Color(0xFFE96A8B),
    Color(0xFF7B8CDE),
    Color(0xFF48A9A6),
    Color(0xFFE0A458),
    Color(0xFF9B6BCC),
    Color(0xFF5A9367),
    Color(0xFFD96C6C),
    Color(0xFF4F86C6),
  ];
  var hash = 0;
  for (final code in pkg.codeUnits) {
    hash = (hash * 31 + code) & 0x7fffffff;
  }
  return palette[hash % palette.length];
}

String appInitial(String? label, String pkg) {
  final source = (label?.trim().isNotEmpty ?? false) ? label!.trim() : pkg;
  if (source.isEmpty) return '?';
  return String.fromCharCode(source.runes.first).toUpperCase();
}

class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.text,
    required this.color,
    this.icon,
  });

  final String text;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 4),
          ] else ...[
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
          ],
          Text(
            text,
            style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

class SectionCard extends StatelessWidget {
  const SectionCard({super.key, required this.child, this.padding});

  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: padding ?? const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      // ListTile / SwitchListTile 需要自己下方的 Material 才能正确画水波纹。
      child: Material(type: MaterialType.transparency, child: child),
    );
  }
}

class EmptyHint extends StatelessWidget {
  const EmptyHint({super.key, required this.text, this.icon = Icons.favorite_border});

  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 28),
      child: Column(
        children: [
          Icon(icon, size: 34, color: Theme.of(context).colorScheme.outline),
          const SizedBox(height: 10),
          Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(color: Theme.of(context).colorScheme.outline),
          ),
        ],
      ),
    );
  }
}