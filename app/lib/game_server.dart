import 'dart:io';

import 'package:flutter/services.dart';

/// 앱에 내장한 게임(assets/game)을 127.0.0.1에서 서비스한다.
///
/// file:// 로는 ES 모듈과 wasm을 불러올 수 없어서 로컬 HTTP 서버를 쓴다.
/// 포트를 고정해야 origin이 같아져 게임의 localStorage(맵 선택 등)가 유지된다.
class GameServer {
  static const preferredPort = 47123;
  static const _root = 'assets/game';

  HttpServer? _server;

  Future<Uri> start() async {
    final server = _server ??= await _bind();
    server.listen(_handle);
    return Uri.parse('http://127.0.0.1:${server.port}/index.html');
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
  }

  Future<HttpServer> _bind() async {
    try {
      return await HttpServer.bind(InternetAddress.loopbackIPv4, preferredPort);
    } on SocketException {
      // 포트를 다른 앱이 쓰고 있으면 임의 포트로 띄운다(게임 localStorage만 초기화됨).
      return HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    }
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    var path = Uri.decodeComponent(req.uri.path);
    if (path == '/' || path.isEmpty) path = '/index.html';
    if (req.method != 'GET' || path.contains('..')) {
      res.statusCode = HttpStatus.notFound;
      await res.close();
      return;
    }
    try {
      final data = await rootBundle.load('$_root$path');
      res.headers
        ..contentType = _contentType(path)
        ..set(HttpHeaders.cacheControlHeader, 'no-cache');
      res.add(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
    } catch (_) {
      res.statusCode = HttpStatus.notFound;
    }
    await res.close();
  }

  static ContentType _contentType(String path) {
    final ext = path.split('.').last.toLowerCase();
    return switch (ext) {
      'html' => ContentType.html,
      'js' || 'mjs' => ContentType('text', 'javascript', charset: 'utf-8'),
      'css' => ContentType('text', 'css', charset: 'utf-8'),
      'json' || 'webmanifest' => ContentType.json,
      'wasm' => ContentType('application', 'wasm'),
      'svg' => ContentType('image', 'svg+xml'),
      'png' => ContentType('image', 'png'),
      'jpg' || 'jpeg' => ContentType('image', 'jpeg'),
      'ico' => ContentType('image', 'x-icon'),
      'xml' => ContentType('application', 'xml'),
      _ => ContentType.binary,
    };
  }
}
