// Copyright 2026 The webview_flutter_linux authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_linux/webview_flutter_linux.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('named profiles isolate cookies and storage across reopen', (
    tester,
  ) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      request.response.headers.contentType = ContentType.html;
      request.response.write('<!doctype html><title>Profile test</title>');
      unawaited(request.response.close());
    });
    addTearDown(() => server.close(force: true));
    final url = Uri.parse('http://127.0.0.1:${server.port}');
    final suffix = DateTime.now().microsecondsSinceEpoch;
    Future<WebViewController> open(String? profile) async {
      final controller = profile == null
          ? WebViewController()
          : WebViewController.fromPlatformCreationParams(
              LinuxWebViewControllerCreationParams(profileId: profile),
            );
      final finished = Completer<void>();
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (value) {
            if (value.startsWith(url.toString()) && !finished.isCompleted) {
              finished.complete();
            }
          },
        ),
      );
      await controller.loadRequest(url);
      await tester.pumpWidget(
        MaterialApp(
          home: WebViewWidget(
            key: ObjectKey(controller),
            controller: controller,
          ),
        ),
      );
      await finished.future.timeout(const Duration(seconds: 10));
      return controller;
    }

    final accountA = 'fixture-a-$suffix';
    final first = await open(accountA);
    await first.runJavaScript(
      'document.cookie = "isolatedProfile=owner-a; path=/";'
      'localStorage.setItem("profileOwner", "owner-a");',
    );
    final second = await open('fixture-b-$suffix');
    const seesFirst = 'document.cookie.includes("isolatedProfile=owner-a")';
    const storageHasFirst =
        'localStorage.getItem("profileOwner") === "owner-a"';
    expect(await second.runJavaScriptReturningResult(seesFirst), isFalse);
    expect(await second.runJavaScriptReturningResult(storageHasFirst), isFalse);

    final normal = await open(null);
    expect(await normal.runJavaScriptReturningResult(seesFirst), isFalse);
    expect(await normal.runJavaScriptReturningResult(storageHasFirst), isFalse);

    final reopened = await open(accountA);
    expect(await reopened.runJavaScriptReturningResult(seesFirst), isTrue);
    expect(
      await reopened.runJavaScriptReturningResult(storageHasFirst),
      isTrue,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
