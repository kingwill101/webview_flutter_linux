// Copyright 2026 The webview_flutter_linux authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:webview_flutter/webview_flutter.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('printable key events reach the focused HTML input', (
    tester,
  ) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      request.response.headers.contentType = ContentType.html;
      request.response.write(
        '<!doctype html><style>'
        'html, body { height: 100%; margin: 0; }'
        'input { box-sizing: border-box; width: 100%; height: 100%;'
        ' font-size: 32px; }</style>'
        '<input id="editor" autocomplete="off">',
      );
      unawaited(request.response.close());
    });
    addTearDown(() => server.close(force: true));
    final url = Uri.parse('http://127.0.0.1:${server.port}');

    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted);
    final finished = Completer<void>();
    await controller.setNavigationDelegate(
      NavigationDelegate(
        onPageFinished: (value) {
          if (value.startsWith(url.toString()) && !finished.isCompleted) {
            finished.complete();
          }
        },
      ),
    );
    await tester.pumpWidget(
      MaterialApp(home: WebViewWidget(controller: controller)),
    );
    await controller.loadRequest(url);
    await finished.future.timeout(const Duration(seconds: 10));

    // The surface attaches asynchronously; tap until the editor owns focus
    // so an early tap lost during attachment does not flake the test.
    await tester.pump(const Duration(milliseconds: 500));
    var focused = false;
    for (var attempt = 0; attempt < 20 && !focused; attempt++) {
      await tester.tap(find.byType(WebViewWidget), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 250));
      focused =
          await controller.runJavaScriptReturningResult(
            'document.activeElement?.id === "editor"',
          ) ==
          true;
    }
    if (!focused) {
      fail('Timed out waiting for editor focus');
    }
    // Let the platform text-input connection open for the focused editor.
    await tester.pump(const Duration(milliseconds: 300));

    // These events are what the framework sees when the Linux embedder's
    // IME declines a printable key and no commit will arrive through
    // updateEditingValue. Every character must still reach the page.
    const keys = <(LogicalKeyboardKey, PhysicalKeyboardKey, String)>[
      (LogicalKeyboardKey.keyA, PhysicalKeyboardKey.keyA, 'a'),
      (LogicalKeyboardKey.keyB, PhysicalKeyboardKey.keyB, 'B'),
      (LogicalKeyboardKey.digit3, PhysicalKeyboardKey.digit3, '3'),
      (LogicalKeyboardKey.digit2, PhysicalKeyboardKey.digit2, '@'),
      (LogicalKeyboardKey.keyX, PhysicalKeyboardKey.keyX, 'x'),
      (LogicalKeyboardKey.period, PhysicalKeyboardKey.period, '.'),
      (LogicalKeyboardKey.keyY, PhysicalKeyboardKey.keyY, 'y'),
    ];
    for (final (logical, physical, character) in keys) {
      await tester.sendKeyDownEvent(
        logical,
        physicalKey: physical,
        character: character,
      );
      await tester.sendKeyUpEvent(logical, physicalKey: physical);
      await tester.pump(const Duration(milliseconds: 50));
    }

    final value = await _waitForValue(controller, 'aB3@x.y');
    debugPrint('HTML input value after simulated typing: "$value"');
    expect(value, 'aB3@x.y');
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

Future<String> _waitForValue(
  WebViewController controller,
  String expected,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (DateTime.now().isBefore(deadline)) {
    final matched = await controller.runJavaScriptReturningResult(
      'document.querySelector("#editor").value === ${jsonEncode(expected)}',
    );
    if (matched == true) break;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  final result = await controller.runJavaScriptReturningResult(
    'document.querySelector("#editor").value',
  );
  var value = result.toString();
  // The bridge renders JS strings in quoted form; strip the quotes so the
  // failure message shows the field's actual text.
  if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
    value = value.substring(1, value.length - 1);
  }
  return value;
}
