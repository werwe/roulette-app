import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import 'firebase_options.dart';
import 'game_server.dart';
import 'roster.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Firebase(프로젝트 werwe-hangari). 실패해도 명단·게임 같은 로컬 기능은 그대로 쓸 수 있게 한다.
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
  } catch (e) {
    debugPrint('[firebase] 초기화 실패: $e');
  }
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
}

class MarbleRouletteApp extends StatelessWidget {
  const MarbleRouletteApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '구슬항아리',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.teal,
          brightness: Brightness.dark,
        ),
      ),
      home: const RoulettePage(),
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
    _loadRoster();
  }

  @override
  void dispose() {
    _gameServer.stop();
    super.dispose();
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
    if (_running) setState(() => _running = false);
    _finishRound(data['winner'] as String?);
  }

  /// 결과를 통계에 반영하고 당첨자 팝업을 띄운다.
  Future<void> _finishRound(String? winnerName) async {
    final participants = _round;
    _round = null;
    if (participants == null || winnerName == null || winnerName.isEmpty) {
      _syncToWeb();
      return;
    }
    late RoundOutcome outcome;
    setState(() {
      outcome = applyRoundResult(_items, participants, winnerName);
    });
    _store.save(_items);
    await showDialog<void>(
      context: context,
      builder: (_) => _WinnerDialog(outcome: outcome),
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
    if (!st || !lastBtn) { setTimeout(attach, 200); return; }
    lastBtn.click();
    // 해상도는 앱이 정한다(웹 설정 패널은 숨김). Ultra는 프레임이 떨어져 High를 쓴다.
    if (window.roulette && window.roulette.getResolution() !== 'high') window.roulette.setResolution('high');
    var last = null;
    function report(){
      var running = st.classList.contains('hide');
      if (running === last) return;
      var wasRunning = last === true;
      last = running;
      if (running) { RouletteBridge.postMessage('running'); return; }
      if (!wasRunning) { RouletteBridge.postMessage('{"state":"idle"}'); return; }
      // 게임 종료: 당첨자(_result)와 도착 순서(_winners)를 읽어 보낸다.
      setTimeout(function(){
        var r = window.roulette, winner = null, order = [];
        try {
          var res = r && r._result;
          if (res && res.length) winner = res[0].name;
          order = ((r && r._winners) || []).map(function(m){ return m.name; });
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
    await _syncToWeb();
    // 참가자를 기록하고 면제권을 쓴다. 이후 결과가 나올 때까지 텍스트 박스는 그대로 둔다.
    setState(() {
      _round = beginRound(_items);
      _panelOpen = false;
    });
    _store.save(_items);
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
    _store.save(_items);
    _syncToWeb();
  }

  Future<void> _editItem([RosterItem? item]) async {
    final result = await showDialog<(String, int)>(
      context: context,
      builder: (_) => _ItemDialog(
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
            Padding(
              padding: const EdgeInsets.only(left: 16, right: 4),
              child: Row(
                children: [
                  Text('명단', style: theme.textTheme.titleMedium),
                  const SizedBox(width: 8),
                  Text(
                    '$enabledCount/${_items.length}명 · 구슬 $total개',
                    style: theme.textTheme.bodySmall,
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: '정보',
                    icon: const Icon(Icons.info_outline),
                    onPressed: () => showLicensePage(
                      context: context,
                      applicationName: '구슬항아리',
                      applicationLegalese:
                          'Based on Marble Roulette by lazygyu (MIT License).',
                    ),
                  ),
                  IconButton(
                    tooltip: '새로고침',
                    icon: const Icon(Icons.refresh),
                    onPressed: () => _web.reload(),
                  ),
                  IconButton(
                    tooltip: '추가',
                    icon: const Icon(Icons.person_add_alt_1),
                    onPressed: () => _editItem(),
                  ),
                ],
              ),
            ),
            Flexible(
              child: _items.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(20),
                      child: Text('오른쪽 위 + 버튼으로 명단을 추가하세요'),
                    )
                  : ReorderableListView.builder(
                      shrinkWrap: true,
                      padding: EdgeInsets.zero,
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
                          child: _RosterTile(
                            item: item,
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
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: busy ? null : _shuffle,
                      icon: const Icon(Icons.shuffle),
                      label: const Text('섞기'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: busy ? null : _start,
                      icon: const Icon(Icons.play_arrow),
                      label: Text(busy ? '진행 중' : '시작'),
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

class _RosterTile extends StatelessWidget {
  const _RosterTile({
    required this.item,
    required this.locked,
    required this.onToggle,
    required this.onCount,
    required this.onExempt,
    required this.onTap,
  });

  final RosterItem item;

  /// 게임 진행 중에는 면제권 버튼을 잠근다.
  final bool locked;
  final ValueChanged<bool> onToggle;
  final ValueChanged<int> onCount;
  final ValueChanged<bool> onExempt;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dim = item.participating ? null : theme.disabledColor;
    final stats = [
      if (item.streak > 0) '🔥 연속 ${item.streak}',
      '당첨 ${item.wins}/${item.played}',
      if (item.exemptions > 0) '🎟️ 면제권 ${item.exemptions}',
    ].join(' · ');

    Widget? exemptButton;
    if (item.exempt) {
      exemptButton = InputChip(
        label: const Text('면제 중'),
        avatar: const Icon(Icons.shield, size: 16),
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        onDeleted: locked ? null : () => onExempt(false),
        deleteButtonTooltipMessage: '면제 취소',
      );
    } else if (item.exemptions > 0 && item.enabled) {
      exemptButton = FilledButton.tonal(
        style: FilledButton.styleFrom(
          visualDensity: VisualDensity.compact,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.symmetric(horizontal: 10),
        ),
        onPressed: locked ? null : () => onExempt(true),
        child: const Text('면제권 사용'),
      );
    }

    return ListTile(
      contentPadding: const EdgeInsets.only(left: 8, right: 40),
      onTap: onTap,
      leading: Switch(
        value: item.enabled && !item.exempt,
        // 면제 중에는 스위치 대신 "면제 중" 칩으로 취소한다.
        onChanged: item.exempt ? null : onToggle,
      ),
      title: Row(
        children: [
          Flexible(
            child: Text(
              item.name,
              style: TextStyle(color: dim),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (exemptButton != null) ...[const SizedBox(width: 8), exemptButton],
        ],
      ),
      subtitle: Text(stats, style: theme.textTheme.bodySmall),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            icon: const Icon(Icons.remove),
            onPressed: item.count > 1 ? () => onCount(item.count - 1) : null,
          ),
          SizedBox(
            width: 28,
            child: Text(
              '${item.count}',
              textAlign: TextAlign.center,
              style: TextStyle(color: dim, fontWeight: FontWeight.bold),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.add),
            onPressed: () => onCount(item.count + 1),
          ),
        ],
      ),
    );
  }
}

class _WinnerDialog extends StatelessWidget {
  const _WinnerDialog({required this.outcome});

  final RoundOutcome outcome;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final winner = outcome.winner;
    return AlertDialog(
      icon: const Text('🎯', style: TextStyle(fontSize: 40)),
      title: const Text('당첨'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            outcome.winnerName,
            style: theme.textTheme.headlineMedium?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          if (winner != null)
            Text(
              '🔥 ${outcome.streak}연속 당첨',
              style: theme.textTheme.titleMedium,
            ),
          if (outcome.exemptionIssued) ...[
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.tertiaryContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                children: [
                  Text(
                    '🎟️ 면제권 발급',
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: theme.colorScheme.onTertiaryContainer,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '$streakForExemption연속 당첨으로 면제권 1장을 받았습니다.\n'
                    '보유 ${winner!.exemptions}장 · 연속 기록은 0부터 다시 셉니다.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: theme.colorScheme.onTertiaryContainer,
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (winner == null)
            Text(
              '명단에 없는 이름이라 통계에 반영하지 않았습니다.',
              style: theme.textTheme.bodySmall,
            ),
        ],
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('확인'),
        ),
      ],
    );
  }
}

class _ItemDialog extends StatefulWidget {
  const _ItemDialog({this.item, this.takenNames = const {}});

  final RosterItem? item;
  final Set<String> takenNames;

  @override
  State<_ItemDialog> createState() => _ItemDialogState();
}

class _ItemDialogState extends State<_ItemDialog> {
  late final _name = TextEditingController(text: widget.item?.name ?? '');
  late final _count = TextEditingController(text: '${widget.item?.count ?? 1}');
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _count.dispose();
    super.dispose();
  }

  void _submit() {
    final name = sanitizeName(_name.text);
    final count = int.tryParse(_count.text.trim()) ?? 0;
    if (name.isEmpty || count < 1) return;
    if (widget.takenNames.contains(name)) {
      setState(() => _error = '이미 있는 이름입니다');
      return;
    }
    Navigator.pop(context, (name, count));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.item == null ? '명단 추가' : '명단 수정'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _name,
            autofocus: true,
            decoration: InputDecoration(labelText: '이름', errorText: _error),
            textInputAction: TextInputAction.next,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
          TextField(
            controller: _count,
            decoration: const InputDecoration(labelText: '갯수'),
            keyboardType: TextInputType.number,
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('취소'),
        ),
        FilledButton(onPressed: _submit, child: const Text('저장')),
      ],
    );
  }
}
