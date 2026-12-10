import 'dart:math';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marble_roulette_app/live.dart';

LiveProgress p(Map<String, int> left, Map<String, num> pos, {int total = 10}) =>
    LiveProgress.fromJson({
      'running': true,
      'total': total,
      'left': left,
      'pos': pos,
    });

void main() {
  group('LiveProgress', () {
    test('앞선 사람이 위, 꼴찌가 아래', () {
      final l = p(
        {'j': 2, 'werwe': 1, 'app03': 3},
        {'j': 80, 'werwe': 95, 'app03': 40},
      );
      expect(l.lanes, ['werwe', 'j', 'app03']);
      expect(l.last, 'app03');
      expect(l.remaining, 6);
      expect(l.done, closeTo(0.4, 1e-9));
    });

    test('진행률이 같으면 남은 구슬이 많은 쪽이 더 뒤', () {
      final l = p({'a': 1, 'b': 3}, {'a': 50, 'b': 50});
      expect(l.last, 'b');
    });

    test('막판 접전: 두 명, 차이가 작을수록 긴장도 높음', () {
      expect(p({'a': 1, 'b': 1}, {'a': 60, 'b': 58}).showdown, isTrue);
      expect(p({'a': 1, 'b': 1}, {'a': 60, 'b': 58}).tension, greaterThan(0.9));
      expect(p({'a': 1, 'b': 1}, {'a': 90, 'b': 40}).tension, 0);
      expect(
        p({'a': 1, 'b': 1, 'c': 1}, {'a': 1, 'b': 1, 'c': 1}).showdown,
        isFalse,
      );
    });

    test('남은 구슬이 없는 사람은 빼고, 진행률은 0~100', () {
      final l = LiveProgress.fromJson({
        'running': true,
        'total': 5,
        'left': {'a': 0, 'b': 2},
        'pos': {'a': 100, 'b': 140},
      });
      expect(l.left.keys, ['b']);
      expect(l.pos['b'], 100);
    });

    test('구슬 하나하나(dots)는 남은 사람만, 범위 안으로, 오름차순', () {
      final l = LiveProgress.fromJson({
        'running': true,
        'total': 6,
        'left': {'a': 3, 'b': 0},
        'pos': {'a': 10},
        'dots': {
          'a': [50, -3, 120],
          'b': [99],
        },
      });
      expect(l.dots, {
        'a': [0, 50, 100],
      });
      expect(l.toJson()['dots'], l.dots);
      expect(
        LiveProgress.fromJson({
          'left': {'a': 1},
        }).dots,
        isEmpty,
      );
    });

    test('다 들어간 사람의 구슬(결승선 100)도 받는다', () {
      final l = LiveProgress.fromJson({
        'left': {'a': 1},
        'pos': {'a': 40},
        'dots': {
          'a': [40, 100],
          'w': [100, 100],
          'x': [100],
        },
        'done': ['w'],
      });
      expect(l.dots, {
        'a': [40, 100],
        'w': [100, 100],
      });
    });

    test('구슬이 다 들어간 사람(done)은 순서대로 순위, 레인 맨 위', () {
      final l = LiveProgress.fromJson({
        'running': true,
        'total': 6,
        'left': {'c': 2, 'd': 1},
        'pos': {'c': 40, 'd': 70},
        'done': ['b', 'a', 'b', 'c', 3],
      });
      expect(l.finished, ['b', 'a']); // 중복, 아직 남은 사람, 이름 아닌 값은 뺀다
      expect(l.rankOf('b'), 1);
      expect(l.rankOf('a'), 2);
      expect(l.rankOf('c'), isNull);
      expect(l.visibleLanes().shown, ['b', 'a', 'd', 'c']);
      expect(l.last, 'c');
      expect(l.showdown, isTrue); // 접전은 아직 남은 사람만 센다
      expect(l.toJson()['done'], ['b', 'a']);
    });

    test('확대 단계(view)는 0~100 사이만, 없으면 0', () {
      LiveProgress v(Object? x) => LiveProgress.fromJson({
        'left': {'a': 1},
        'pos': {'a': 5},
        'view': x,
      });
      expect(v(75).view, 75);
      expect(v(87.5).view, 87.5);
      expect(v(null).view, 0);
      expect(v(-5).view, 0);
      expect(v(100).view, 0);
      expect(v('50').view, 0);
      expect(v(50).toJson()['view'], 50);
      expect(v(null).toJson().containsKey('view'), isFalse);
    });

    test('범위 밖이나 계산 안 되는 진행률도 레인(0~100) 안에 둔다', () {
      final l = LiveProgress.fromJson({
        'running': true,
        'total': 4,
        'left': {'a': 1, 'b': 1, 'c': 1, 'd': 1},
        'pos': {'a': -12.5, 'b': 180.0, 'c': double.nan, 'd': double.infinity},
      });
      expect(l.pos, {'a': 0, 'b': 100, 'c': 0, 'd': 0});
    });

    test('소수 진행률은 그대로 두어 막판 작은 차이도 순서와 위치에 남는다', () {
      final l = LiveProgress.fromJson({
        'running': true,
        'total': 6,
        'left': {'a': 1, 'b': 1},
        'pos': {'a': 77.1, 'b': 79.7},
      });
      expect(l.pos['a'], 77.1);
      expect(l.lanes, ['b', 'a']);
      expect(l.tension, closeTo(1 - 2.6 / 30, 1e-9));
    });

    test('사람이 많으면 꼴찌 쪽 6명 + 나', () {
      final left = {for (var i = 0; i < 10; i++) 'n$i': 1};
      final pos = {for (var i = 0; i < 10; i++) 'n$i': 100 - i * 5};
      final v = p(left, pos).visibleLanes(me: 'n0');
      expect(v.shown, ['n0', 'n4', 'n5', 'n6', 'n7', 'n8', 'n9']);
      expect(v.hidden, 3);
    });

    test('사람이 많아도 1~3등 줄은 접지 않는다', () {
      final left = {for (var i = 0; i < 8; i++) 'n$i': 1};
      final pos = {for (var i = 0; i < 8; i++) 'n$i': 90 - i * 5};
      final v = LiveProgress.fromJson({
        'left': left,
        'pos': pos,
        'done': ['w1', 'w2', 'w3', 'w4'],
      }).visibleLanes(me: 'w4');
      expect(v.shown, [
        'w1',
        'w2',
        'w3',
        'w4',
        'n2',
        'n3',
        'n4',
        'n5',
        'n6',
        'n7',
      ]);
      expect(v.hidden, 2);
    });

    test('live 가 없거나 이상하면 idle', () {
      expect(LiveProgress.fromJson(null).running, isFalse);
      expect(LiveProgress.fromJson({'running': false}).left, isEmpty);
    });
  });

  group('LiveReporter', () {
    test('1초에 1번 이하로 쓰고, 묶인 마지막 값은 반드시 쓴다', () {
      fakeAsync((async) {
        final writes = <Map<String, dynamic>>[];
        final r = LiveReporter((live) async => writes.add(live));
        r.report(p({'a': 3}, {'a': 10}));
        expect(writes, hasLength(1)); // 첫 보고는 바로
        r.report(p({'a': 2}, {'a': 20}));
        r.report(p({'a': 1}, {'a': 30}));
        expect(writes, hasLength(1));
        async.elapse(const Duration(seconds: 1));
        expect(writes, hasLength(2));
        expect(writes.last['left'], {'a': 1}); // 마지막 값
        r.stop();
      });
    });

    test('LiveChannels: 빠른 쪽은 0.1초, 느린 쪽은 1초. 끝나면 빠른 쪽은 늘 running:false', () {
      fakeAsync((async) {
        final fast = <Map<String, dynamic>>[], slow = <Map<String, dynamic>>[];
        final c = LiveChannels(
          fast: (l) async => fast.add(l),
          slow: (l) async => slow.add(l),
        );
        for (var i = 0; i < 20; i++) {
          c.report(p({'a': 1}, {'a': i * 5}));
          async.elapse(const Duration(milliseconds: 100));
        }
        expect(fast.length, 20);
        expect(slow.length, 3); // 0초, 1초, 2초
        c.stop(); // 결과 기록이 Firestore 에 running:false 를 쓰는 경우
        expect(fast.last['running'], isFalse);
        expect(slow.last['running'], isTrue);
      });
    });

    test('바뀐 게 없어도 5초마다 쓰고, stop(write) 하면 running:false', () {
      fakeAsync((async) {
        final writes = <Map<String, dynamic>>[];
        final r = LiveReporter((live) async => writes.add(live));
        r.report(p({'a': 3}, {'a': 10}));
        async.elapse(const Duration(seconds: 11));
        expect(writes.length, 3); // 0초, 5초, 10초
        r.stop(write: true);
        expect(writes.last['running'], isFalse);
        async.elapse(const Duration(seconds: 10));
        expect(writes.length, 4); // 멈춘 뒤에는 쓰지 않음
      });
    });

    test('보고한 적 없으면 stop(write) 해도 쓰지 않음', () {
      final writes = <Map<String, dynamic>>[];
      LiveReporter((live) async => writes.add(live)).stop(write: true);
      expect(writes, isEmpty);
    });
  });

  group('LiveSmoother', () {
    LiveProgress at(int t, Map<String, double> pos, {double view = 0}) =>
        LiveProgress.fromJson({
          'running': true,
          'total': pos.length,
          'left': {for (final n in pos.keys) n: 1},
          'pos': pos,
          'dots': {
            for (final e in pos.entries) e.key: [e.value],
          },
          'view': view,
          'at': t,
        });

    test('보고 사이를 이어 그린다(0.15초 늦게)', () {
      final s = LiveSmoother();
      s.add(at(1000, {'a': 0}), 1000);
      s.add(at(1100, {'a': 10}), 1100);
      expect(s.at(1200)!.pos['a'], closeTo(5, 1e-9)); // 1050 시점
      expect(s.at(1200)!.dots['a']![0], closeTo(5, 1e-9));
      expect(s.at(1250)!.pos['a'], 10); // 마지막 보고 시점
      expect(s.at(2000)!.pos['a'], 10); // 다음 보고가 없으면 멈춰 있다
    });

    test('보고가 몰려 와도 호스트 시각 기준으로 고르게, 멈췄다 튀지 않고', () {
      final s = LiveSmoother();
      s.add(at(1000, {'a': 0}), 1050);
      var last = s.at(1050)!.pos['a']!;
      for (var now = 1066; now < 2400; now += 16) {
        if (now >= 1400 && s.latest!.at == 1000) {
          // 늦게, 몰려서
          s.add(at(1100, {'a': 10}), now);
          s.add(at(1200, {'a': 20}), now);
          s.add(at(1300, {'a': 30}), now);
        }
        final v = s.at(now)!.pos['a']!;
        expect(v, greaterThanOrEqualTo(last), reason: 'now=$now');
        expect(v - last, lessThan(0.1 * 16 * 1.3), reason: 'now=$now'); // 1.25배 넘게 튀지 않는다
        last = v;
      }
      expect(last, 30); // 결국 따라잡는다
    });

    test('예전 호스트(at 없음, 1초 간격)는 받은 시각으로, 1.1초 늦춰 끊김 없이', () {
      final s = LiveSmoother(delay: 1100);
      final old = LiveProgress.fromJson({
        'running': true,
        'left': {'a': 1},
        'pos': {'a': 0},
      });
      LiveProgress p(double v) => LiveProgress.fromJson({
        'running': true,
        'left': {'a': 1},
        'pos': {'a': v},
      });
      // 받는 대로 넣고 그 사이사이 그려 본다: 뒤로 가거나 한 번에 튀지 않아야 한다.
      s.add(old, 1000);
      var last = s.at(1000)!.pos['a']!;
      for (var t = 1000; t <= 4500; t += 16) {
        if (t % 1000 < 16 && t > 1000) s.add(p((t ~/ 1000 - 1) * 50.0), t);
        final v = s.at(t)!.pos['a']!;
        expect(v, greaterThanOrEqualTo(last));
        expect(v - last, lessThan(2), reason: 't=$t');
        last = v;
      }
    });

    test('확대 단계가 바뀌는 사이는 잇지 않는다', () {
      final s = LiveSmoother();
      s.add(at(1000, {'a': 90}), 1000);
      s.add(at(1100, {'a': 10}, view: 50), 1100);
      expect(s.at(1200)!.pos['a'], 10);
      expect(s.at(1200)!.view, 50);
    });

    test('순위가 잠깐 뒤바뀌면 줄은 그대로, 0.3초 이어지면 바꾼다', () {
      final s = LiveSmoother(delay: 0);
      s.add(at(1000, {'a': 50, 'b': 40}), 1000);
      expect(s.at(1000)!.lanes, ['a', 'b']);
      s.add(at(1100, {'a': 50, 'b': 60}), 1100);
      expect(s.at(1100)!.lanes, ['a', 'b']); // 막 뒤집힘
      s.add(at(1200, {'a': 50, 'b': 40}), 1200);
      expect(s.at(1200)!.lanes, ['a', 'b']);
      s.add(at(1300, {'a': 50, 'b': 60}), 1300);
      expect(s.at(1300)!.lanes, ['a', 'b']);
      expect(s.at(1500)!.lanes, ['a', 'b']);
      expect(s.at(1600)!.lanes, ['b', 'a']); // 0.3초 이어짐
    });

    test('망 지연이 들쭉날쭉하고 보고가 가끔 빠져도 멈추거나 튀지 않는다', () {
      // 호스트: 0.1초마다(타이머 흔들림 0~15ms, 10번에 1번 빠짐) 일정한 속도로 나아가는 구슬.
      // 망: 80ms + 0~250ms 들쭉날쭉, 순서는 지킨다(한 연결). 참가 화면: 16ms마다 그린다.
      final rnd = Random(7);
      const speed = 0.007; // ms 당(12초에 84, 100 에 닿지 않게)
      final arrivals = <(int, LiveProgress)>[];
      var prevArr = 0;
      for (var k = 0; k < 120; k++) {
        if (k > 3 && rnd.nextInt(10) == 0) continue;
        final t = 1000 + k * 100 + rnd.nextInt(16);
        var lat = 80 + (rnd.nextDouble() * rnd.nextDouble() * 250).round();
        final arr = max(prevArr, t + lat);
        prevArr = arr;
        arrivals.add((arr, at(t, {'a': (t - 1000) * speed})));
      }
      final s = LiveSmoother();
      var i = 0;
      double? last;
      var stalls = 0, jumps = 0;
      for (var now = 1000; now < 13000; now += 16) {
        while (i < arrivals.length && arrivals[i].$1 <= now) {
          s.add(arrivals[i].$2, arrivals[i].$1);
          i++;
        }
        final v = s.at(now)?.pos['a'];
        if (v == null) continue;
        if (last != null && now > 5000) {
          // 처음 몇 초는 늦출 시간을 재는 중
          final step = v - last;
          if (step < speed * 16 * 0.6) stalls++; // 0.75배보다 느리면 멈춘 것
          if (step > speed * 16 * 1.4) jumps++; // 1.25배보다 빠르면 튄 것
        }
        last = v;
      }
      expect((stalls, jumps), (0, 0));
    });

    test('판이 끝나면 비우고, 새 판은 처음부터', () {
      final s = LiveSmoother();
      s.add(at(1000, {'a': 50}), 1000);
      s.add(LiveProgress.idle, 1100);
      expect(s.at(1200)!.running, isFalse);
      s.add(at(5000, {'a': 0}), 5000);
      expect(s.at(5200)!.pos['a'], 0);
    });
  });
}
