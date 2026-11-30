import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';

/// 로그인: 처음에는 익명으로 시작하고, 원하면 구글 계정을 연결한다.
///
/// 익명 계정은 앱을 지우거나 기기를 바꾸면 다른 사람이 된다(통계·세션 연결이 끊김).
/// 구글 계정을 연결하면 uid가 그대로 유지되고, 다른 기기에서도 같은 계정으로 들어올 수 있다.
class Auth {
  static FirebaseAuth get _auth => FirebaseAuth.instance;

  static User? get user => _auth.currentUser;
  static Stream<User?> get changes => _auth.userChanges();

  static Future<User> ensureSignedIn() async {
    return _auth.currentUser ?? (await _auth.signInAnonymously()).user!;
  }

  static bool get isGoogleLinked =>
      user?.providerData.any((p) => p.providerId == 'google.com') ?? false;

  static String get label {
    final u = user;
    if (u == null) return '로그인 안 됨';
    if (!isGoogleLinked) return '익명';
    return u.email ?? u.displayName ?? '구글 계정';
  }

  /// 지금 계정에 구글 계정을 연결한다.
  ///
  /// 그 구글 계정이 이미 다른 사용자(예: 예전 기기)로 쓰이고 있으면 그 계정으로 전환한다.
  /// 이때 지금 익명 계정의 세션 연결은 그 계정 것으로 바뀐다.
  static Future<GoogleLinkResult> linkGoogle() async {
    final u = await ensureSignedIn();
    try {
      if (defaultTargetPlatform == TargetPlatform.android) {
        // Android: 기본 구글 로그인(Credential Manager). 브라우저를 거치지 않는다.
        final credential = await _androidGoogleCredential();
        if (credential == null) return GoogleLinkResult.canceled;
        await u.linkWithCredential(credential);
      } else {
        // iOS 등: 웹 로그인 방식(Xcode 설정 후 기본 방식으로 바꿀 예정).
        await u.linkWithProvider(GoogleAuthProvider());
      }
      return GoogleLinkResult.linked;
    } on FirebaseAuthException catch (e) {
      if (e.code == 'credential-already-in-use' && e.credential != null) {
        await _auth.signInWithCredential(e.credential!);
        return GoogleLinkResult.switched;
      }
      if (e.code == 'provider-already-linked') return GoogleLinkResult.linked;
      if (e.code == 'web-context-canceled' || e.code == 'canceled') {
        return GoogleLinkResult.canceled;
      }
      rethrow;
    }
  }

  static bool _googleReady = false;

  /// 기기의 구글 계정을 고르게 하고 Firebase용 자격 증명을 만든다. 취소하면 null.
  static Future<AuthCredential?> _androidGoogleCredential() async {
    final google = GoogleSignIn.instance;
    if (!_googleReady) {
      // serverClientId 는 google-services.json 의 웹 클라이언트 ID(default_web_client_id)를 자동으로 쓴다.
      await google.initialize();
      _googleReady = true;
    }
    try {
      final account = await google.authenticate();
      final idToken = account.authentication.idToken;
      if (idToken == null) throw StateError('구글 로그인 토큰을 받지 못했습니다');
      return GoogleAuthProvider.credential(idToken: idToken);
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) return null;
      rethrow;
    }
  }
}

enum GoogleLinkResult { linked, switched, canceled }
