# 구슬항아리 앱 (Flutter)

빌드 방법과 저장소 구조는 [루트 README](../README.md)를 본다.

- `lib/main.dart`: 화면(웹뷰 + 명단 오버레이), 게임 연동(JS 주입, `RouletteBridge` 채널)
- `lib/roster.dart`: 명단 모델, 연속 당첨/면제권 규칙, 저장
- `lib/game_server.dart`: 내장 게임을 127.0.0.1:47123 에서 서비스
- `tool/sync_game.sh`: `../game` 빌드 → `assets/game`
- `tool/webview_eval.mjs`: 디버그 빌드 웹뷰에서 JS 실행(해상도/프레임 측정 등)
- `TODO.md`: 확정된 규칙과 다음 작업
