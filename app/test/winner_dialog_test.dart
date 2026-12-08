import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:marble_roulette_app/roster.dart';
import 'package:marble_roulette_app/widgets.dart';

void main() {
  Future<void> pump(WidgetTester t, {bool? isMe, bool issued = false}) =>
      t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WinnerDialog(
              isMe: isMe,
              outcome: RoundOutcome(
                winnerName: 'j',
                winner: RosterItem(id: '1', name: 'j', count: 1),
                streak: issued ? 0 : 2,
                exemptionIssued: issued,
              ),
            ),
          ),
        ),
      );

  testWidgets('호스트: 당첨 + 폭죽', (t) async {
    await pump(t);
    expect(find.text('당첨'), findsOneWidget);
    expect(find.byType(Fireworks), findsOneWidget);
    await t.pump(const Duration(seconds: 4)); // 폭죽이 끝나도 오류 없음
  });

  testWidgets('참가자 본인 당첨: 내가 당첨 + 폭죽', (t) async {
    await pump(t, isMe: true, issued: true);
    expect(find.text('내가 당첨'), findsOneWidget);
    expect(find.text('3연속 이시네요, 면제권을 넣어드렸어요'), findsOneWidget);
    expect(find.byType(Fireworks), findsOneWidget);
    await t.pump(const Duration(seconds: 4));
  });

  testWidgets('다른 사람 당첨: 이번 당첨, 폭죽 없음', (t) async {
    await pump(t, isMe: false, issued: true);
    expect(find.text('이번 당첨'), findsOneWidget);
    expect(find.text('3연속이라 면제권을 받았어요'), findsOneWidget);
    expect(find.byType(Fireworks), findsNothing);
  });

  test('팝업 규칙: 내 이름 기준, 없으면 축하', () {
    expect(winnerIsMe('app03', 'app03'), isTrue);
    expect(winnerIsMe('app03', 'j'), isFalse);
    expect(winnerIsMe(null, 'j'), isNull);
  });
}
