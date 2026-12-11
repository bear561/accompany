import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/format.dart';

class UsageTab extends StatelessWidget {
  const UsageTab({super.key, required this.today, required this.sessions, this.error});

  final Map<String, dynamic>? today;
  final List<dynamic> sessions;
  final String? error;

  static Map<String, dynamic>? _map(dynamic value) =>
      value is Map ? Map<String, dynamic>.from(value) : null;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final partner = _map(today?['partner']);
    final sharing = partner?['sharing_enabled'] == true;
    final usage = ((today?['usage'] as List?) ?? const [])
        .map(_map)
        .whereType<Map<String, dynamic>>()
        .toList();
    final maxMs = usage.fold<int>(
      0,
      (max, row) => math.max(max, (row['foreground_ms'] as num?)?.toInt() ?? 0),
    );
    final recent = sessions
        .map(_map)
        .whereType<Map<String, dynamic>>()
        .toList();

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
      children: [
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              '暂时连不上服务器，显示的是最后一次数据',
              style: TextStyle(color: scheme.error, fontSize: 12.5),
            ),
          ),
        Row(
          children: [
            const Text('今日排行', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const Spacer(),
            Text(
              today?['day']?.toString() ?? '',
              style: TextStyle(color: scheme.outline, fontSize: 12),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          '更新于 ${timeAgo((today?['last_sync_at'] as num?)?.toInt())}',
          style: TextStyle(color: scheme.outline, fontSize: 11.5),
        ),
        const SizedBox(height: 16),
        if (today == null)
          const Padding(
            padding: EdgeInsets.only(top: 60),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (partner == null)
          const EmptyHint(text: '还没有配对对象', icon: Icons.people_outline)
        else if (!sharing)
          const EmptyHint(text: '对方已暂停共享', icon: Icons.pause_circle_outline)
        else if (usage.isEmpty)
          const EmptyHint(text: '今天还没有使用数据', icon: Icons.hourglass_empty)
        else
          SectionCard(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
            child: Column(
              children: [
                for (var i = 0; i < usage.length; i++)
                  _UsageRow(
                    rank: i + 1,
                    row: usage[i],
                    maxMs: maxMs,
                    showDivider: i != usage.length - 1,
                  ),
              ],
            ),
          ),
        if (recent.isNotEmpty) ...[
          const SizedBox(height: 24),
          const Text('最近使用', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          SectionCard(
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 14),
            child: Column(
              children: [
                for (var i = 0; i < recent.length; i++) ...[
                  _SessionRow(row: recent[i]),
                  if (i != recent.length - 1)
                    Divider(
                      height: 1,
                      color: scheme.outlineVariant.withValues(alpha: 0.4),
                    ),
                ],
              ],
            ),
          ),
        ],
        const SizedBox(height: 18),
        Text(
          '数据来自对方手机的使用记录，通常有几十秒到几分钟的延迟。',
          style: TextStyle(color: scheme.outline, fontSize: 11.5, height: 1.5),
        ),
      ],
    );
  }
}

class _UsageRow extends StatelessWidget {
  const _UsageRow({
    required this.rank,
    required this.row,
    required this.maxMs,
    required this.showDivider,
  });

  final int rank;
  final Map<String, dynamic> row;
  final int maxMs;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pkg = row['package']?.toString() ?? '';
    final label = row['label']?.toString() ?? pkg;
    final ms = (row['foreground_ms'] as num?)?.toInt() ?? 0;
    final color = colorForPackage(pkg);
    final fraction = maxMs <= 0 ? 0.0 : (ms / maxMs).clamp(0.03, 1.0);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            children: [
              SizedBox(
                width: 20,
                child: Text(
                  '$rank',
                  style: TextStyle(color: scheme.outline, fontSize: 12),
                ),
              ),
              CircleAvatar(
                radius: 17,
                backgroundColor: color.withValues(alpha: 0.14),
                child: Text(
                  appInitial(label, pkg),
                  style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 13),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                          ),
                        ),
                        Text(
                          formatDuration(ms),
                          style: TextStyle(color: scheme.outline, fontSize: 12),
                        ),
                      ],
                    ),
                    const SizedBox(height: 7),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        return Stack(
                          children: [
                            Container(
                              height: 5,
                              decoration: BoxDecoration(
                                color: scheme.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(99),
                              ),
                            ),
                            Container(
                              height: 5,
                              width: constraints.maxWidth * fraction,
                              decoration: BoxDecoration(
                                color: color,
                                borderRadius: BorderRadius.circular(99),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (showDivider)
          Divider(
            height: 1,
            color: scheme.outlineVariant.withValues(alpha: 0.35),
          ),
      ],
    );
  }
}

class _SessionRow extends StatelessWidget {
  const _SessionRow({required this.row});

  final Map<String, dynamic> row;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pkg = row['package']?.toString() ?? '';
    final label = row['label']?.toString() ?? pkg;
    final startedAt = (row['started_at'] as num?)?.toInt();
    final endedAt = (row['ended_at'] as num?)?.toInt();
    final duration = (row['duration_ms'] as num?)?.toInt() ?? 0;
    final color = colorForPackage(pkg);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 11),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                ),
                const SizedBox(height: 2),
                Text(
                  '${clockOf(startedAt)} – ${clockOf(endedAt)}',
                  style: TextStyle(color: scheme.outline, fontSize: 11.5),
                ),
              ],
            ),
          ),
          Text(
            formatDuration(duration),
            style: TextStyle(color: scheme.outline, fontSize: 12),
          ),
        ],
      ),
    );
  }
}