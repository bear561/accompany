import 'package:accompany/core/presence.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('presenceText 覆盖共享、在线、息屏、离线', () {
    expect(presenceText(sharing: false, online: true, screenOn: true), '对方已暂停共享');
    expect(presenceText(sharing: true, online: true, screenOn: true), '在线');
    expect(presenceText(sharing: true, online: true, screenOn: false), '息屏');
    expect(presenceText(sharing: true, online: false, screenOn: false), '离线');
    final recent = DateTime.now().millisecondsSinceEpoch - 3 * 60 * 1000;
    expect(
      presenceText(sharing: true, online: false, screenOn: false, lastSeenAt: recent),
      '离线 · 3 分钟前在线',
    );
  });
}