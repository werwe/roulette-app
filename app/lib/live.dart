import 'dart:async';
import 'dart:math';

/// 게임 진행 상황(세션 문서의 live). 호스트가 쓰고 참가자 화면이 레인 경주로 보여 준다.
///
/// ```
/// sessions/{code}.live = {
///   running, total, remaining,
///   left: {이름: 남은 구슬 수},   // 남은 구슬이 있는 사람만
///   pos:  {이름: 0~100},          // 그 사람의 가장 뒤처진 구슬 진행률
///   dots: {이름: [0~100, ...]},    // 그 사람의 남은 구슬 하나하나(작은 점), 오름차순
///   done: [이름, ...],             // 구슬이 다 들어간 사람, 들어간 순서(1등, 2등 …)
///   view: 0 | 50 | 75 | 87.5,      // 확대 단계: 레인이 보여 주는 구간의 시작(%). 위치는 이미 그 구간 기준
///   at: 호스트가 읽은 시각(ms),     // 참가 화면이 보고 사이를 고르게 이어 그릴 때 쓴다(예전 호스트는 없음)
///   roundStartedAt, updatedAt
/// }
/// ```
class LiveProgress {
  const LiveProgress({
    required this.running,
    required this.total,
    required this.left,
    required this.pos,
    this.dots = const {},
    this.view = 0,
    this.finished = const [],
    this.at = 0,
    this.order,
  });

  final bool running;
  final int total;
  final Map<String, int> left;
  final Map<String, double> pos;

  /// 사람별 남은 구슬 하나하나의 진행률(오름차순). 예전 호스트는 보내지 않아 비어 있을 수 있다.
  final Map<String, List<double>> dots;

  /// 확대 단계: 레인이 보여 주는 진행 구간의 시작(0, 50, 75, 87.5). 0 이면 전체.
  final double view;

  /// 구슬이 다 들어간 사람, 들어간 순서. 레인에서 빼지 않고 맨 위에 결승선 위치로 둔다.
  final List<String> finished;

  /// 호스트가 이 값을 읽은 시각(ms, 호스트 시계). 없으면 0.
  final int at;

  /// 화면에 그릴 레인 순서(LiveSmoother 가 순위가 잠깐 뒤바뀌는 것을 걸러서 정한다). 없으면 [lanes] 규칙.
  final List<String>? order;

  /// 위치만 바꾼 사본(참가 화면이 프레임마다 이어 그릴 때).
  LiveProgress withMotion({
    required Map<String, double> pos,
    required Map<String, List<double>> dots,
    List<String>? order,
  }) => LiveProgress(
    running: running,
    total: total,
    left: left,
    pos: pos,
    dots: dots,
    view: view,
    finished: finished,
    at: at,
    order: order,
  );

  /// 구슬이 다 들어간 사람의 순위(1부터). 아니면 null.
  int? rankOf(String name) {
    final i = finished.indexOf(name);
    return i < 0 ? null : i + 1;
  }

  static const idle = LiveProgress(running: false, total: 0, left: {}, pos: {});

  int get remaining => left.values.fold(0, (a, b) => a + b);

  /// 0~1: 들어온 구슬 비율.
  double get done => total == 0 ? 0 : (total - remaining) / total;

  static LiveProgress fromJson(Object? raw) {
    if (raw is! Map) return idle;
    Map<String, int> ints(Object? m) => m is Map
        ? {
            for (final e in m.entries)
              if (e.value is num) '${e.key}': (e.value as num).toInt(),
          }
        : <String, int>{};
    final left = ints(raw['left'])..removeWhere((_, v) => v <= 0);
    final rawPos = raw['pos'];
    final pos = <String, double>{
      if (rawPos is Map)
        for (final e in rawPos.entries)
          if (e.value is num) '${e.key}': (e.value as num).toDouble(),
    };
    final finished = [
      if (raw['done'] case final List list)
        for (final n in list.whereType<String>().toSet())
          if (!left.containsKey(n)) n,
    ];
    final rawDots = raw['dots'];
    final dots = <String, List<double>>{};
    if (rawDots is Map) {
      for (final n in [...left.keys, ...finished]) {
        final list = rawDots[n];
        if (list is! List) continue;
        dots[n] = [
          for (final v in list)
            if (v is num) _clamp100(v.toDouble()),
        ]..sort();
      }
    }
    return LiveProgress(
      running: raw['running'] == true,
      total: (raw['total'] as num?)?.toInt() ?? 0,
      left: left,
      pos: {for (final n in left.keys) n: _clamp100(pos[n])},
      dots: dots,
      finished: finished,
      view: switch (raw['view']) {
        final num v when v.isFinite && v > 0 && v < 100 => v.toDouble(),
        _ => 0,
      },
      at: switch (raw['at']) {
        final num v when v.isFinite && v > 0 => v.toInt(),
        _ => 0,
      },
    );
  }

  /// 레인 직선(0~100) 밖이나 계산 안 되는 값(NaN, 무한대)이 와도 레인 안에 둔다.
  static double _clamp100(double? v) =>
      v == null || !v.isFinite ? 0 : v.clamp(0.0, 100.0);

  /// 게임에서 온 진행 보고({total, left, pos})를 서버에 쓸 값으로.
  Map<String, dynamic> toJson() => {
    'running': running,
    'total': total,
    'remaining': remaining,
    'left': left,
    'pos': pos,
    if (dots.isNotEmpty) 'dots': dots,
    if (view > 0) 'view': view,
    if (finished.isNotEmpty) 'done': finished,
    if (at > 0) 'at': at,
  };

  /// 레인 순서: 앞선 사람이 위, 꼴찌가 아래.
  /// 진행률이 같으면 남은 구슬이 많은 쪽을 더 뒤로(꼴찌 위험이 크다), 그다음 이름순.
  List<String> get lanes {
    final o = order;
    if (o != null && o.length == left.length && o.every(left.containsKey)) {
      return o;
    }
    return naturalOrder;
  }

  /// 진행률로 정한 순서(앞선 사람이 위).
  List<String> get naturalOrder {
    final names = left.keys.toList();
    names.sort((a, b) {
      final p = pos[b]!.compareTo(pos[a]!);
      if (p != 0) return p;
      final l = left[a]!.compareTo(left[b]!);
      return l != 0 ? l : a.compareTo(b);
    });
    return names;
  }

  /// 지금 꼴찌 후보(가장 뒤처진 구슬의 주인). 한 명도 없으면 null.
  String? get last => left.isEmpty ? null : lanes.last;

  /// 두 명만 남은 막판 접전.
  bool get showdown => left.length == 2;

  /// 막판 접전의 긴장도 0~1: 두 사람 진행률 차이가 작을수록 1에 가깝다.
  double get tension {
    if (!showdown) return 0;
    final l = lanes;
    final gap = (pos[l.first]! - pos[l.last]!).abs();
    return (1 - gap / 30).clamp(0.0, 1.0);
  }

  /// 보여 줄 레인. 사람이 많으면 시상대(1~[podium]등)는 늘 남기고,
  /// 아직 남은 사람 중 꼴찌 쪽 [keep]명과 나를 보여 준다. 나머지 수는 hidden.
  ({List<String> shown, int hidden}) visibleLanes({
    String? me,
    int max = 8,
    int keep = 6,
    int podium = 3,
  }) {
    final all = [...finished, ...lanes]; // 다 들어간 사람(순위순)이 맨 위
    if (all.length <= max) return (shown: all, hidden: 0);
    final top = finished.take(podium).toList();
    final ls = lanes;
    final tail = ls.sublist(ls.length > keep ? ls.length - keep : 0);
    final shown = [
      ...top,
      if (me != null &&
          all.contains(me) &&
          !top.contains(me) &&
          !tail.contains(me))
        me,
      ...tail,
    ];
    return (shown: shown, hidden: all.length - shown.length);
  }
}

/// 호스트: 진행 보고를 Firestore 에 쓰는 속도를 조절한다.
/// - 바뀌면 바로 쓰되 [minInterval] 에 1번 이하(묶인 마지막 값은 반드시 쓴다)
/// - 바뀐 게 없어도 5초마다 한 번 써서 참가자가 끊김을 알 수 있게 한다
class LiveReporter {
  LiveReporter(
    this._write, {
    this.minInterval = const Duration(seconds: 1),
    this.heartbeat = const Duration(seconds: 5),
  });

  final Future<void> Function(Map<String, dynamic> live) _write;
  final Duration minInterval;
  final Duration heartbeat;

  LiveProgress? _latest;
  Timer? _cooldown; // 쓰고 난 뒤 minInterval 동안은 바로 쓰지 않는다
  bool _dirty = false; // 쉬는 동안 새 값이 들어옴
  Timer? _beat; // 마지막으로 쓴 뒤 heartbeat 가 지나면 다시 쓴다

  bool get active => _latest != null;

  /// 판 시작 또는 진행 보고.
  void report(LiveProgress p) {
    _latest = p;
    if (_cooldown != null) {
      _dirty = true; // 쉬는 시간이 끝나면 최신 값을 쓴다
      return;
    }
    _flush();
  }

  void _flush() {
    final p = _latest;
    if (p == null) return;
    _dirty = false;
    _write(p.toJson()).catchError((Object _) {});
    _beat?.cancel();
    _beat = Timer(heartbeat, _flush);
    _cooldown?.cancel();
    _cooldown = Timer(minInterval, () {
      _cooldown = null;
      if (_dirty) _flush();
    });
  }

  /// 판이 끝났거나(결과 기록이 따로 running:false 를 쓸 때) 더 보고하지 않을 때.
  /// [write] 가 true 면 running:false 를 직접 쓴다(결과 없이 끝난 경우).
  void stop({bool write = false}) {
    _cooldown?.cancel();
    _cooldown = null;
    _dirty = false;
    _beat?.cancel();
    _beat = null;
    final wasActive = _latest != null;
    _latest = null;
    if (write && wasActive) {
      _write(LiveProgress.idle.toJson()).catchError((Object _) {});
    }
  }
}

/// 호스트: 진행 보고를 두 곳에 쓴다.
/// - 빠른 쪽(Realtime Database): 0.1초에 1번까지. 새 앱과 웹이 이걸 본다(사이는 LiveSmoother 가 이어 그린다).
/// - 느린 쪽(Firestore 세션 문서): 1초에 1번까지. 예전 앱이 보던 곳이라 당분간 같이 쓴다.
class LiveChannels {
  LiveChannels({
    required Future<void> Function(Map<String, dynamic> live) fast,
    required Future<void> Function(Map<String, dynamic> live) slow,
  }) : _fast = LiveReporter(
         fast,
         minInterval: const Duration(milliseconds: 100),
       ),
       _slow = LiveReporter(slow);

  final LiveReporter _fast;
  final LiveReporter _slow;

  void report(LiveProgress p) {
    _fast.report(p);
    _slow.report(p);
  }

  /// [write] 는 Firestore 쪽에만 해당한다(결과 기록이 running:false 를 같이 쓰는 경우가 있어서).
  /// 빠른 쪽에는 결과 기록이 없으므로 진행 중이었다면 늘 running:false 를 쓴다.
  void stop({bool write = false}) {
    _fast.stop(write: true);
    _slow.stop(write: write);
  }
}

/// 참가 화면: 0.1초마다 오는 진행 보고를 조금(0.15초) 늦춰 모아 두고, 그 사이를 프레임마다 이어 그린다.
/// 망이 들쭉날쭉해서 보고가 몰려 오거나 잠깐 끊겨도 구슬이 고른 속도로 움직인다.
/// 레인 순서는 바뀐 순서가 [orderHold] 이상 이어질 때만 바꾼다(접전에서 줄이 깜빡이지 않게).
class LiveSmoother {
  LiveSmoother({this.delay = 150, this.orderHold = 300});

  /// 처음 몇 번(보고 간격을 알기 전) 받은 보고보다 이만큼(ms) 늦게 그린다.
  /// 그 뒤로는 실제로 보고가 늦게 온 만큼([_need]) 스스로 맞춘다(0.1초 보고 → 150, 1초 보고 → 1100).
  final int delay;

  /// 레인 순서가 바뀐 채로 이만큼(ms) 이어져야 줄을 바꾼다.
  final int orderHold;

  final _buf = <LiveProgress>[]; // at 오름차순
  // 보고마다 "이 보고를 받기 직전까지 쓸 수 있던 마지막 호스트 시각보다 얼마나 늦었나"(받은 시각 - 직전 보고 at).
  // 그리는 시각을 이보다 늦추면 다음 보고가 오기 전에 멈추지 않는다. 두 기기 시계 차는 들어 있어도 상관없다.
  final _need = <int>[];
  int _first = 0; // 첫 보고의 받은 시각 - at
  double? _play; // 지금 그리는 호스트 시각. 프레임마다 흐른 시간만큼(0.75~1.25배) 나아간다: 멈추거나 튀지 않게.
  int? _lastNow;
  List<String>? _order;
  List<String>? _cand;
  int _candSince = 0;

  LiveProgress? get latest => _buf.isEmpty ? null : _buf.last;

  /// 새 보고. [now] 는 받은 시각(이 기기 시계, ms).
  void add(LiveProgress p, int now) {
    // 판이 새로 시작했거나 끝났으면 처음부터
    if (!p.running || (_buf.isNotEmpty && !_buf.last.running)) clear();
    final at = p.at > 0 ? p.at : now; // 예전 호스트: 받은 시각으로
    if (_buf.isNotEmpty && at <= _buf.last.at) {
      // 같은 값 다시 쓰기(5초 하트비트) 등: 시각은 그대로 두고 내용만 최신으로
      _buf[_buf.length - 1] = _stamp(p, _buf.last.at);
      return;
    }
    if (_buf.isEmpty) {
      _first = now - at;
    } else {
      _need.add(now - _buf.last.at);
      if (_need.length > 50) _need.removeAt(0);
    }
    _buf.add(_stamp(p, at));
    if (_buf.length > 30) _buf.removeAt(0);
  }

  /// 그리는 시각을 받은 시각보다 얼마나 늦출지(ms): 최근 보고 50번이 모두 제때 왔을 만큼 + 50ms.
  /// 멈칫하는 것보다 조금 늦는 게 덜 거슬린다.
  double get _lag {
    if (_need.length < 3) {
      return _need.fold<double>((_first + delay).toDouble(), (m, v) => max(m, v.toDouble()));
    }
    return _need.reduce(max) + 50.0;
  }

  static LiveProgress _stamp(LiveProgress p, int at) => LiveProgress(
    running: p.running,
    total: p.total,
    left: p.left,
    pos: p.pos,
    dots: p.dots,
    view: p.view,
    finished: p.finished,
    at: at,
  );

  void clear() {
    _buf.clear();
    _need.clear();
    _play = null;
    _lastNow = null;
    _order = _cand = null;
  }

  /// 그리는 호스트 시각을 [now] 까지 흘려 보낸다. 같은 [now] 로 다시 불러도 그대로.
  double _advance(int now) {
    final want = now - _lag;
    var play = _play;
    final last = _lastNow;
    if (play == null || last == null) {
      play = want;
    } else {
      final dt = max(0, now - last);
      // 목표보다 늦으면 조금 빨리, 앞서면 조금 천천히. 1초 어긋나면 최대(±25%).
      final rate = (1 + (want - play) / 1000).clamp(0.75, 1.25);
      play += dt * rate;
      if (want - play > 1500) play = want; // 화면을 오래 떠났다 돌아온 경우 등: 따라잡기
    }
    // 받은 보고 끝을 넘어가지는 않는다(보고가 오면 거기서 이어서 간다)
    play = min(play, _buf.last.at.toDouble());
    _play = play;
    _lastNow = now;
    return play;
  }

  /// [now](이 기기 시계, ms)에 그릴 모습. 보고가 없으면 null.
  LiveProgress? at(int now) {
    if (_buf.isEmpty) return null;
    final t = _advance(now);
    var a = _buf.first, b = _buf.first;
    var f = 0.0;
    if (t >= _buf.last.at) {
      a = b = _buf.last;
    } else if (t > _buf.first.at) {
      for (var i = 1; i < _buf.length; i++) {
        if (_buf[i].at > t) {
          a = _buf[i - 1];
          b = _buf[i];
          f = (t - a.at) / (b.at - a.at);
          break;
        }
      }
    }
    // 내용(남은 사람, 순위, 확대 단계)은 다음 보고(b) 기준, 위치만 a→b 사이를 잇는다.
    double lerp(double x, double y) => x + (y - x) * f;
    final view = a.view == b.view; // 확대 단계가 바뀌는 사이는 이어 그리지 않는다
    final pos = <String, double>{
      for (final e in b.pos.entries)
        e.key: view && a.pos[e.key] != null
            ? lerp(a.pos[e.key]!, e.value)
            : e.value,
    };
    final dots = <String, List<double>>{
      for (final e in b.dots.entries)
        e.key: switch (a.dots[e.key]) {
          final List<double> x when view && x.length == e.value.length => [
            for (var i = 0; i < x.length; i++) lerp(x[i], e.value[i]),
          ],
          _ => e.value,
        },
    };
    final moved = b.withMotion(pos: pos, dots: dots);
    return b.withMotion(pos: pos, dots: dots, order: _stableOrder(moved, now));
  }

  List<String> _stableOrder(LiveProgress p, int now) {
    final natural = p.naturalOrder;
    final cur = _order;
    if (cur == null ||
        cur.length != natural.length ||
        !natural.every(cur.contains)) {
      // 사람이 들어오거나 빠졌으면 바로
      _order = natural;
      _cand = null;
      return natural;
    }
    if (_same(cur, natural)) {
      _cand = null;
    } else if (_cand == null || !_same(_cand!, natural)) {
      _cand = natural;
      _candSince = now;
    } else if (now - _candSince >= orderHold) {
      _order = natural;
      _cand = null;
    }
    return _order!;
  }

  static bool _same(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
