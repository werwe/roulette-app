// 기기 웹뷰(디버그 빌드)에서 JS를 실행하고 결과를 출력한다.
// 사용: node tool/webview_eval.mjs "<js 식>"   (먼저 adb forward tcp:9222 localabstract:webview_devtools_remote_<pid>)
const expr = process.argv[2];
const pages = await (await fetch('http://127.0.0.1:9222/json')).json();
const page = pages.find((p) => p.url.startsWith('http://127.0.0.1')) ?? pages[0];
const ws = new WebSocket(page.webSocketDebuggerUrl);
await new Promise((r) => ws.addEventListener('open', r));
ws.send(JSON.stringify({ id: 1, method: 'Runtime.evaluate', params: { expression: expr, awaitPromise: true, returnByValue: true } }));
ws.addEventListener('message', (e) => {
  const msg = JSON.parse(e.data);
  if (msg.id !== 1) return;
  console.log(JSON.stringify(msg.result?.result?.value ?? msg.result ?? msg, null, 2));
  ws.close();
  process.exit(0);
});
setTimeout(() => { console.error('timeout'); process.exit(1); }, 20000);
