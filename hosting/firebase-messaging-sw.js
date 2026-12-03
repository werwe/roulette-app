// 결과 푸시(웹)용 서비스 워커. FCM 이 보내는 notification 메시지는 SDK 가 알아서 알림으로 띄우고,
// 알림을 누르면 함수가 넣어 준 fcmOptions.link(세션 페이지)로 연다.
importScripts('/__/firebase/12.0.0/firebase-app-compat.js');
importScripts('/__/firebase/12.0.0/firebase-messaging-compat.js');
importScripts('/firebase-config.js');

firebase.initializeApp(self.FIREBASE_CONFIG);
firebase.messaging();

self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (e) => e.waitUntil(self.clients.claim()));
