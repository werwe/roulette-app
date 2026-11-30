# 구슬항아리

구슬을 굴려 당첨자를 뽑는 추첨 앱(iOS/Android).
명단 관리, 연속 당첨 통계, 면제권 기능을 게임 위에 얹었다.

> 게임 엔진은 [Marble Roulette by lazygyu](https://github.com/lazygyu/roulette)(MIT)를 기반으로 한다.
> "Marble Roulette" / "마블 룰렛"은 lazygyu의 상표이므로 이 프로젝트는 다른 이름(구슬항아리)을 쓴다.

## 구조

```
game/   게임(웹). lazygyu/roulette 에서 출발해 앱 내장용으로 수정
        - 광고, 방문 통계, 외부 서버(키워드, 맵 공유마당) 제거 → 오프라인 동작
        - 공지 패널 제거, 기본 해상도 High
app/    Flutter 앱. game/ 빌드 결과를 에셋으로 넣고 127.0.0.1 로컬 서버로 띄운다
        - 명단 오버레이, 섞기/시작, 당첨 팝업, 연속 당첨/면제권 통계
```

원본(lazygyu/roulette)의 업데이트는 따라가지 않는다. 게임 코드는 이 저장소에서 직접 고친다.

## 빌드

필요: Node 22+, Flutter 3.50+, Android SDK (iOS는 Xcode)

```bash
cd app
tool/sync_game.sh      # game/ 을 빌드해서 app/assets/game 으로 복사 (게임을 고칠 때마다)
flutter test
flutter run -d <기기 ID>
```

`app/assets/game/` 은 생성물이라 커밋하지 않는다. 처음 받았거나 게임을 고쳤으면 `tool/sync_game.sh` 를 먼저 실행한다.

## 라이선스

- `game/`: MIT License, Copyright (c) 2022 LazyGyu — [game/LICENSE](game/LICENSE)
  (앱의 정보(ⓘ) → 라이선스 화면에도 표시된다)
- 할 일과 확정된 규칙: [app/TODO.md](app/TODO.md)
