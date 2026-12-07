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

  /// 명단에 넣을 기본 이름: 계정 이름 → 연결된 구글 계정의 이름 → 이메일 앞부분.
  /// (익명 계정에 구글을 나중에 연결하면 user.displayName 은 비어 있고 providerData 에만 있다.)
  static String get suggestedName {
    final u = user;
    if (u == null) return '';
    final google = u.providerData.where((p) => p.providerId == 'google.com');
    final email = u.email ?? (google.isEmpty ? null : google.first.email);
    return [
          u.displayName,
          if (google.isNotEmpty) google.first.displayName,
          email?.split('@').first,
        ].whereType<String>().where((n) => n.trim().isNotEmpty).firstOrNull ??
        '';
  }

  /// 연결된 구글 계정의 프로필 사진 주소(구글 연결 전이면 null).
  static String? get photoUrl {
    final u = user;
    if (u == null || !isGoogleLinked) return null;
    final google = u.providerData.where((p) => p.providerId == 'google.com');
    return u.photoURL ?? (google.isEmpty ? null : google.first.photoURL);
  }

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
      if (_nativeGoogle) {
        // Android(Credential Manager)·iOS(GoogleSignIn SDK): 기본 구글 로그인. 브라우저를 거치지 않는다.
        // iOS 는 Info.plist 의 GIDClientID 와 REVERSED_CLIENT_ID URL 스킴을 쓴다.
        final credential = await _nativeGoogleCredential();
        if (credential == null) return GoogleLinkResult.canceled;
        await u.linkWithCredential(credential);
      } else {
        // 그 밖의 플랫폼: 웹 로그인 방식.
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

  /// 로그아웃: 이 기기에서 구글 계정 연결을 끊고 새 익명 사용자로 다시 시작한다.
  /// 다시 "구글 계정 연결"을 누르면 그 구글 계정의 원래 사용자로 돌아간다.
  /// (세션 중에는 uid가 바뀌면 권한을 잃으므로 화면에서 막는다.)
  static Future<void> signOut() async {
    if (_nativeGoogle) {
      try {
        if (!_googleReady) {
          await GoogleSignIn.instance.initialize();
          _googleReady = true;
        }
        // 다음 연결 때 계정을 다시 고를 수 있게 기기 쪽 선택도 지운다.
        await GoogleSignIn.instance.signOut();
      } catch (_) {
        // 웹 방식으로 연결했던 경우 등: Firebase 로그아웃만 하면 된다.
      }
    }
    await _auth.signOut();
    await _auth.signInAnonymously();
  }

  static bool _googleReady = false;

  /// 기기의 구글 계정을 고르게 하고 Firebase용 자격 증명을 만든다. 취소하면 null.
  static bool get _nativeGoogle =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  static Future<AuthCredential?> _nativeGoogleCredential() async {
    final google = GoogleSignIn.instance;
    if (!_googleReady) {
      // Android: serverClientId 는 google-services.json 의 웹 클라이언트 ID(default_web_client_id)를 자동으로 쓴다.
      // iOS: clientId 는 Info.plist 의 GIDClientID(GoogleService-Info.plist 의 CLIENT_ID)를 쓴다.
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
