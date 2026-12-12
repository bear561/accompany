import 'package:accompany/features/home_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _events = EventChannel('accompany/events');

void main() {
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(_events, null);
  });

  testWidgets('收到进度事件后显示百分比', (tester) async {
    late MockStreamHandlerEventSink sink;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
      _events,
      MockStreamHandler.inline(
        onListen: (arguments, events) {
          sink = events;
        },
      ),
    );

    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: UpdateProgressDialog()),
    ));
    await tester.pump();

    expect(find.text('准备中…'), findsOneWidget);

    sink.success({
      'type': 'update_progress',
      'payload': {'received': 50, 'total': 100},
    });
    await tester.pump();

    expect(find.text('50%'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
  });
}