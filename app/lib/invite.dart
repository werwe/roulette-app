import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:material_ui/material_ui.dart';

import 'auth.dart';
import 'session.dart';

/// 초대 링크: https://werwe-hangari.web.app/j/{참가 코드}
/// 앱이 깔려 있으면 Android App Links 로 앱이 바로 열리고, 없으면 안내 페이지(hosting/join.html)가 열린다.
const inviteHost = 'werwe-hangari.web.app';

String inviteLink(String code) => 'https://$inviteHost/j/$code';

/// 초대 링크에서 참가 코드를 꺼낸다. 이 앱의 초대 링크가 아니면 null.
String? codeFromInviteUri(Uri uri) {
  if (uri.host != inviteHost) return null;
  final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  if (segs.length < 2 || segs.first != 'j') return null;
  final code = normalizeCode(segs[1]);
  return codePattern.hasMatch(code) ? code : null;
}

/// 앱으로 들어온 초대 링크를 받아 "참가할까요?"를 묻고 참가시킨다.
class InviteHandler {
  static final navigatorKey = GlobalKey<NavigatorState>();
  static StreamSubscription<Uri>? _sub;
  static String? _handling;

  static void start() {
    // 앱이 링크로 처음 켜졌을 때의 링크도 이 스트림으로 들어온다.
    _sub ??= AppLinks().uriLinkStream.listen(
      _handle,
      onError: (Object e) => debugPrint('[invite] 링크 오류: $e'),
    );
  }

  static Future<void> _handle(Uri uri) async {
    final code = codeFromInviteUri(uri);
    if (code == null || _handling == code) return;
    _handling = code;
    try {
      final context = await _waitForContext();
      if (context == null || !context.mounted) return;
      final current = SessionInfo.current.value;
      if (current != null) {
        if (current.code == code) return; // 이미 이 세션에 들어가 있다.
        await _info(
          context,
          '이미 세션에 들어가 있어요',
          current.isHost
              ? '지금 호스트로 세션 ${current.code}을(를) 열고 있습니다.\n세션을 끝낸 뒤 초대 링크를 다시 열어 주세요.'
              : '지금 세션 ${current.code}에 참가 중입니다.\n나간 뒤 초대 링크를 다시 열어 주세요.',
        );
        return;
      }
      final ok = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('세션에 참가할까요?'),
          content: Text(
            '초대받은 세션: $code\n참가하면 명단에서 내 이름을 고르고 결과와 내 기록을 볼 수 있습니다.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('취소'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('참가'),
            ),
          ],
        ),
      );
      if (ok != true) return;
      try {
        final user = await Auth.ensureSignedIn();
        await SessionRepo().join(
          code,
          uid: user.uid,
          nickname: user.displayName,
        );
        await SessionInfo.set(SessionInfo(code, SessionRole.member));
      } on SessionError catch (e) {
        if (context.mounted) await _info(context, '참가하지 못했어요', e.message);
      } on FirebaseException catch (e) {
        if (context.mounted) {
          await _info(
            context,
            '참가하지 못했어요',
            e.code == 'unavailable' ? '인터넷에 연결되어 있지 않습니다' : '오류: ${e.code}',
          );
        }
      }
    } finally {
      _handling = null;
    }
  }

  /// 앱이 링크로 막 켜졌다면 첫 화면이 그려질 때까지 기다린다.
  static Future<BuildContext?> _waitForContext() async {
    for (var i = 0; i < 50; i++) {
      final ctx = navigatorKey.currentContext;
      if (ctx != null) return ctx;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return null;
  }

  static Future<void> _info(BuildContext context, String title, String body) =>
      showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('확인'),
            ),
          ],
        ),
      );
}
