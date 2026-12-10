import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:material_ui/material_ui.dart';

import 'app_update.dart';
import 'auth.dart';
import 'invite.dart';
import 'live.dart';
import 'live_card.dart';
import 'live_rtdb.dart';
import 'push.dart';
import 'roster.dart';
import 'session.dart';
import 'widgets.dart';

/// 참가자 화면: 게임 없이 명단, 최근 결과, 내 기록을 본다.
/// 내 줄의 참가 스위치와 면제권 사용만 바꿀 수 있다(나머지는 호스트가 관리).
class ParticipantPage extends StatefulWidget {
  const ParticipantPage({super.key, required this.code});

  final String code;

  @override
  State<ParticipantPage> createState() => _ParticipantPageState();
}

class _ParticipantPageState extends State<ParticipantPage> {
  final _repo = SessionRepo();
  final _subs = <StreamSubscription<dynamic>>[];

  String? _uid;
  bool _sessionLoaded = false;
  bool _closed = false;
  bool _missing = false;
  SessionResult? _lastResult;

  /// 게임 진행 상황(레인 경주)과 마지막으로 소식을 받은 때(끊김 판단).
  /// 두 곳에서 받는다: Realtime Database(새 호스트, 0.1초)와 세션 문서의 live(1초, 예전 호스트도 씀).
  LiveProgress? _rt;
  DateTime _rtAt = DateTime.now();
  LiveProgress _fs = LiveProgress.idle;
  DateTime _fsAt = DateTime.now();
  Timer? _staleTick;
  static const _staleAfter = Duration(seconds: 15);

  /// 세션 문서 쪽을 볼 때: Realtime Database 소식이 없거나, 거기는 멈췄는데(쓰기 실패, 예전 호스트가 이어서 진행)
  /// 세션 문서에서는 판이 돌고 있을 때.
  bool get _useFs {
    final rt = _rt;
    if (rt == null) return true;
    if (!_fs.running) return false;
    return !rt.running ||
        DateTime.now().difference(_rtAt) > const Duration(seconds: 3);
  }

  LiveProgress get _live => _useFs ? _fs : _rt!;
  DateTime get _liveAt => _useFs ? _fsAt : _rtAt;
  bool get _liveStale =>
      _live.running && DateTime.now().difference(_liveAt) > _staleAfter;

  /// 처음 받은 결과는 팝업 없이 보여 주기만 한다(들어오기 전 결과).
  String? _seenRoundId;
  bool _memberLoaded = false;
  bool _memberExists = true;
  String? _myItemId;
  List<RosterItem> _roster = const [];
  String? _error;

  String get code => widget.code;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      final user = await Auth.ensureSignedIn();
      if (!mounted) return;
      _uid = user.uid;
      // 앱이 꺼져 있어도 결과를 받을 수 있게 푸시 토큰을 등록한다(권한 요청 포함).
      unawaited(Push.register(user.uid));
      _subs
        ..add(_repo.watchSession(code).listen(_onSession, onError: _onError))
        ..add(
          _repo
              .watchMember(code, user.uid)
              .listen(_onMember, onError: _onError),
        )
        ..add(_repo.watchRoster(code).listen(_onRoster, onError: _onError))
        // 진행 상황은 Realtime Database 에서 빠르게 받는다(실패해도 세션 문서의 live 로 본다).
        ..add(watchLiveRt(code).listen(_onLiveRt, onError: (Object _) {}));
    } catch (e) {
      _onError(e);
    }
  }

  @override
  void dispose() {
    _staleTick?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  void _onError(Object e) {
    if (!mounted) return;
    setState(() {
      _error = e is FirebaseException && e.code == 'permission-denied'
          ? '이 세션에 접근할 수 없습니다. 다시 참가해 주세요.'
          : '연결 오류: $e';
    });
  }

  void _onSession(DocumentSnapshot<Map<String, dynamic>> snap) {
    final data = snap.data();
    final result = SessionResult.fromJson(data?['lastResult']);
    final isNew =
        _sessionLoaded &&
        result != null &&
        result.roundId.isNotEmpty &&
        result.roundId != _seenRoundId;
    setState(() {
      _sessionLoaded = true;
      _missing = !snap.exists;
      _closed = data?['closed'] == true;
      _lastResult = result;
      _fs = LiveProgress.fromJson(data?['live']);
      _fsAt = DateTime.now(); // 세션 문서가 바뀔 때마다(호스트는 진행 중 5초마다 갱신)
    });
    _watchStale();
    _seenRoundId = result?.roundId ?? _seenRoundId;
    if (isNew) _showResult(result);
  }

  /// Realtime Database 의 진행 상황(0.1초 간격). 노드가 없으면 예전 호스트라 세션 문서를 본다.
  void _onLiveRt(Map<String, dynamic>? live) {
    if (live == null) return;
    setState(() {
      _rt = LiveProgress.fromJson(live);
      _rtAt = DateTime.now();
    });
    _watchStale();
  }

  /// 진행 중에는 소식이 끊겼는지 몇 초마다 다시 본다.
  void _watchStale() {
    if (_live.running) {
      _staleTick ??= Timer.periodic(const Duration(seconds: 3), (_) {
        if (mounted) setState(() {});
      });
    } else {
      _staleTick?.cancel();
      _staleTick = null;
    }
  }

  void _onMember(DocumentSnapshot<Map<String, dynamic>> snap) {
    setState(() {
      _memberLoaded = true;
      _memberExists = snap.exists;
      _myItemId = snap.data()?['rosterItemId'] as String?;
    });
  }

  void _onRoster(QuerySnapshot<Map<String, dynamic>> snap) {
    setState(() {
      _roster = [for (final d in snap.docs) rosterItemFromDoc(d.data())];
    });
    _syncMyPhoto();
  }

  bool _photoSyncing = false;

  /// 내 이름의 사진을 지금 구글 계정 사진으로 맞춘다(고른 뒤에 구글을 연결한 경우 등).
  void _syncMyPhoto() {
    final me = _me;
    final photo = Auth.photoUrl;
    if (me == null || photo == null || me.photoUrl == photo || _photoSyncing) {
      return;
    }
    if (me.memberUid != _uid || _closed) return;
    _photoSyncing = true;
    _repo
        .setMyPhoto(code, me.id, photo)
        .catchError((_) {})
        .whenComplete(() => _photoSyncing = false);
  }

  RosterItem? get _me {
    for (final e in _roster) {
      if (e.id == _myItemId) return e;
    }
    return null;
  }

  RosterItem? _byName(String name) {
    for (final e in _roster) {
      if (e.name == name) return e;
    }
    return null;
  }

  /// 지금 열려 있는 결과 팝업(없으면 null)과 그 번호.
  Route<dynamic>? _resultRoute;
  int _openResult = 0;
  int _resultSeq = 0;

  /// 결과 팝업. 앱이 백그라운드에 있는 동안 결과가 여러 번 바뀌면 팝업이 겹치므로,
  /// 이미 열려 있는 결과 팝업은 닫고 최신 결과 하나만 보여 준다.
  Future<void> _showResult(SessionResult r) async {
    // 위에 다른 창이 떠 있어도 결과 팝업만 정확히 닫는다.
    final old = _resultRoute;
    if (old != null && old.isActive && mounted) {
      Navigator.of(context).removeRoute(old);
    }
    final id = ++_resultSeq;
    _openResult = id;
    // showDialog 대신 DialogRoute 를 직접 만들어, 화면이 그려지기 전(백그라운드)에도
    // 이 팝업을 바로 기억한다. 그래야 다음 결과가 오면 정확히 이것을 닫을 수 있다.
    // 명단 갱신보다 결과가 먼저 올 수 있으므로, 면제권 보유 수는 결과에 실린 값을 쓴다.
    final found = _byName(r.winnerName);
    final winner = found == null
        ? null
        : (RosterItem.fromJson(found.toJson())
            ..exemptions = r.exemptionIssued
                ? (r.exemptions > found.exemptions
                      ? r.exemptions
                      : found.exemptions)
                : found.exemptions);
    final route = DialogRoute<void>(
      context: context,
      builder: (_) => WinnerDialog(
        // 내 이름 기준. 호스트 화면과 같은 규칙.
        isMe: winnerIsMe(_me?.name, r.winnerName),
        outcome: RoundOutcome(
          winnerName: r.winnerName,
          winner: winner,
          streak: r.streak,
          exemptionIssued: r.exemptionIssued,
        ),
      ),
    );
    _resultRoute = route;
    await Navigator.of(context).push(route);
    if (_openResult == id) {
      _openResult = 0;
      _resultRoute = null;
    }
  }

  Future<void> _act(Future<void> Function() action) async {
    try {
      await action();
    } on FirebaseException catch (e) {
      _toast(
        e.code == 'permission-denied' ? '바꿀 수 없습니다' : '실패했습니다 (${e.code})',
      );
    } catch (e) {
      _toast('실패했습니다: $e');
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _leave() async {
    final uid = _uid;
    if (uid != null && !_missing) {
      try {
        await _repo.leave(code, uid: uid, itemId: _myItemId);
      } catch (_) {
        // 이미 끝난 세션이거나 오프라인이어도 이 기기에서는 나간다.
      }
    }
    await SessionInfo.set(null);
    // 화면은 명단 화면으로 바뀌므로 앱 전체 메신저로 "다시 참가"를 띄운다.
    InviteHandler.messengerKey.currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('세션 $code에서 나왔어요'),
          duration: const Duration(seconds: 6),
          action: SnackBarAction(
            label: '다시 참가',
            onPressed: () => _rejoinFromSnack(code),
          ),
        ),
      );
  }

  static Future<void> _rejoinFromSnack(String code) async {
    try {
      await enterSession(code);
    } catch (e) {
      InviteHandler.messengerKey.currentState?.showSnackBar(
        SnackBar(
          content: Text(e is SessionError ? e.message : '다시 참가하지 못했어요: $e'),
        ),
      );
    }
  }

  Future<void> _confirmLeave() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('세션에서 나갈까요?'),
        content: const Text('내 이름 연결이 풀립니다. 기록은 호스트 명단에 남습니다.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('나가기'),
          ),
        ],
      ),
    );
    if (ok == true) await _leave();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text('구슬항아리 · $code'),
        actions: [
          StreamBuilder<User?>(
            stream: Auth.changes,
            builder: (context, _) => IconButton(
              tooltip: '계정: ${Auth.label}',
              icon: Icon(
                Auth.isGoogleLinked
                    ? Icons.verified_user
                    : Icons.person_outline,
              ),
              onPressed: _accountMenu,
            ),
          ),
          IconButton(
            tooltip: '나가기',
            icon: const Icon(Icons.logout),
            onPressed: _confirmLeave,
          ),
          // 세션에서 나가지 않고도 앱 정보·업데이트를 볼 수 있게 한다.
          PopupMenuButton<String>(
            tooltip: '더보기',
            icon: const Icon(Icons.more_vert),
            onSelected: (v) {
              if (v == 'info') AppInfoSheet.show(context);
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'info',
                child: ListTile(
                  leading: Icon(Icons.info_outline),
                  title: Text('앱 정보 · 업데이트'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ],
          ),
        ],
      ),
      body: _body(theme),
    );
  }

  Widget _body(ThemeData theme) {
    if (_error != null) {
      return _message(theme, _error!, action: ('나가기', _leave));
    }
    if (!_sessionLoaded || !_memberLoaded) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_missing) {
      return _message(theme, '없는 세션입니다.', action: ('나가기', _leave));
    }
    if (!_memberExists) {
      return _message(theme, '세션에서 빠졌습니다.', action: ('나가기', _leave));
    }
    if (_myItemId == null) return _pickName(theme);

    final me = _me;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (_closed)
          Card(
            color: theme.colorScheme.errorContainer,
            child: ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('호스트가 세션을 끝냈습니다'),
              trailing: TextButton(onPressed: _leave, child: const Text('나가기')),
            ),
          ),
        if (me == null)
          const Card(child: ListTile(title: Text('내 이름이 명단에서 지워졌습니다')))
        else
          _myCard(theme, me),
        const SizedBox(height: 12),
        // 게임이 도는 동안은 진행 상황(레인 경주), 끝나면 최근 결과.
        if (_live.running && !_closed)
          LiveCard(
            live: _live,
            slowFeed: _useFs,
            roster: _roster,
            myName: me?.name,
            stale: _liveStale,
          )
        else
          _resultCard(theme),
        const SizedBox(height: 12),
        Text('명단', style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        for (final e in _roster) _rosterRow(theme, e),
      ],
    );
  }

  Widget _message(
    ThemeData theme,
    String text, {
    (String, VoidCallback)? action,
  }) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            text,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium,
          ),
          if (action != null) ...[
            const SizedBox(height: 16),
            FilledButton(onPressed: action.$2, child: Text(action.$1)),
          ],
        ],
      ),
    ),
  );

  Widget _pickName(ThemeData theme) {
    final free = _roster.where((e) => e.memberUid == null).toList();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('명단에서 내 이름을 고르세요', style: theme.textTheme.titleLarge),
        const SizedBox(height: 4),
        Text(
          '고른 이름의 결과와 기록을 볼 수 있고, 참가 여부와 면제권을 직접 바꿀 수 있습니다.',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 12),
        if (free.isEmpty) const Text('고를 수 있는 이름이 없습니다. 호스트에게 명단 추가를 부탁하세요.'),
        for (final e in free)
          Card(
            child: ListTile(
              title: Text(e.name),
              subtitle: Text('당첨 ${e.wins}/${e.played}'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _act(
                () => _repo.claim(
                  code,
                  uid: _uid!,
                  itemId: e.id,
                  photoUrl: Auth.photoUrl,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _myCard(ThemeData theme, RosterItem me) {
    final locked = _closed;
    return Card(
      color: theme.colorScheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                MarbleAvatar(name: me.name, photoUrl: me.avatarUrl, size: 44),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    me.name,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                Text(me.exempt ? '면제 중' : (me.enabled ? '참가' : '불참')),
                Switch(
                  value: me.enabled && !me.exempt,
                  onChanged: locked || me.exempt
                      ? null
                      : (v) => _act(() => _repo.setMyEnabled(code, me.id, v)),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                Text('🔥 연속 ${me.streak}'),
                Text('당첨 ${me.wins}/${me.played}'),
                Text('🎟️ 면제권 ${me.exemptions}'),
              ],
            ),
            if (me.exempt || (me.exemptions > 0 && me.enabled)) ...[
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: me.exempt
                    ? OutlinedButton.icon(
                        onPressed: locked
                            ? null
                            : () => _act(
                                () => _repo.setMyExempt(code, me.id, false),
                              ),
                        icon: const Icon(Icons.undo),
                        label: const Text('면제 취소'),
                      )
                    : FilledButton.icon(
                        onPressed: locked
                            ? null
                            : () => _act(
                                () => _repo.setMyExempt(code, me.id, true),
                              ),
                        icon: const Icon(Icons.shield),
                        label: const Text('면제권 사용 (다음 판 제외)'),
                      ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _resultCard(ThemeData theme) {
    final r = _lastResult;
    return Card(
      child: ListTile(
        leading: const Text('🎯', style: TextStyle(fontSize: 28)),
        title: Text(r == null ? '아직 결과가 없습니다' : '최근 당첨: ${r.winnerName}'),
        subtitle: r == null
            ? const Text('호스트가 게임을 돌리면 여기에 결과가 뜹니다')
            : Text(
                [
                  '🔥 ${r.streak}연속',
                  if (r.exemptionIssued) '🎟️ 면제권 발급',
                ].join(' · '),
              ),
        onTap: r == null ? null : () => _showResult(r),
      ),
    );
  }

  Widget _rosterRow(ThemeData theme, RosterItem e) {
    final dim = e.participating ? null : theme.disabledColor;
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Opacity(
        opacity: e.participating ? 1 : 0.4,
        child: MarbleAvatar(name: e.name, photoUrl: e.avatarUrl, size: 30),
      ),
      title: Text(
        e.id == _myItemId ? '${e.name} (나)' : e.name,
        style: TextStyle(
          color: dim,
          fontWeight: e.id == _myItemId ? FontWeight.bold : null,
        ),
      ),
      trailing: Text(
        [
          if (e.exempt) '면제 중',
          if (e.streak > 0) '🔥${e.streak}',
          '${e.wins}/${e.played}',
          if (e.exemptions > 0) '🎟️${e.exemptions}',
        ].join('  '),
        style: theme.textTheme.bodySmall,
      ),
    );
  }

  Future<void> _accountMenu() async {
    if (Auth.isGoogleLinked) {
      // 세션 중에 사용자가 바뀌면 참가 권한을 잃으므로, 로그아웃은 나간 뒤에 한다.
      _toast('계정: ${Auth.label} · 로그아웃은 세션에서 나간 뒤 세션 메뉴에서 할 수 있습니다');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('구글 계정 연결'),
        content: const Text(
          '익명 계정은 앱을 지우면 기록 연결이 끊깁니다.\n구글 계정을 연결하면 다른 기기에서도 이어서 볼 수 있습니다.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('나중에'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('연결'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _act(() async {
      final r = await Auth.linkGoogle();
      if (r == GoogleLinkResult.linked) _toast('구글 계정을 연결했습니다');
      if (r == GoogleLinkResult.switched) {
        _toast('이미 쓰던 구글 계정으로 전환했습니다. 다시 참가해 주세요.');
      }
    });
  }
}
