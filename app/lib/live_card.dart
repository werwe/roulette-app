import 'dart:math';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import 'live.dart';
import 'roster.dart';
import 'widgets.dart';

/// 진행 상황 카드(4-2 레인 경주). 참가자 세션 화면에서 게임이 도는 동안 보여 준다.
///
/// - 레인: 사람마다 한 줄, 아바타가 그 사람의 가장 뒤처진 구슬 진행률만큼 간다
/// - 앞선 사람이 위, 꼴찌가 아래. 추월하면 줄이 미끄러지듯 바뀐다
/// - 구슬이 들어오면 줄이 반짝 + "+1 통과"(들어간 구슬은 결승선의 작은 구슬로 남는다)
/// - 다 들어오면 아바타가 결승선까지 가고 "🏁 1등", "🏁 2등" … 으로 줄을 남겨 맨 위에 쌓는다
///   (예전 호스트처럼 순위를 안 보내면 "✅ 탈출!" 후 빠진다)
/// - 두 명만 남으면 "막판 접전", 차이가 작을수록 빠르게 맥박
/// - 내가 꼴찌가 되면 카드가 살짝 흔들린다
class LiveCard extends StatefulWidget {
  const LiveCard({
    super.key,
    required this.live,
    required this.roster,
    this.myName,
    this.stale = false,
    this.slowFeed = false,
  });

  final LiveProgress live;
  final List<RosterItem> roster;
  final String? myName;

  /// 호스트에게서 한동안 소식이 없음(앱이 꺼졌거나 연결이 끊김).
  final bool stale;

  /// 1초 간격 소식(세션 문서의 live)을 보고 있음. 이어 그리려면 1초 넘게 늦춰야 한다.
  final bool slowFeed;

  @override
  State<LiveCard> createState() => _LiveCardState();
}

class _LiveCardState extends State<LiveCard> with TickerProviderStateMixin {
  static const _laneH = 54.0;
  static const _move = Duration(milliseconds: 300); // 줄 바꿈, 결승선 도착 같은 짧은 효과
  static const _dot = 9.0; // 레인 위 작은 구슬 지름

  static String _pct(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);
  static const _red = Color(0xFFFF5C7A);
  static const _green = Color(0xFF6BFFA8);

  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );
  late final _shake = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
  );

  /// 구슬이 막 들어온 사람: 이름 → (들어온 수, 효과 번호)
  final _passed = <String, (int, int)>{};

  /// 구슬이 다 들어와 빠지는 중인 사람: 이름 → 효과 번호
  final _escaped = <String, int>{};
  int _effect = 0;

  /// 위치는 0.1초마다 오는 보고 사이를 프레임마다 이어 그린다(내용·글자는 최신 보고 그대로).
  late LiveSmoother _smooth = _newSmoother();
  LiveSmoother _newSmoother() =>
      LiveSmoother(delay: widget.slowFeed ? 1100 : 150);
  late final Ticker _ticker;
  final int _base = DateTime.now().millisecondsSinceEpoch;
  int _now = 0; // 이 화면의 시계(ms): 프레임 시각 기준이라 테스트에서도 시간이 흐른다

  /// 이번 프레임에 그릴 모습(build 에서 정한다).
  late LiveProgress _cur = widget.live;

  @override
  void initState() {
    super.initState();
    _now = _base;
    _smooth.add(widget.live, _now);
    _ticker = createTicker((elapsed) {
      _now = _base + elapsed.inMilliseconds;
      if (mounted) setState(() {});
    })..start();
    _syncPulse();
  }

  /// 최신 보고에 이어 그린 위치와 흔들림을 거른 줄 순서를 입힌다.
  LiveProgress _frame() {
    final raw = widget.live;
    final s = _smooth.at(_now);
    if (s == null || !raw.running) return raw;
    return raw.withMotion(
      pos: {for (final n in raw.left.keys) n: s.pos[n] ?? raw.pos[n]!},
      dots: {
        for (final e in raw.dots.entries)
          e.key: switch (s.dots[e.key]) {
            final List<double> d when d.length == e.value.length => d,
            _ => e.value,
          },
      },
      order: s.order,
    );
  }

  @override
  void didUpdateWidget(LiveCard old) {
    super.didUpdateWidget(old);
    if (old.slowFeed != widget.slowFeed) {
      // 소식을 받는 곳이 바뀌면(시각 기준이 달라서) 처음부터
      _smooth = _newSmoother()..add(widget.live, _now);
    } else if (!identical(old.live, widget.live)) {
      _smooth.add(widget.live, _now);
    }
    final before = old.live, now = widget.live;
    final id = ++_effect;
    for (final name in before.left.keys) {
      final was = before.left[name]!;
      final left = now.left[name];
      if (left == null) {
        if (now.rankOf(name) == null) _escaped[name] = id;
      } else if (left < was) {
        _passed[name] = (was - left, id);
      }
    }
    if (now.last != before.last &&
        now.last != null &&
        now.last == widget.myName) {
      _shake.forward(from: 0);
    }
    _syncPulse();
    // 효과는 1.4초 보여 주고 지운다(그 사이 새 효과가 생긴 이름은 그대로 둔다).
    Future<void>.delayed(const Duration(milliseconds: 1400), () {
      if (!mounted) return;
      setState(() {
        _passed.removeWhere((_, v) => v.$2 == id);
        _escaped.removeWhere((_, v) => v == id);
      });
    });
  }

  void _syncPulse() {
    if (widget.live.showdown && !widget.stale) {
      // 차이가 작을수록 빠르게(1.1초 → 0.45초)
      final ms = (1100 - 650 * widget.live.tension).round();
      if (_pulse.duration?.inMilliseconds != ms || !_pulse.isAnimating) {
        _pulse.duration = Duration(milliseconds: ms);
        _pulse.repeat(reverse: true);
      }
    } else if (_pulse.isAnimating) {
      _pulse.stop();
      _pulse.value = 0;
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _pulse.dispose();
    _shake.dispose();
    super.dispose();
  }

  RosterItem? _item(String name) {
    for (final e in widget.roster) {
      if (e.name == name) return e;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final live = _cur = _frame();
    if (widget.stale) {
      return Card(
        child: ListTile(
          leading: const Icon(Icons.wifi_off_rounded),
          title: const Text('진행 상황을 받지 못하고 있어요'),
          subtitle: const Text('호스트 앱이 꺼졌거나 연결이 끊겼을 수 있어요'),
        ),
      );
    }

    final view = live.visibleLanes(me: widget.myName);
    final lanes = view.shown;
    final ghosts = _escaped.keys
        .where((name) => !live.left.containsKey(name))
        .toList();
    final rows = lanes.length + ghosts.length;

    final title = live.showdown
        ? '막판 접전!  ${live.lanes.first} vs ${live.lanes.last}'
        : '진행 중';

    return AnimatedBuilder(
      animation: Listenable.merge([_pulse, _shake]),
      builder: (context, child) {
        final glow = _pulse.value;
        final t = _shake.value;
        final dx = _shake.isAnimating ? sin(t * pi * 8) * 7 * (1 - t) : 0.0;
        return Transform.translate(
          offset: Offset(dx, 0),
          child: Container(
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: live.showdown
                    ? Color.lerp(_red.withValues(alpha: 0.35), _red, glow)!
                    : theme.colorScheme.outlineVariant,
                width: live.showdown ? 1.5 + glow : 1,
              ),
              boxShadow: live.showdown
                  ? [
                      BoxShadow(
                        color: _red.withValues(alpha: 0.35 * glow),
                        blurRadius: 18,
                      ),
                    ]
                  : null,
            ),
            child: child,
          ),
        );
      },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(
                  live.showdown ? '🔥' : '🎲',
                  style: const TextStyle(fontSize: 20),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: live.showdown ? _red : null,
                    ),
                  ),
                ),
                Text(
                  '남은 구슬 ${live.remaining} / ${live.total}',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
            const SizedBox(height: 10),
            TweenAnimationBuilder<double>(
              tween: Tween(end: live.done),
              duration: _move,
              builder: (_, v, _) => ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(value: v, minHeight: 6),
              ),
            ),
            if (live.view > 0)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  '🔍 마지막 구간 확대 · ${_pct(live.view)}~100%',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            const SizedBox(height: 12),
            AnimatedContainer(
              duration: const Duration(milliseconds: 400),
              height: rows * _laneH,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  for (var i = 0; i < lanes.length; i++)
                    AnimatedPositioned(
                      key: ValueKey('lane-${lanes[i]}'),
                      duration: _move,
                      curve: Curves.easeInOutCubic,
                      top: i * _laneH,
                      left: 0,
                      right: 0,
                      height: _laneH,
                      child: _lane(theme, lanes[i]),
                    ),
                  for (var g = 0; g < ghosts.length; g++)
                    Positioned(
                      key: ValueKey('ghost-${ghosts[g]}'),
                      top: (lanes.length + g) * _laneH,
                      left: 0,
                      right: 0,
                      height: _laneH,
                      child: _escapedLane(theme, ghosts[g]),
                    ),
                ],
              ),
            ),
            if (view.hidden > 0)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  '${view.hidden}명은 접어 두었어요',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            const SizedBox(height: 8),
            _mine(theme),
          ],
        ),
      ),
    );
  }

  Widget _lane(ThemeData theme, String name) {
    final live = _cur;
    final isMe = name == widget.myName;
    final rank = live.rankOf(name); // 구슬이 다 들어간 사람
    final isLast = rank == null && name == live.last && live.left.length > 1;
    final pos = rank != null ? 100.0 : live.pos[name] ?? 0;
    final passed = rank == null ? _passed[name] : null;
    final flashing = passed != null;
    final item = _item(name);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 350),
      margin: const EdgeInsets.symmetric(vertical: 3),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: flashing
            ? _green.withValues(alpha: 0.18)
            : rank != null
            ? _green.withValues(alpha: 0.08)
            : isLast
            ? _red.withValues(alpha: 0.10)
            : Colors.transparent,
        border: isMe
            ? Border.all(color: theme.colorScheme.primary, width: 1.4)
            : null,
      ),
      child: Row(
        children: [
          SizedBox(
            width: 72,
            // 글꼴이 커도 줄 높이를 넘지 않게 줄인다.
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 72),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: isMe ? FontWeight.w800 : FontWeight.w600,
                      ),
                    ),
                    Text(
                      rank != null
                          ? '🏁 $rank등'
                          : flashing
                          ? '+${passed.$1} 통과'
                          : isLast
                          ? '지금 꼴찌 🔥'
                          : '구슬 ${live.left[name]}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: rank != null || flashing
                            ? _green
                            : (isLast ? _red : null),
                        fontWeight: rank != null ? FontWeight.w800 : null,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, c) {
                const size = 28.0;
                final track = max(0.0, c.maxWidth - size - 18);
                return Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    Positioned(
                      left: size / 2,
                      right: 18,
                      child: Container(
                        height: 3,
                        decoration: BoxDecoration(
                          color: theme.colorScheme.outlineVariant,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    Positioned(
                      left: size / 2,
                      // 위치는 프레임마다 이어 그리므로 애니메이션 없이, 다 들어갈 때만 결승선까지 짧게.
                      child: AnimatedContainer(
                        duration: rank != null ? _move : Duration.zero,
                        curve: Curves.easeOut,
                        height: 3,
                        width: track * pos / 100,
                        decoration: BoxDecoration(
                          color: rank != null
                              ? _green
                              : isLast
                              ? _red
                              : theme.colorScheme.primary,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const Positioned(
                      right: 0,
                      child: Text('🏁', style: TextStyle(fontSize: 14)),
                    ),
                    // 남은 구슬 하나하나(작은 구슬). 가장 뒤처진 구슬 위에는 아바타가 올라간다.
                    for (final (i, p)
                        in (live.dots[name] ?? const <double>[]).indexed)
                      AnimatedPositioned(
                        key: ValueKey('dot$i'),
                        duration: p >= 100 ? _move : Duration.zero,
                        curve: Curves.easeOut,
                        // 들어간 구슬(100)은 레인 줄의 끝(깃발 앞)까지 간다.
                        left: p >= 100
                            ? c.maxWidth - 18 - _dot / 2
                            : track * p / 100 + (size - _dot) / 2,
                        // 결승에 들어간 구슬: 결승선까지 달려간 다음 서서히 사라진다.
                        child: AnimatedOpacity(
                          opacity: p >= 100 ? 0 : 1,
                          duration: _move * 3, // 결승선까지 간 다음 0.6초 동안 사라진다
                          curve: const Interval(1 / 3, 1),
                          child: Container(
                            width: _dot,
                            height: _dot,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: marbleColor(name),
                              border: Border.all(
                                color: Colors.black.withValues(alpha: 0.35),
                                width: 0.8,
                              ),
                            ),
                          ),
                        ),
                      ),
                    AnimatedPositioned(
                      duration: rank != null ? _move : Duration.zero,
                      curve: Curves.easeOut,
                      left: track * pos / 100,
                      child: MarbleAvatar(
                        name: name,
                        photoUrl: item?.avatarUrl,
                        size: size,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _escapedLane(ThemeData theme, String name) =>
      TweenAnimationBuilder<double>(
        tween: Tween(begin: 1, end: 0),
        duration: const Duration(milliseconds: 1400),
        builder: (_, v, child) => Opacity(
          opacity: v.clamp(0, 1),
          child: Transform.translate(
            offset: Offset((1 - v) * 40, 0),
            child: child,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              SizedBox(
                width: 72,
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge,
                ),
              ),
              Text(
                '✅ 탈출!',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: _green,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      );

  Widget _mine(ThemeData theme) {
    final me = widget.myName;
    if (me == null) return const SizedBox.shrink();
    final left = widget.live.left[me];
    final item = _item(me);
    final String text;
    if (left != null) {
      text = widget.live.last == me && widget.live.left.length > 1
          ? '내 구슬: $left개 남음 · 지금 꼴찌예요 😱'
          : '내 구슬: $left개 남음';
    } else if (widget.live.rankOf(me) case final rank?) {
      text = '🏁 내 구슬 모두 통과 · $rank등! 꼴찌 걱정 끝';
    } else if (item != null && item.participating) {
      text = '✅ 내 구슬 모두 통과, 꼴찌 걱정 끝!';
    } else {
      text = '이번 판은 불참이에요';
    }
    return Text(
      text,
      style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
    );
  }
}
