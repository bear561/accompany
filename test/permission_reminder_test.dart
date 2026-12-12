import 'package:accompany/features/settings_tab.dart';
import 'package:accompany/features/status_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('通知关闭时状态页显示提醒条', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: StatusTab(
          me: null,
          today: null,
          notificationsEnabled: false,
          onFixPermissions: _noop,
        ),
      ),
    ));
    await tester.pump();

    expect(find.textContaining('通知权限未开启'), findsOneWidget);
  });

  testWidgets('设置页权限卡片显示未开启状态', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SettingsTab(
          status: const {},
          sharing: true,
          onSharingChanged: (_) {},
          onUnpair: () async {},
          focus: null,
          focusAllowed: false,
          adminActive: false,
          focusBusy: false,
          strictFocusAllowed: false,
          strictModeChoice: false,
          onFocusAllowedChanged: (_) {},
          onStrictFocusAllowedChanged: (_) {},
          onStrictModeChanged: (_) {},
          onActivateAdmin: () async {},
          onStartFocus: (minutes, strict) async {},
          onEndFocus: () async {},
          usageAccess: true,
          notificationsEnabled: false,
          batteryUnrestricted: true,
          appVersion: '1.0.0',
          onCheckUpdate: () async {},
        ),
      ),
    ));
    await tester.pump();

    expect(find.text('通知提醒'), findsOneWidget);
    expect(find.text('未开启'), findsOneWidget);
  });
}

void _noop() {}