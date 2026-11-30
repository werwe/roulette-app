// Firebase 설정 (프로젝트 werwe-hangari, 계정 werwe.me).
// FlutterFire CLI 대신 `firebase apps:sdkconfig --account werwe.me@gmail.com` 결과로 만들었다.
// 여기 있는 API 키는 앱을 식별하는 공개 값이다(비밀 아님). 보안은 Firestore 규칙으로 지킨다.
// ignore_for_file: type=lint
import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) {
      throw UnsupportedError('웹은 지원하지 않습니다.');
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.iOS:
        return ios;
      default:
        throw UnsupportedError('$defaultTargetPlatform 은 지원하지 않습니다.');
    }
  }

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyCf21IljOWpM6Ch_Y2y5KdQ1qGws4WpW2g',
    appId: '1:625824957776:android:f67a733fbe313e11dc1855',
    messagingSenderId: '625824957776',
    projectId: 'werwe-hangari',
    storageBucket: 'werwe-hangari.firebasestorage.app',
  );

  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: 'AIzaSyALqnbzkujuCNSXbDNpsrBi3nseaSaJmUA',
    appId: '1:625824957776:ios:b9cc8caea9b08e97dc1855',
    messagingSenderId: '625824957776',
    projectId: 'werwe-hangari',
    storageBucket: 'werwe-hangari.firebasestorage.app',
    iosBundleId: 'com.werwe.hangari',
  );
}
