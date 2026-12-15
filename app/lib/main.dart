import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import 'app_update.dart';
import 'auth.dart';
import 'firebase_options.dart';
import 'game_server.dart';
import 'invite.dart';
import 'live.dart';
import 'live_rtdb.dart';
import 'participant_page.dart';
import 'roster.dart';
import 'session.dart';
import 'session_sheet.dart';
import 'widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Firebase(프로젝트 werwe-hangari). 실패해도 명단·게임 같은 로컬 기능은 그대로 쓸 수 있게 한다.
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    // 처음에는 익명으로 로그인한다(오프라인이면 실패해도 된다: 세션 기능만 못 쓴다).
    unawaited(
      Auth.ensureSignedIn().then<void>(
        (_) {},
        onError: (Object e) => debugPrint('[auth] 익명 로그인 실패: $e'),
      ),
    );
  } catch (e) {
    debugPrint('[firebase] 초기화 실패: $e');
  }
  await SessionInfo.load();
  // 내장한 게임 원본의 라이선스(MIT)를 앱 라이선스 화면에 표시한다.
  LicenseRegistry.addLicense(() async* {
    final text = await rootBundle.loadString('assets/game/LICENSE');
    yield LicenseEntryWithLineBreaks(['Marble Roulette (lazygyu)'], text);
  });
  // 디버그 빌드에서만 chrome://inspect 로 웹뷰를 들여다볼 수 있게 한다.
  if (kDebugMode && defaultTargetPlatform == TargetPlatform.android) {
    AndroidWebViewController.enableDebugging(true);
  }
  runApp(const MarbleRouletteApp());
  // 초대 링크(https://werwe-hangari.web.app/j/코드)로 앱이 열리면 참가를 묻는다.
  InviteHandler.start();
}

class MarbleRouletteApp extends StatelessWidget {
  const MarbleRouletteApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '구슬항아리',
      navigatorKey: InviteHandler.navigatorKey,
      scaffoldMessengerKey: InviteHandler.messengerKey,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.teal,
          brightness: Brightness.dark,
        ),
      ),
      // 참가자로 세션에 들어가 있으면 참가자 화면, 아니면(혼자 또는 호스트) 게임 화면.
      home: ValueListenableBuilder<SessionInfo?>(
        valueListenable: SessionInfo.current,
        builder: (context, info, _) => info != null && !info.isHost
            ? ParticipantPage(key: ValueKey(info.code), code: info.code)
            : const RoulettePage(),
      ),
    );
  }
}

class RoulettePage extends StatefulWidget {
  const RoulettePage({super.key});

  @override
  State<RoulettePage> createState() => _RoulettePageState();
}

class _RoulettePageState extends State<RoulettePage> {
  final _store = RosterStore();
  final _gameServer = GameServer();
  late final WebViewController _web;
  List<RosterItem> _items = [];
  bool _pageReady = false;

  /// 명단 패널 펼침 여부. 게임을 시작하면 아래로 내려간다.
  bool _panelOpen = true;

  /// 게임 진행 중 여부(게임의 .settings 패널에 hide 클래스가 붙어 있는 동안).
  bool _running = false;

  /// 진행 중인 판의 참가자 id. 시작부터 결과 반영까지 null이 아니다.
  /// 이 동안에는 텍스트 박스를 건드리지 않는다(게임이 구슬을 다시 만들기 때문).
  Set<String>? _round;

  /// 이번 판에 면제권으로 빠진 사람(세션 기록용).
  List<String> _roundExempted = const [];

  // ---- 세션(호스트) ----
  final _repo = SessionRepo();
  StreamSubscription<dynamic>? _rosterSub;

  /// 직전에 받은 서버 명단(달라진 항목만 쓰기 위해).
  Map<String, Map<String, dynamic>> _remote = {};

  /// 호스트로 세션을 열고 있으면 참가 코드.
  String? _hostCode;

  /// 진행 상황(레인 경주)을 세션에 쓰는 속도 조절기. 호스트 세션 중에만 쓴다.
  LiveChannels? _live;

  @override
  void initState() {
    super.initState();
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel('RouletteBridge', onMessageReceived: _onBridge)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            _pageReady = false;
            _round = null;
            _live?.stop(write: true); // 새로고침 등으로 판이 사라짐
            if (mounted && _running) setState(() => _running = false);
          },
          onPageFinished: (_) {
            _pageReady = true;
            _watchGameState();
            _syncToWeb();
          },
        ),
      );
    _gameServer.start().then((uri) {
      if (mounted) _web.loadRequest(uri);
    });
    _loadRoster().then((_) {
      _attachSession();
      // 이미 로그인되어 있는데 명단에 내 이름이 없으면 등록 창을 띄운다.
      _askSelfOnce();
    });
    SessionInfo.current.addListener(_attachSession);
  }

  @override
  void dispose() {
    SessionInfo.current.removeListener(_attachSession);
    _rosterSub?.cancel();
    _live?.stop(write: true);
    _gameServer.stop();
    super.dispose();
  }

  /// 호스트 세션이 있으면 명단을 서버(Firestore)에서 받고, 없으면 기기 저장 명단을 쓴다.
  void _attachSession() {
    final info = SessionInfo.current.value;
    final code = info != null && info.isHost ? info.code : null;
    if (code == _hostCode) return;
    _rosterSub?.cancel();
    _rosterSub = null;
    _remote = {};
    // 진행 중에 세션을 나가면 참가자 화면의 진행 카드를 닫아 둔다.
    _live?.stop(write: true);
    final uid = FirebaseAuth.instance.currentUser?.uid;
    _live = code == null
        ? null
        : LiveChannels(
            fast: (live) =>
                uid == null ? Future.value() : writeLiveRt(code, uid, live),
            slow: (live) => _repo.writeLive(code, live),
          );
    // 세션을 열자마자 진행 노드를 내 것으로 잡아 둔다(처음 쓴 사람만 쓸 수 있다).
    if (code != null && uid != null) {
      writeLiveRt(
        code,
        uid,
        LiveProgress.idle.toJson(),
      ).catchError((Object _) {});
    }
    setState(() => _hostCode = code);
    if (code == null) {
      _loadRoster();
      return;
    }
    _rosterSub = _repo.watchRoster(code).listen((snap) {
      _remote = {for (final d in snap.docs) d.id: d.data()};
      if (!mounted) return;
      setState(() {
        _items = [for (final d in snap.docs) rosterItemFromDoc(d.data())];
      });
      _syncToWeb();
    }, onError: (Object e) => _toast('세션 명단을 받지 못했습니다: $e'));
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  /// 명단 저장: 세션 중에는 서버로(달라진 항목만), 아니면 기기에.
  void _persist() {
    final code = _hostCode;
    if (code == null) {
      _store.save(_items);
      return;
    }
    _repo.syncRoster(code, _items, _remote, hostUid: Auth.user?.uid).catchError(
      (Object e) {
        _toast('세션에 저장하지 못했습니다: $e');
      },
    );
  }

  void _onBridge(JavaScriptMessage msg) {
    if (!mounted) return;
    if (msg.message == 'running') {
      setState(() {
        _running = true;
        _panelOpen = false;
      });
      return;
    }
    Map<String, dynamic> data = const {};
    try {
      data = jsonDecode(msg.message) as Map<String, dynamic>;
    } catch (_) {}
    if (data['state'] == 'progress') {
      // 진행 중인 판만 세션에 알린다(결과가 나오면 recordRound 가 running:false 를 쓴다).
      if (_round != null) {
        // at: 게임에서 읽은 시각(없으면 받은 시각). 참가 화면이 보고 사이를 고르게 이어 그릴 때 쓴다.
        final at = data['at'];
        _live?.report(
          LiveProgress.fromJson({
            ...data,
            'running': true,
            'at': at is num ? at.toInt() : DateTime.now().millisecondsSinceEpoch,
          }),
        );
      }
      return;
    }
    if (_running) setState(() => _running = false);
    _finishRound(data['winner'] as String?, [
      for (final n in (data['order'] as List?) ?? const []) '$n',
    ]);
  }

  /// 결과를 통계에 반영하고 당첨자 팝업을 띄운다.
  Future<void> _finishRound(
    String? winnerName, [
    List<String> finishOrder = const [],
  ]) async {
    final participants = _round;
    _round = null;
    if (participants == null || winnerName == null || winnerName.isEmpty) {
      _live?.stop(write: true); // 결과 없이 끝남
      _syncToWeb();
      return;
    }
    _live?.stop(); // 결과 기록(recordRound)이 running:false 를 함께 쓴다
    late RoundOutcome outcome;
    setState(() {
      outcome = applyRoundResult(_items, participants, winnerName);
    });
    _persist();
    final code = _hostCode;
    if (code != null) {
      // 참가자 앱이 이 기록을 보고 당첨 팝업을 띄운다.
      _repo
          .recordRound(
            code,
            outcome: outcome,
            participants: [
              for (final e in _items)
                if (participants.contains(e.id)) e.name,
            ],
            exempted: _roundExempted,
            finishOrder: finishOrder,
          )
          .catchError((Object e) => _toast('결과를 세션에 기록하지 못했습니다: $e'));
    }
    await showDialog<void>(
      context: context,
      builder: (_) => WinnerDialog(
        outcome: outcome,
        // 내 계정과 연결된 이름(예: app03) 기준. 세션 화면과 같은 규칙.
        isMe: winnerIsMe(_myName, outcome.winnerName),
      ),
    );
    // 면제권을 쓴 사람을 다시 넣는다. 팝업을 닫은 뒤에 해서 게임 결과 화면을 지키지 않는다.
    _syncToWeb();
  }

  /// 페이지 준비: 웹 내부 설정 패널 숨김, 당첨 기준 "마지막" 선택,
  /// 게임 시작/종료를 감지해 앱으로 알려 준다.
  Future<void> _watchGameState() => _web.runJavaScript('''
(function(){
  if (window.__rbObserver) return;
  // 웹 내부 패널은 앱 패널이 대신하므로 보이지 않게 한다(DOM은 유지해 JS 조작은 계속 가능).
  var style = document.createElement('style');
  style.textContent = '.settings{visibility:hidden !important;pointer-events:none !important;}';
  document.head.appendChild(style);
  (function attach(){
    var st = document.querySelector('.settings');
    var lastBtn = document.querySelector('.btn-last-winner');
    // 게임은 물리 엔진(wasm)이 준비된 뒤에야 버튼에 반응한다. 그 전에 누르면 무시되므로 준비를 기다린다.
    if (!st || !lastBtn || !window.roulette || !window.roulette.isReady) { setTimeout(attach, 200); return; }
    lastBtn.click();
    // 해상도는 앱이 정한다(웹 설정 패널은 숨김). Ultra는 프레임이 떨어져 High를 쓴다.
    if (window.roulette && window.roulette.getResolution() !== 'high') window.roulette.setResolution('high');
    var last = null;
    // 진행 상황(레인 경주): 사람별 남은 구슬 수와 가장 뒤처진 구슬의 진행률(%). 바뀔 때만 보낸다.
    var progressTimer = null;
    // 진행률은 게임이 순위를 매기는 값("결승까지 벽을 피해 가는 거리" d, progressMap.ts)으로 잰다.
    // 높이(y)로 재면 Pot of greed 처럼 아래로 떨어졌다 다시 올라가야 하는 맵에서 꼴찌가 거의 다 온 것처럼 보인다.
    // startDist: 이번 판 출발선(맨 앞 구슬)의 거리. 판마다 다시 잰다. 그보다 뒤(통로 위쪽)는 0%.
    var startDist = null;
    // 단계 확대: 남은 구슬이 모두 지금 보이는 구간의 절반을 지나면 그 뒤 절반만 레인에 펼친다(판 안에서는 되돌리지 않는다).
    //   0~100% → 모두 50% 통과 → 50~100% → 모두 75% 통과 → 75~100% → 모두 87.5% 통과 → 87.5~100%
    // 스킬 등으로 구간 앞쪽으로 밀려난 구슬은 레인 맨 앞(0)에 둔다.
    // 잠깐 지나치는 것(떨어지면서 순간 통과 등)으로는 확대하지 않게, 모두 ZOOM_HOLD_MS 동안 넘어 있어야 한다.
    var ZOOM_STEPS = [50, 75, 87.5], ZOOM_HOLD_MS = 1500, viewLo = 0, passSince = null;
    // 레인 위치는 0~100 직선 위에만 둔다. 막힌 곳(아주 큰 거리)이나 계산이 안 되는 값(NaN)도 레인 밖으로 나가지 않게 자른다.
    function clamp100(v){ return isFinite(v) ? Math.max(0, Math.min(100, v)) : 0; }
    function baseProgress(r, m){
      var keys = r._rankKeys, d = keys && keys.get(m);
      if (typeof d === 'number' && isFinite(d) && startDist > 0) return clamp100(100 * (1 - d / startDist));
      return clamp100(m.y / (r._stage.goalY || 1) * 100); // 순위 값이 없을 때만
    }
    function progress(){
      var r = window.roulette;
      if (!r || !r._stage) return;
      var left = {}, pos = {}, dots = {};
      var marbles = r._marbles || [];
      if (startDist === null && r._rankKeys && marbles.length) {
        var near = Infinity;
        for (var j = 0; j < marbles.length; j++) {
          var d0 = r._rankKeys.get(marbles[j]);
          if (typeof d0 === 'number' && d0 > 0 && d0 < 1e5 && d0 < near) near = d0;
        }
        if (near < Infinity) startDist = near;
      }
      var base = [], least = 100;
      for (var i = 0; i < marbles.length; i++) { base[i] = baseProgress(r, marbles[i]); least = Math.min(least, base[i]); }
      var next = null;
      for (var z = 0; z < ZOOM_STEPS.length; z++) if (ZOOM_STEPS[z] > viewLo) { next = ZOOM_STEPS[z]; break; }
      if (next !== null && marbles.length && least >= next) {
        if (passSince === null) passSince = Date.now();
        else if (Date.now() - passSince >= ZOOM_HOLD_MS) { viewLo = next; passSince = null; }
      } else passSince = null;
      for (var i = 0; i < marbles.length; i++) {
        var m = marbles[i];
        left[m.name] = (left[m.name] || 0) + 1;
        var p = Math.round(clamp100((base[i] - viewLo) / (100 - viewLo) * 100) * 10) / 10;
        pos[m.name] = pos[m.name] === undefined ? p : Math.min(pos[m.name], p);
        // 구슬 하나하나(레인에 작은 점으로). 0.1 단위(정수면 이어 그려도 계단처럼 멈칫댄다). 100 은 결승에 들어간 구슬만 쓴다.
        (dots[m.name] = dots[m.name] || []).push(Math.min(99, p));
      }
      // 결승에 들어간 구슬: 아직 남은 구슬이 있는 사람은 그 구슬을 결승선(100)에 둔 점으로 보여 주고,
      // 구슬이 다 들어간 사람은 들어간 순서대로 done 에 넣는다(1등, 2등 …). 레인에서 빼지 않고 결승선에 세워 둔다.
      var winners = r._winners || [], arrived = {}, done = [];
      for (var w = 0; w < winners.length; w++) arrived[winners[w].name] = (arrived[winners[w].name] || 0) + 1;
      var seen = {};
      for (var w = 0; w < winners.length; w++) {
        var wn = winners[w].name;
        seen[wn] = (seen[wn] || 0) + 1;
        if (!left[wn] && seen[wn] === arrived[wn]) done.push(wn);
      }
      // 들어간 구슬은 결승선(100) 점으로: 참가 화면에서 결승선까지 달려간 뒤 사라진다. 다 들어간 사람 것도 보낸다.
      for (var k in arrived) for (var a = 0; a < arrived[k]; a++) (dots[k] = dots[k] || []).push(100);
      for (var k in dots) dots[k].sort(function(a, b){ return a - b; });
      // at: 읽은 시각. 그대로여도 보낸다(참가 화면이 "멈춰 있음"을 알아야 보고 사이를 바르게 잇는다).
      RouletteBridge.postMessage(JSON.stringify({ state: 'progress', at: Date.now(), total: marbles.length + winners.length, left: left, pos: pos, dots: dots, done: done, view: viewLo }));
    }
    function report(){
      var running = st.classList.contains('hide');
      if (running === last) return;
      var wasRunning = last === true;
      last = running;
      if (progressTimer) { clearInterval(progressTimer); progressTimer = null; }
      if (running) {
        RouletteBridge.postMessage('running');
        startDist = null;
        viewLo = 0;
        passSince = null;
        progressTimer = setInterval(progress, 100);
        return;
      }
      if (!wasRunning) { RouletteBridge.postMessage('{"state":"idle"}'); return; }
      // 게임 종료: 당첨자(_result)와 도착 순서(_winners)를 읽어 보낸다.
      setTimeout(function(){
        var r = window.roulette, winner = null, order = [];
        try {
          var res = r && r._result;
          if (res && res.length) winner = res[0].name;
          // 승부가 미리 정해지면(남은 구슬이 모두 같은 이름) 아직 남은 구슬도 순서 끝에 붙인다.
          var done = (r && r._winners) || [];
          var left = ((r && r._marbles) || []).filter(function(m){ return done.indexOf(m) < 0; });
          order = done.concat(left).map(function(m){ return m.name; });
        } catch (e) {}
        RouletteBridge.postMessage(JSON.stringify({ state: 'idle', winner: winner, order: order }));
      }, 300);
    }
    window.__rbObserver = new MutationObserver(report);
    window.__rbObserver.observe(st, { attributes: true, attributeFilter: ['class'] });
    report();
  })();
})();
''');

  Future<void> _clickGameButton(String selector) =>
      _web.runJavaScript("document.querySelector('$selector')?.click();");

  Future<void> _shuffle() async {
    await _syncToWeb();
    await _clickGameButton('#btnShuffle');
  }

  Future<void> _start() async {
    if (buildNamesText(_items).isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('참가하는 명단이 없습니다')));
      return;
    }
    if (exemptionLeavesOne(_items)) {
      // 면제권을 쓰면 1명만 남는다: 판을 돌리지 않고(기록도 남기지 않고) 면제권만 쓴다.
      final left = _items.firstWhere((e) => e.participating).name;
      late List<String> used;
      setState(() => used = useExemptionsOnly(_items));
      _persist();
      _syncToWeb();
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('면제권만 썼어요'),
          content: Text(
            '${used.join(', ')}님이 면제권을 써서 $left님만 남았어요.\n'
            '게임은 하지 않고 기록도 남기지 않았어요.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('확인'),
            ),
          ],
        ),
      );
      return;
    }
    await _syncToWeb();
    // 참가자를 기록하고 면제권을 쓴다. 이후 결과가 나올 때까지 텍스트 박스는 그대로 둔다.
    setState(() {
      _roundExempted = [
        for (final e in _items)
          if (e.exempt && e.exemptions > 0) e.name,
      ];
      _round = beginRound(_items);
      _panelOpen = false;
    });
    _persist();
    await _clickGameButton('#btnStart');
  }

  Future<void> _loadRoster() async {
    final items = await _store.load();
    if (!mounted) return;
    setState(() => _items = items);
    _syncToWeb();
  }

  /// 앱의 명단이 기준(source of truth)이다.
  /// 바뀔 때마다 켜진 항목으로 문자열을 다시 만들어 텍스트 박스 전체를 덮어쓴다.
  Future<void> _syncToWeb() async {
    if (!_pageReady || _round != null) return;
    final text = jsonEncode(buildNamesText(_items));
    // 게임 초기화 전에 호출될 수 있으므로 #in_names가 생길 때까지 잠깐 기다린다.
    await _web.runJavaScript('''
(function(v){
  var tries = 0;
  (function apply(){
    var ta = document.querySelector('#in_names');
    if (!ta) { if (tries++ < 50) setTimeout(apply, 100); return; }
    if (ta.value === v) return;
    ta.value = v;
    ta.dispatchEvent(new Event('input', { bubbles: true }));
    ta.dispatchEvent(new Event('change', { bubbles: true }));
  })();
})($text);
''');
  }

  void _commit(VoidCallback change) {
    setState(change);
    _persist();
    _syncToWeb();
  }

  Future<void> _editItem([RosterItem? item]) async {
    final result = await showDialog<(String, int)>(
      context: context,
      builder: (_) => ItemDialog(
        item: item,
        // 통계는 이름으로 당첨자를 찾으므로 이름이 겹치면 안 된다.
        takenNames: {
          for (final e in _items)
            if (e != item) e.name,
        },
      ),
    );
    // 다이얼로그가 닫혀도 키보드가 남지 않도록 포커스를 해제한다.
    FocusManager.instance.primaryFocus?.unfocus();
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    if (result == null) return;
    final (name, count) = result;
    _commit(() {
      if (item == null) {
        _items.add(
          RosterItem(
            id: DateTime.now().microsecondsSinceEpoch.toString(),
            name: name,
            count: count,
          ),
        );
      } else {
        item
          ..name = name
          ..count = count;
      }
    });
  }

  /// 로그인한 내 계정과 연결된 명단 이름(없으면 null).
  String? get _myName {
    final uid = Auth.user?.uid;
    if (uid == null) return null;
    return _items.where((e) => e.memberUid == uid).firstOrNull?.name;
  }

  bool _askedSelf = false;

  /// 앱을 켰을 때 한 번만 확인한다(취소하면 이번 실행 동안 다시 묻지 않음).
  Future<void> _askSelfOnce() async {
    if (_askedSelf) return;
    _askedSelf = true;
    // 익명 로그인/세션 명단 수신이 끝날 시간을 잠깐 준다.
    await Future<void>.delayed(const Duration(seconds: 2));
    await _ensureSelfInRoster();
  }

  /// 로그인 직후: 명단에 내 계정과 연결된 이름이 없으면 이름을 받아 넣는다(기본 갯수 20).
  /// 이미 명단에 있는 이름(아무와도 연결되지 않은)을 입력하면 그 이름을 내 것으로 연결한다.
  Future<void> _ensureSelfInRoster() async {
    final user = Auth.user;
    if (user == null || !Auth.isGoogleLinked || !mounted) return;
    final mine = _items.where((e) => e.memberUid == user.uid).firstOrNull;
    if (mine != null) {
      // 이미 등록된 내 이름: 구글 사진이 바뀌었으면 맞춘다.
      final photo = Auth.photoUrl;
      if (photo != null && mine.photoUrl != photo) {
        _commit(() => mine.photoUrl = photo);
      }
      return;
    }
    final result = await showDialog<(String, int)>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ItemDialog(
        title: '내 이름 등록',
        message: '명단에 들어갈 내 이름을 입력하세요.\n이미 명단에 있는 이름이면 그 이름과 연결됩니다.',
        initialName: sanitizeName(Auth.suggestedName),
        initialCount: selfDefaultCount,
        confirmLabel: '등록',
        // 다른 계정과 연결된 이름만 막는다.
        takenNames: {
          for (final e in _items)
            if (e.memberUid != null) e.name,
        },
      ),
    );
    FocusManager.instance.primaryFocus?.unfocus();
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    if (result == null) return;
    final (name, count) = result;
    _commit(() {
      final existing = _items.where((e) => e.name == name).firstOrNull;
      if (existing != null) {
        existing.memberUid = user.uid;
        existing.photoUrl = Auth.photoUrl;
      } else {
        _items.add(
          RosterItem(
            id: DateTime.now().microsecondsSinceEpoch.toString(),
            name: name,
            count: count,
            memberUid: user.uid,
            photoUrl: Auth.photoUrl,
          ),
        );
      }
    });
  }

  /// 기록 초기화(테스트 판과 실제 내기를 나누고 싶을 때). 되돌릴 수 없으므로 한 번 더 묻는다.
  Future<void> _confirmResetStats() async {
    final plays = _items.fold<int>(0, (s, e) => s + e.played);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.restart_alt),
        title: const Text('기록을 초기화할까요?'),
        content: Text(
          '명단 ${_items.length}명의 참가·당첨·연속·면제권을 모두 0으로 되돌려요'
          '${plays > 0 ? ' (지금까지 $plays번 참가 기록)' : ''}.\n'
          '이름과 구슬 수, 참가 스위치는 그대로예요.\n'
          '${_hostCode != null ? '세션 참가자 화면의 최근 당첨도 비워져요.\n' : ''}'
          '되돌릴 수 없어요.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('취소'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('초기화'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    _commit(() => resetStats(_items));
    final code = _hostCode;
    if (code != null) {
      _repo
          .clearLastResult(code)
          .catchError((Object e) => _toast('세션의 최근 결과를 비우지 못했어요: $e'));
    }
    _toast('기록을 초기화했어요');
  }

  void _deleteItem(RosterItem item) {
    final index = _items.indexOf(item);
    _commit(() => _items.remove(item));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('${item.name} 삭제됨'),
          action: SnackBarAction(
            label: '되돌리기',
            onPressed: () => _commit(() => _items.insert(index, item)),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final enabledCount = _items.where((e) => e.participating).length;
    final total = _items
        .where((e) => e.participating)
        .fold<int>(0, (sum, e) => sum + e.count);

    final theme = Theme.of(context);
    final maxPanel = MediaQuery.sizeOf(context).height * 0.45;

    return Scaffold(
      body: SafeArea(
        child: Stack(
          children: [
            // 게임은 화면 전체를 쓴다.
            Positioned.fill(child: WebViewWidget(controller: _web)),
            // 명단 패널: 내용만큼만 높이를 차지하고 게임 위에 떠 있다.
            Align(
              alignment: Alignment.bottomCenter,
              child: IgnorePointer(
                ignoring: !_panelOpen,
                child: AnimatedSlide(
                  offset: _panelOpen ? Offset.zero : const Offset(0, 1.1),
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeOutCubic,
                  child: _buildPanel(theme, maxPanel, enabledCount, total),
                ),
              ),
            ),
            // 패널이 내려가 있을 때만 보이는 다시 열기 버튼.
            Positioned(
              right: 16,
              bottom: 16,
              child: IgnorePointer(
                ignoring: _panelOpen,
                child: AnimatedScale(
                  scale: _panelOpen ? 0 : 1,
                  duration: const Duration(milliseconds: 200),
                  child: FloatingActionButton.small(
                    tooltip: '명단',
                    onPressed: () => setState(() => _panelOpen = true),
                    child: Icon(
                      _running
                          ? Icons.hourglass_top
                          : Icons.format_list_bulleted,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openSessionSheet() => SessionSheet.show(
    context,
    items: _items,
    // 세션을 끝내면 마지막 명단·통계를 기기에 저장해 혼자 쓰기로 돌아간다.
    onEnded: () => _store.save(_items),
    onSignedIn: _ensureSelfInRoster,
  );

  /// 목록 맨 아래의 "+ 이름 추가" 줄.
  Widget _addRow(ThemeData theme) => InkWell(
    key: const ValueKey('add-row'),
    onTap: _editItem,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: theme.colorScheme.primary.withValues(alpha: 0.6),
                width: 1.5,
              ),
            ),
            child: Icon(Icons.add, color: theme.colorScheme.primary),
          ),
          const SizedBox(width: 12),
          Text(
            '이름 추가',
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    ),
  );

  Widget _buildPanel(
    ThemeData theme,
    double maxHeight,
    int enabledCount,
    int total,
  ) {
    final busy = _running;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Material(
        color: theme.colorScheme.surfaceContainer.withValues(alpha: 0.94),
        elevation: 8,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 손잡이: 탭하거나 아래로 밀면 패널을 내린다.
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _panelOpen = false),
              onVerticalDragEnd: (d) {
                if ((d.primaryVelocity ?? 0) > 200) {
                  setState(() => _panelOpen = false);
                }
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.onSurfaceVariant.withValues(
                        alpha: 0.5,
                      ),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ),
            ),
            // 헤더: 제목·요약 | 세션 코드 칩 | 세션 버튼 | 더보기
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 4, 4),
              child: Row(
                children: [
                  Text(
                    '명단',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '참가 $enabledCount · 구슬 $total',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (_hostCode != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 2),
                      child: ActionChip(
                        avatar: const Icon(
                          Icons.circle,
                          size: 10,
                          color: Colors.tealAccent,
                        ),
                        label: Text(_hostCode!),
                        labelStyle: theme.textTheme.labelMedium?.copyWith(
                          letterSpacing: 1.5,
                          fontWeight: FontWeight.w700,
                        ),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        onPressed: busy ? null : _openSessionSheet,
                      ),
                    ),
                  // 세션 중이 아니면 "세션" 이라고 적힌 버튼으로 입구를 분명히 보여 준다.
                  // (호스트 중에는 위의 코드 칩이 세션 메뉴를 연다)
                  if (_hostCode == null)
                    TextButton.icon(
                      onPressed: busy ? null : _openSessionSheet,
                      icon: const Icon(Icons.groups_outlined, size: 20),
                      label: const Text('세션'),
                    ),
                  PopupMenuButton<String>(
                    tooltip: '더보기',
                    icon: const Icon(Icons.more_vert),
                    onSelected: (v) {
                      if (v == 'info') AppInfoSheet.show(context);
                      if (v == 'reload') _web.reload();
                      if (v == 'reset') _confirmResetStats();
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'reset',
                        enabled: !busy && _items.isNotEmpty,
                        child: const ListTile(
                          leading: Icon(Icons.restart_alt),
                          title: Text('기록 초기화'),
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                      const PopupMenuDivider(),
                      const PopupMenuItem(
                        value: 'info',
                        child: ListTile(
                          leading: Icon(Icons.info_outline),
                          title: Text('앱 정보 · 업데이트'),
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'reload',
                        child: ListTile(
                          leading: Icon(Icons.refresh),
                          title: Text('게임 다시 불러오기'),
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: _items.isEmpty
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                          child: Text(
                            '추첨할 이름을 추가하세요',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        _addRow(theme),
                      ],
                    )
                  : ReorderableListView.builder(
                      shrinkWrap: true,
                      padding: EdgeInsets.zero,
                      footer: _addRow(theme),
                      itemCount: _items.length,
                      onReorderItem: (from, to) => _commit(
                        () => _items.insert(to, _items.removeAt(from)),
                      ),
                      itemBuilder: (context, i) {
                        final item = _items[i];
                        return Dismissible(
                          key: ValueKey(item.id),
                          direction: DismissDirection.endToStart,
                          background: Container(
                            color: Colors.red.shade700,
                            alignment: Alignment.centerRight,
                            padding: const EdgeInsets.only(right: 20),
                            child: const Icon(Icons.delete),
                          ),
                          onDismissed: (_) => _deleteItem(item),
                          child: RosterTile(
                            item: item,
                            isMe:
                                item.memberUid != null &&
                                item.memberUid == Auth.user?.uid,
                            locked: busy,
                            onToggle: (v) => _commit(() => item.enabled = v),
                            onCount: (c) => _commit(() => item.count = c),
                            onExempt: (v) => _commit(() => item.exempt = v),
                            onTap: () => _editItem(item),
                          ),
                        );
                      },
                    ),
            ),
            const Divider(height: 1),
            // 아래: 섞기(보조) + 시작(주 버튼)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Row(
                children: [
                  SizedBox(
                    height: 52,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      onPressed: busy ? null : _shuffle,
                      icon: const Icon(Icons.shuffle, size: 20),
                      label: const Text('섞기'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SizedBox(
                      height: 52,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                          textStyle: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        onPressed: busy ? null : _start,
                        icon: Icon(
                          busy ? Icons.hourglass_top : Icons.play_arrow_rounded,
                          size: 26,
                        ),
                        label: Text(busy ? '진행 중' : '시작'),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
