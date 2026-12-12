import 'package:accompany/core/update_info.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('相对 url 会拼上服务器地址', () {
    final info = UpdateInfo.fromJson({
      'version_code': 3,
      'version_name': '1.0.2',
      'notes': 'x',
      'apk': {
        'abi': 'arm64-v8a',
        'url': '/releases/a.apk',
        'size': 100,
        'sha256': 'abc',
      },
    }, 'http://10.0.0.2:8787/');

    expect(info.url, 'http://10.0.0.2:8787/releases/a.apk');
    expect(info.versionCode, 3);
    expect(info.size, 100);
    expect(info.sha256, 'abc');
  });

  test('绝对 url 原样保留', () {
    final info = UpdateInfo.fromJson({
      'apk': {'url': 'https://example.com/a.apk'},
    }, 'http://10.0.0.2:8787');

    expect(info.url, 'https://example.com/a.apk');
  });

  test('缺少字段时不抛异常', () {
    final info = UpdateInfo.fromJson({'version_code': 1}, 'http://x');
    expect(info.versionName, '');
    expect(info.sha256, '');
    expect(info.url, '');
    expect(info.abi, '');
  });

  test('版本比较', () {
    expect(UpdateInfo.isNewer(2, 1), isTrue);
    expect(UpdateInfo.isNewer(1, 1), isFalse);
    expect(UpdateInfo.isNewer(0, 1), isFalse);
  });
}