# 구슬항아리 iOS 인수인계

Android 앱은 테스트 배포(GitHub Releases) 중이고, iOS 는 **Apple 계정이 필요 없는 준비까지** 끝낸 상태입니다.
iOS 는 정식 배포가 아니라 **호스트용 iPhone 에 Xcode 로 직접 설치**하는 것이 목표입니다.
이 문서는 iOS 담당자가 이어서 할 일을 정리합니다.

## 1. 저장소와 빌드

```
roulette-app/
├─ game/   게임(웹, TypeScript/Parcel). 앱이 내장해서 127.0.0.1 로컬 서버로 띄운다
├─ app/    Flutter 앱 (lib/, ios/, android/)
├─ functions/  Cloud Functions(결과 푸시)
└─ hosting/    Firebase Hosting(초대 페이지, version.json)
```

필요: Xcode(최신), Flutter 3.50.1 stable, Node 22

```bash
cd app
tool/sync_game.sh          # game/ 을 빌드해 app/assets/game 으로 복사 (처음 한 번, 게임을 고칠 때마다)
flutter pub get
open ios/Runner.xcworkspace # 서명 팀 설정 후 실행
# 또는
flutter run -d <iPhone 또는 시뮬레이터>
```

- iOS 의존성은 **Swift Package Manager**(Flutter 3.50 기본)로 받는다. 플러그인이 SPM 을 지원하지 않으면 Flutter 가 Podfile 을 만들고 CocoaPods 를 쓴다.
- CI: `.github/workflows/ios.yml` 이 GitHub macOS 러너에서 시뮬레이터 빌드 → 헤드리스 시뮬레이터 실행 → 스크린샷을 남긴다(Actions 탭의 artifact `ios-simulator`).

## 2. 이미 해 둔 것

| 항목 | 내용 | 위치 |
|---|---|---|
| 번들 ID | `com.werwe.hangari`, 표시 이름 `구슬항아리` | Xcode 프로젝트, Info.plist |
| 최소 iOS | 15.0 | project.pbxproj |
| Firebase | 프로젝트 `werwe-hangari`, iOS 앱 `1:625824957776:ios:b9cc8caea9b08e97dc1855` 등록, `GoogleService-Info.plist` 를 Runner 에 추가(리소스 포함) | `ios/Runner/GoogleService-Info.plist` |
| Firebase 초기화 | `lib/firebase_options.dart`(iOS 값 포함) | |
| 구글 로그인 | `GIDClientID`, URL 스킴 `REVERSED_CLIENT_ID` 등록. iOS 도 기본 로그인(GoogleSignIn SDK)으로 계정 연결 | Info.plist, `lib/auth.dart` |
| 푸시 | `UIBackgroundModes: remote-notification`, entitlements `aps-environment`. iOS 는 APNs 토큰을 받은 뒤 FCM 토큰을 저장 | Info.plist, `Runner.entitlements`, `lib/push.dart` |
| 초대 링크 | entitlements `applinks:werwe-hangari.web.app`, 앱은 `app_links` 로 `/j/{코드}` 처리 | `Runner.entitlements`, `lib/invite.dart` |
| 내장 게임 | WKWebView 가 127.0.0.1 http 를 쓰도록 `NSAllowsLocalNetworking` | Info.plist |
| 업데이트 화면 | iOS 에서는 APK 다운로드 대신 "TestFlight/App Store 에서 업데이트" 안내 | `lib/app_update.dart` |

## 3. iOS 담당자가 할 일

**목표: 정식 배포가 아니라, 호스트로 쓸 iPhone 에 Xcode 로 직접 설치하는 것.**
(참가자는 Android 앱, 또는 이후 만들 참가자용 웹 페이지를 쓴다)

### 3-1. 호스트 iPhone 에 설치 (필수)

1. `app/` 에서 `tool/sync_game.sh` → `flutter pub get` 후 `ios/Runner.xcworkspace` 를 Xcode 로 연다.
2. `Runner` 타깃 → Signing & Capabilities → **Team** 에 본인 Apple ID(또는 팀) 선택.
   - **무료 Apple ID**: 설치는 되지만 **7일마다 다시 설치**해야 한다. Push Notifications·Associated Domains
     권한을 쓸 수 없으므로, 서명 오류가 나면 `Runner/Runner.entitlements` 연결(빌드 설정 `CODE_SIGN_ENTITLEMENTS`)을
     잠시 빼고 설치한다(호스트는 푸시를 받지 않으므로 기능상 문제 없음. 초대 링크는 코드 입력으로 대신).
   - **유료 개발자 계정(연 $99)**: 1년 유지, 푸시·초대 링크 권한 사용 가능.
   - 번들 ID `com.werwe.hangari` 를 다른 팀이 이미 쓰고 있다고 나오면 개인 접미사(예: `com.werwe.hangari.dev`)로
     바꿔 설치해도 된다. 단 이 경우 Firebase 에 iOS 앱을 그 번들 ID 로 추가 등록하고 `GoogleService-Info.plist`·
     `firebase_options.dart` 의 iOS 값을 갱신해야 구글 로그인이 된다(익명 로그인·세션은 그대로 동작).
3. iPhone 을 연결 → 개발자 모드 켜기(설정 → 개인정보 보호 및 보안 → 개발자 모드) → Run.
   처음 실행 시 iPhone 설정 → 일반 → VPN 및 기기 관리에서 개발자 앱을 신뢰.

### 3-2. 필요할 때만 (유료 계정)

- **참가자에게 iOS 푸시**: Apple Developer → Keys 에서 APNs 키(.p8) 생성 →
  Firebase 콘솔(werwe-hangari, **werwe.me@gmail.com** 계정) → 프로젝트 설정 → Cloud Messaging 에 업로드.
- **초대 링크로 iOS 앱 열기(Universal Links)**: `docs/ios/apple-app-site-association.template` 의 `TEAMID` 를 실제 팀 ID 로
  바꿔 `hosting/.well-known/apple-app-site-association`(확장자 없음)으로 저장 후 배포:
  ```bash
  npx firebase-tools deploy --only hosting --project werwe-hangari --account werwe.me@gmail.com
  ```
- **여러 사람에게 설치(TestFlight)**: 내부 테스터 100명까지는 심사 없이 가능. 지금 목표에는 필요 없다.

## 4. 실제 기기에서 확인할 것

- [ ] 앱 실행 시 게임 화면이 뜨는지(내장 게임, 127.0.0.1:47123), 명단 패널과 시작/섞기가 동작하는지
- [ ] 한 판 진행 후 당첨 팝업, 연속·면제권(3연속) 표시
- [ ] 익명 로그인 → 세션 메뉴에서 구글 계정 연결(기본 로그인 창), 로그아웃
- [ ] 세션 만들기(코드·QR), 다른 기기 참가, 실시간 명단, 나가기 → 다시 참가
- [ ] (유료 계정·APNs 등록 후) 결과 푸시: 참가자로 들어가 알림 허용 → 백그라운드에서 알림 수신
- [ ] (유료 계정·AASA 배포 후) 초대 링크를 눌러 앱이 바로 열리는지
- [ ] 앱 정보 화면에서 iOS 안내 문구가 나오는지

## 5. 참고

- 서버: Firestore(asia-northeast3), Cloud Functions `notifyRoundResult`(asia-northeast3), Hosting `werwe-hangari.web.app`. 보안 규칙은 `firestore.rules`.
- Firebase CLI 는 이 폴더에서 werwe.me 계정을 쓰도록 지정되어 있다(`.firebaserc` 기본 프로젝트 `werwe-hangari`).
- 할 일 전체: `app/TODO.md`
