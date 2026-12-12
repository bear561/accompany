import 'format.dart';

String presenceText({
  required bool sharing,
  required bool online,
  required bool screenOn,
  int? lastSeenAt,
}) {
  if (!sharing) return '对方已暂停共享';
  if (!online) {
    if (lastSeenAt != null && lastSeenAt > 0) {
      return '离线 · ${timeAgo(lastSeenAt)}在线';
    }
    return '离线';
  }
  return screenOn ? '在线' : '息屏';
}