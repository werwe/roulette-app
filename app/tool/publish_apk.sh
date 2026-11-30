#!/usr/bin/env bash
# 테스트용 Android APK(arm64)를 빌드해서 GitHub Release 에 올린다.
# 초대 페이지의 "Android 앱 받기" 버튼은 항상 최신 릴리스의 이 파일을 받는다:
#   https://github.com/werwe/roulette-app/releases/latest/download/gooseul-hangari.apk
# (Firebase 무료 요금제는 Hosting 에 APK 를 올릴 수 없어서 GitHub Releases 를 쓴다.)
#
# 사용: tool/publish_apk.sh <태그>   예) tool/publish_apk.sh v1.0.0-test.2
#   - gh CLI 로그인이 필요하다(gh auth login). 프리릴리스로 올리면 latest 링크에 잡히지 않으니 일반 릴리스로 올린다.
# 지금 release 빌드는 디버그 키로 서명된다(구글 로그인·App Links 지문과 같음).
set -euo pipefail
TAG="${1:?태그를 주세요. 예) v1.0.0-test.2}"
APP_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$APP_DIR"
[ -f assets/game/index.html ] || tool/sync_game.sh
flutter build apk --release --split-per-abi --target-platform android-arm64
mkdir -p build/release
cp build/app/outputs/flutter-apk/app-arm64-v8a-release.apk build/release/gooseul-hangari.apk
gh release create "$TAG" build/release/gooseul-hangari.apk \
  --repo werwe/roulette-app --target main \
  --title "구슬항아리 $TAG (테스트 빌드)" \
  --notes "Android 테스트 빌드(arm64). 설치 시 '출처를 알 수 없는 앱' 허용이 필요할 수 있습니다."
