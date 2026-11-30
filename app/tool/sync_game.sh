#!/usr/bin/env bash
# 게임(../game)을 빌드해서 Flutter 에셋(assets/game)으로 복사한다.
# 사용: tool/sync_game.sh [게임 경로, 기본 ../game]
set -euo pipefail
APP_DIR="$(cd "$(dirname "$0")/.." && pwd)"
GAME_DIR="$(cd "${1:-$APP_DIR/../game}" && pwd)"

cd "$GAME_DIR"
[ -d node_modules ] || npx --yes yarn@1.22.22 install --frozen-lockfile
rm -rf dist-embed
# 앱 안의 로컬 서버에서 쓰므로 상대 경로로 빌드한다.
npx parcel build index.html --public-url ./ --dist-dir dist-embed --no-source-maps --no-cache

rm -rf "$APP_DIR/assets/game"
mkdir -p "$APP_DIR/assets/game"
cp -R dist-embed/. "$APP_DIR/assets/game/"
cp LICENSE "$APP_DIR/assets/game/LICENSE"
echo "copied $(git rev-parse --short HEAD) ($(git branch --show-current)) -> assets/game"
