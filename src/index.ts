import './localization';
import { initMapSelector } from './mapSelector';
import options from './options';
import { Roulette } from './roulette';

const roulette = new Roulette();

(window as any).roulette = roulette;
// 오프라인 내장판: 맵 공유마당(외부 서버)은 쓰지 않고 내장 맵만 쓴다.
(window as any).initMapSelector = (onMapChange: () => void, toast: (key: string) => void) =>
  initMapSelector({ roulette, apiBase: '', onMapChange, toast, mapBrowser: false });

(window as any).options = options;
// 오프라인 내장판: 광고 없이 녹화만 준비하고 바로 시작한다.
(window as any).ads = {
  beginRound(onStart: () => void) {
    roulette.startRecording().then(onStart);
  },
  showResult() {},
};
