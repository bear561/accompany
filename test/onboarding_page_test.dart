import 'package:accompany/features/onboarding_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = MethodChannel('accompany/control');

late Map<String, dynamic> _values;

void _mockBridge() {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_channel, (call) async {
    switch (call.method) {
      case 'hasUsageAccess':
        return _values['usage'] ?? false;
      case 'areNotificationsEnabled':
        return _values['notifications'] ?? false;
      case 'isBatteryUnrestricted':
        return _values['battery'] ?? false;
      case 'requestNotificationPermission':
        final granted = _values['grantOnRequest'] ?? true;
        if (granted) _values['notifications'] = true;
        return granted;
      case 'completeOnboarding':
        _values['onboardingDone'] = true;
        return true;
      default:
        return null;
    }
  });
}

Future<void> _pump(WidgetTester tester, int startAt, VoidCallback onDone) async {
  await tester.pumpWidget(MaterialApp(
    home: OnboardingPage(startAt: startAt, onDone: onDone),
  ));
  await tester.pumpAndSettle();
}

void main() {
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  testWidgets('第 2 步在使用情况访问开启前不能前进', (tester) async {
    _values = {'usage': false};
    _mockBridge();
    await _pump(tester, 2, () {});

    expect(find.text('去开启使用情况访问'), findsOneWidget);
    expect(find.text('继续'), findsNothing);

    _values['usage'] = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(find.text('继续'), findsOneWidget);
  });

  testWidgets('第 3、4 步可以稍后跳过', (tester) async {
    _values = {'usage': true, 'notifications': false, 'battery': false};
    _mockBridge();
    await _pump(tester, 3, () {});

    expect(find.text('立即开启'), findsOneWidget);
    await tester.tap(find.text('稍后'));
    await tester.pumpAndSettle();

    expect(find.text('关闭电池优化'), findsOneWidget);
    await tester.tap(find.text('稍后'));
    await tester.pumpAndSettle();

    expect(find.text('开始配对'), findsOneWidget);
  });

  testWidgets('通知被拒绝后提供系统设置入口', (tester) async {
    _values = {'usage': true, 'notifications': false, 'grantOnRequest': false};
    _mockBridge();
    await _pump(tester, 3, () {});

    await tester.tap(find.text('立即开启'));
    await tester.pumpAndSettle();

    expect(find.text('打开系统通知设置'), findsOneWidget);
  });

  testWidgets('第 5 步在通知和电池未开时仍可完成', (tester) async {
    _values = {'usage': true, 'notifications': false, 'battery': false};
    _mockBridge();
    var done = false;
    await _pump(tester, 5, () => done = true);

    await tester.tap(find.text('开始配对'));
    await tester.pumpAndSettle();

    expect(done, isTrue);
    expect(_values['onboardingDone'], isTrue);
  });
}