import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:marble_roulette_app/game_server.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // 테스트 바인딩은 HttpClient를 가짜로 바꾼다. 실제 로컬 서버에 붙어야 하므로 되돌린다.
  HttpOverrides.global = null;

  late GameServer server;
  late Uri base;
  late HttpClient client;

  setUpAll(() async {
    client = HttpClient();
    server = GameServer();
    base = await server.start();
  });
  tearDownAll(() async {
    client.close(force: true);
    await server.stop();
  });

  Future<HttpClientResponse> get(String path) async =>
      (await client.getUrl(base.resolve(path))).close();

  test('내장 게임 index.html을 서비스한다', () async {
    final res = await get('index.html');
    expect(res.statusCode, 200);
    expect(res.headers.contentType?.mimeType, 'text/html');
    final body = await res.transform(utf8.decoder).join();
    expect(body, contains('<title>구슬항아리</title>'));
    // 빌드된 HTML은 압축되어 속성 따옴표가 빠진다.
    expect(body, contains(RegExp(r'id="?in_names')));
    expect(body, isNot(contains('umami')));
  });

  test('index.html이 참조하는 스크립트와 wasm을 올바른 타입으로 준다', () async {
    final html = await (await get('index.html')).transform(utf8.decoder).join();
    final script = RegExp(r'src="?\.?/?([^"\s>]+\.js)')
        .firstMatch(html)!
        .group(1)!;
    final js = await get(script);
    expect(js.statusCode, 200);
    expect(js.headers.contentType?.mimeType, 'text/javascript');
    await js.drain<void>();

    final wasmName = Directory('assets/game')
        .listSync()
        .map((e) => e.uri.pathSegments.last)
        .firstWhere((n) => n.endsWith('.wasm'));
    final wasm = await get(wasmName);
    expect(wasm.statusCode, 200);
    expect(wasm.headers.contentType?.mimeType, 'application/wasm');
    await wasm.drain<void>();
  });

  test('없는 파일과 상위 경로는 404', () async {
    final missing = await get('nope.js');
    expect(missing.statusCode, 404);
    await missing.drain<void>();
    final escape = await get('..%2Fpubspec.yaml');
    expect(escape.statusCode, 404);
    await escape.drain<void>();
  });
}
