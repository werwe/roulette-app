import 'dart:async';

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
  };

  /// 레인 순서: 앞선 사람이 위, 꼴찌가 아래.
  /// 진행률이 같으면 남은 구슬이 많은 쪽을 더 뒤로(꼴찌 위험이 크다), 그다음 이름순.
  List<String> get lanes {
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
/// - 빠른 쪽(Realtime Database): 0.25초에 1번까지. 새 앱과 웹이 이걸 본다.
/// - 느린 쪽(Firestore 세션 문서): 1초에 1번까지. 예전 앱이 보던 곳이라 당분간 같이 쓴다.
class LiveChannels {
  LiveChannels({
    required Future<void> Function(Map<String, dynamic> live) fast,
    required Future<void> Function(Map<String, dynamic> live) slow,
  }) : _fast = LiveReporter(
         fast,
         minInterval: const Duration(milliseconds: 250),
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
