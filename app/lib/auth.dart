import 'package:firebase_auth/firebase_auth.dart';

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
      await u.linkWithProvider(GoogleAuthProvider());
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
}

enum GoogleLinkResult { linked, switched, canceled }
