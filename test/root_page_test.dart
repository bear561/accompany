import 'package:accompany/features/onboarding_page.dart';
import 'package:accompany/features/root_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = MethodChannel('accompany/control');

Map<String, dynamic> _status({required bool onboardingDone, required bool usage}) {
  return <String, dynamic>{
    'onboarding_done': onboardingDone,
    'has_usage_access': usage,
    'paired': false,
    'service_running': false,
    'sharing_enabled': true,
    'focus_allowed': false,
    'strict_focus_allowed': false,
    'focus_admin_active': false,
    'server_url': 'http://127.0.0.1:8787',
    'device_name': 'test',
    'device_id': null,
    'pair_id': null,
    'token': null,
    'today': <String, dynamic>{},
  };
}

void _mock({
  required bool onboardingDone,
  required bool usage,
}) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_channel, (call) async {
    switch (call.method) {
      case 'getStatus':
        return _status(onboardingDone: onboardingDone, usage: usage);
      case 'hasUsageAccess':
        return usage;
      case 'areNotificationsEnabled':
        return true;
      case 'isBatteryUnrestricted':
        return true;
      default:
        return null;
    }
  });
}

void main() {
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  testWidgets('完成引导但使用情况访问被撤销时回到第 2 步', (tester) async {
    _mock(onboardingDone: true, usage: false);

    await tester.pumpWidget(const MaterialApp(home: RootPage()));
    await tester.pumpAndSettle();

    expect(find.byType(OnboardingPage), findsOneWidget);
    expect(find.text('去开启使用情况访问'), findsOneWidget);
  });

  testWidgets('没走完引导时显示第 1 步', (tester) async {
    _mock(onboardingDone: false, usage: true);

    await tester.pumpWidget(const MaterialApp(home: RootPage()));
    await tester.pumpAndSettle();

    expect(find.text('只属于你们俩的陪伴'), findsOneWidget);
  });
}