import 'package:flutter_test/flutter_test.dart';
import 'package:marble_roulette_app/live.dart';
import 'package:marble_roulette_app/live_card.dart';
import 'package:marble_roulette_app/roster.dart';
import 'package:material_ui/material_ui.dart';

LiveProgress live(
  Map<String, int> left,
  Map<String, num> pos, {
  int total = 8,
}) => LiveProgress.fromJson({
  'running': true,
  'total': total,
  'left': left,
  'pos': pos,
});

final roster = [
  RosterItem(id: '1', name: 'j', count: 3),
  RosterItem(id: '2', name: 'werwe', count: 3),
  RosterItem(id: '3', name: 'app03', count: 2),
];

Widget card(LiveProgress l, {bool stale = false}) => MaterialApp(
  home: Scaffold(
    body: SingleChildScrollView(
      child: LiveCard(live: l, roster: roster, myName: 'werwe', stale: stale),
    ),
  ),
);

void main() {
  testWidgets('다 들어간 사람은 줄을 남기고 1등, 2등', (t) async {
    LiveProgress at(
      Map<String, int> left,
      Map<String, num> pos,
      List<String> done,
    ) => LiveProgress.fromJson({
      'running': true,
      'total': 8,
      'left': left,
      'pos': pos,
      'done': done,
    });
    await t.pumpWidget(
      card(
        at(
          {'j': 1, 'werwe': 2, 'app03': 2},
          {'j': 90, 'werwe': 50, 'app03': 30},
          [],
        ),
      ),
    );
    await t.pumpWidget(
      card(at({'werwe': 2, 'app03': 2}, {'werwe': 55, 'app03': 35}, ['j'])),
    );
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('🏁 1등'), findsOneWidget);
    expect(find.text('✅ 탈출!'), findsNothing);
    await t.pumpWidget(card(at({'app03': 2}, {'app03': 40}, ['j', 'werwe'])));
    await t.pump(const Duration(seconds: 2));
    expect(find.text('🏁 1등'), findsOneWidget);
    expect(find.text('🏁 2등'), findsOneWidget);
    expect(find.text('j'), findsOneWidget); // 줄이 그대로 남아 있다
    expect(find.text('🏁 내 구슬 모두 통과 · 2등! 꼴찌 걱정 끝'), findsOneWidget);
  });

  testWidgets('확대 단계면 확대 구간을 알려 준다', (t) async {
    LiveProgress at(num? view) => LiveProgress.fromJson({
      'running': true,
      'total': 4,
      'left': {'j': 1, 'werwe': 1},
      'pos': {'j': 60, 'werwe': 20},
      'view': view,
    });
    await t.pumpWidget(card(at(null)));
    expect(find.textContaining('확대'), findsNothing);
    await t.pumpWidget(card(at(87.5)));
    expect(find.text('🔍 마지막 구간 확대 · 87.5~100%'), findsOneWidget);
    await t.pumpWidget(card(at(50)));
    expect(find.text('🔍 마지막 구간 확대 · 50~100%'), findsOneWidget);
    await t.pump(const Duration(seconds: 2));
  });

  testWidgets('남은 구슬 하나하나를 레인에 작은 구슬로', (t) async {
    final l = LiveProgress.fromJson({
      'running': true,
      'total': 23,
      'left': {'j': 20, 'werwe': 3},
      'pos': {'j': 10, 'werwe': 40},
      'dots': {
        'j': [for (var i = 0; i < 20; i++) 10 + i * 4],
        'werwe': [40, 55, 90],
      },
    });
    await t.pumpWidget(card(l));
    bool isDot(Widget w) =>
        w is Container &&
        w.decoration is BoxDecoration &&
        (w.decoration as BoxDecoration).shape == BoxShape.circle &&
        w.constraints?.maxWidth == 9;
    expect(find.byWidgetPredicate(isDot), findsNWidgets(23));
    await t.pump(const Duration(seconds: 2));
  });

  testWidgets('결승에 들어간 작은 구슬은 결승선까지 간 뒤 사라진다', (t) async {
    LiveProgress at(List<num> a) => LiveProgress.fromJson({
      'running': true,
      'total': 3,
      'left': {'a': a.where((v) => v < 100).length, 'b': 1},
      'pos': {'a': 40, 'b': 20},
      'dots': {
        'a': a,
        'b': [20],
      },
    });
    double fade(int i) => t
        .widget<AnimatedOpacity>(
          find
              .ancestor(
                of: find.byWidgetPredicate(
                  (w) => w is Container && w.constraints?.maxWidth == 9,
                ),
                matching: find.byType(AnimatedOpacity),
              )
              .at(i),
        )
        .opacity;
    await t.pumpWidget(card(at([40, 90])));
    expect(fade(1), 1);
    await t.pumpWidget(card(at([40, 100])));
    expect(fade(1), 0); // 들어간 구슬은 사라지는 중
    expect(fade(0), 1);
    await t.pump(const Duration(seconds: 2));
    // 사라지는 자리는 레인 줄의 끝(깃발 바로 앞)
    final dot = find.byWidgetPredicate(
      (w) => w is Container && w.constraints?.maxWidth == 9,
    );
    final flag = find.text('🏁').first;
    expect(t.getCenter(dot.at(1)).dx, closeTo(t.getRect(flag).right - 18, 1));
  });

  testWidgets('진행 중: 남은 구슬, 지금 꼴찌, 내 구슬', (t) async {
    await t.pumpWidget(
      card(
        live(
          {'j': 2, 'werwe': 1, 'app03': 2},
          {'j': 70, 'werwe': 50, 'app03': 30},
        ),
      ),
    );
    expect(find.text('진행 중'), findsOneWidget);
    expect(find.text('남은 구슬 5 / 8'), findsOneWidget);
    expect(find.text('지금 꼴찌 🔥'), findsOneWidget);
    expect(find.text('내 구슬: 1개 남음'), findsOneWidget);
    await t.pump(const Duration(seconds: 2));
  });

  testWidgets('구슬이 들어오면 +1 통과, 다 들어오면 탈출, 두 명이면 막판 접전', (t) async {
    await t.pumpWidget(
      card(
        live(
          {'j': 2, 'werwe': 1, 'app03': 2},
          {'j': 70, 'werwe': 50, 'app03': 30},
        ),
      ),
    );
    await t.pumpWidget(
      card(live({'j': 1, 'app03': 2}, {'j': 72, 'app03': 70})),
    );
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('+1 통과'), findsOneWidget);
    expect(find.text('✅ 탈출!'), findsOneWidget);
    expect(find.textContaining('막판 접전!'), findsOneWidget);
    expect(find.text('✅ 내 구슬 모두 통과, 꼴찌 걱정 끝!'), findsOneWidget);
    await t.pump(const Duration(seconds: 2));
    expect(find.text('✅ 탈출!'), findsNothing);
    await t.pumpWidget(const SizedBox()); // 맥박 애니메이션 정리
  });

  testWidgets('소식이 끊기면 안내', (t) async {
    await t.pumpWidget(card(live({'j': 1}, {'j': 10}), stale: true));
    expect(find.text('진행 상황을 받지 못하고 있어요'), findsOneWidget);
  });
}
