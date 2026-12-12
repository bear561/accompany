import 'dart:async';

import 'package:accompany/core/api_client.dart';
import 'package:accompany/features/chat_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeApi extends ApiClient {
  _FakeApi() : super(baseUrl: 'http://127.0.0.1:1');

  @override
  Future<Map<String, dynamic>> messages({int limit = 100}) async {
    return {
      'messages': [
        {
          'id': 'm1',
          'text': 'hi',
          'created_at': 1000,
          'sender_device_id': 'partner',
        },
      ],
    };
  }
}

void _pause(WidgetTester tester) {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
}

void _resume(WidgetTester tester) {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
}

void main() {
  testWidgets('后台时新消息不标记已读', (tester) async {
    final calls = <int>[];
    final controller = StreamController<Map<String, dynamic>>.broadcast();
    addTearDown(controller.close);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ChatTab(
          api: _FakeApi(),
          selfDeviceId: 'me',
          messageStream: controller.stream,
          active: true,
          onRead: calls.add,
        ),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(calls, isNotEmpty);
    calls.clear();

    _pause(tester);
    controller.add({
      'id': 'm2',
      'text': 'new',
      'created_at': 2000,
      'sender_device_id': 'partner',
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(calls, isEmpty);

    _resume(tester);
    controller.add({
      'id': 'm3',
      'text': 'newer',
      'created_at': 3000,
      'sender_device_id': 'partner',
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(calls, isNotEmpty);

    await tester.pumpWidget(const SizedBox());
  });
}