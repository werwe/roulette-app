import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

/// 결과 푸시: 참가자 기기의 FCM 토큰을 users/{uid} 에 저장한다.
///
/// 토큰은 본인만 읽을 수 있는 users/{uid} 에 둔다(members 는 다른 참가자도 읽을 수 있음).
/// 호스트가 결과를 기록하면 Cloud Function(functions/index.js)이 세션 참가자의 토큰으로 푸시를 보낸다.
class Push {
  static StreamSubscription<String>? _refreshSub;
  static String? _registeredUid;

  /// 알림 권한을 요청하고 토큰을 저장한다. 권한이 없거나 실패해도 앱 동작에는 영향이 없다.
  static Future<bool> register(String uid) async {
    try {
      final messaging = FirebaseMessaging.instance;
      final settings = await messaging.requestPermission();
      if (settings.authorizationStatus == AuthorizationStatus.denied) {
        debugPrint('[push] 알림 권한 거부');
        return false;
      }
      // firebase_messaging 17 은 register()/onRegistered(FID 직접 전송)를 권장하지만,
      // 서버(Admin SDK sendEach)는 지금 등록 토큰 방식으로 보낸다. 서버를 바꿀 때 함께 옮긴다.
      // iOS 는 APNs 토큰이 준비된 뒤에야 FCM 토큰을 받을 수 있다(시뮬레이터에서는 오지 않음).
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        String? apns;
        for (var i = 0; i < 10 && apns == null; i++) {
          apns = await messaging.getAPNSToken();
          if (apns == null) {
            await Future<void>.delayed(const Duration(seconds: 1));
          }
        }
        if (apns == null) {
          debugPrint('[push] APNs 토큰 없음(시뮬레이터이거나 APNs 설정 전)');
          return false;
        }
      }
      // ignore: deprecated_member_use
      final token = await messaging.getToken();
      if (token == null) return false;
      await _save(uid, token);
      if (_registeredUid != uid) {
        await _refreshSub?.cancel();
        // ignore: deprecated_member_use
        _refreshSub = messaging.onTokenRefresh.listen((t) => _save(uid, t));
        _registeredUid = uid;
      }
      return true;
    } catch (e) {
      debugPrint('[push] 등록 실패: $e');
      return false;
    }
  }

  static Future<void> _save(String uid, String token) =>
      FirebaseFirestore.instance.collection('users').doc(uid).set({
        'fcmToken': token,
        'platform': defaultTargetPlatform.name,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
}
