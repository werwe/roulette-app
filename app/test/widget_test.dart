import 'package:flutter_test/flutter_test.dart';
import 'package:marble_roulette_app/roster.dart';

RosterItem item(String name, {int count = 1, bool enabled = true}) =>
    RosterItem(id: name, name: name, count: count, enabled: enabled);

/// 한 판을 돌린다: 시작(참가자 기록, 면제권 사용) → 결과 반영.
RoundOutcome play(List<RosterItem> items, String winner) =>
    applyRoundResult(items, beginRound(items), winner);

void main() {
  test('켜진 항목만 "이름*갯수, ..." 로 합친다', () {
    final items = [
      item('A', count: 10),
      item('B', count: 10),
      item('C', count: 3, enabled: false),
    ];
    expect(buildNamesText(items), 'A*10, B*10');
  });

  test('모두 꺼지면 빈 문자열', () {
    expect(buildNamesText([item('A', enabled: false)]), '');
  });

  test('입력 문법 문자를 이름에서 제거한다', () {
    expect(sanitizeName(' 홍*길,동\n '), '홍 길 동');
  });

  test('당첨되면 연속 +1, 떨어진 참가자는 연속 0', () {
    final a = item('A'), b = item('B');
    final items = [a, b];
    play(items, 'B');
    final o = play(items, 'A');
    expect(o.streak, 1);
    expect((a.wins, a.streak, a.played), (1, 1, 2));
    expect((b.wins, b.streak, b.played), (1, 0, 2));
  });

  test('3연속이면 면제권 발급, 연속은 0으로', () {
    final a = item('A'), b = item('B');
    final items = [a, b];
    play(items, 'A');
    play(items, 'A');
    final o = play(items, 'A');
    expect(o.exemptionIssued, isTrue);
    expect(o.streak, 3);
    expect((a.exemptions, a.streak, a.wins), (1, 0, 3));
  });

  test('불참한 판은 연속을 끊지 않는다', () {
    final a = item('A'), b = item('B');
    final items = [a, b];
    play(items, 'A');
    play(items, 'A');
    a.enabled = false;
    play(items, 'B');
    a.enabled = true;
    final o = play(items, 'A');
    expect(o.exemptionIssued, isTrue);
    expect(a.played, 3);
  });

  test('면제권을 쓰면 추첨에서 빠지고, 참가했지만 당첨되지 않은 판으로 기록된다', () {
    final a = item('A'), b = item('B');
    a.exemptions = 1;
    a.streak = 2;
    a.exempt = true;
    final items = [a, b];
    // 추첨(구슬)에는 들어가지 않는다.
    expect(buildNamesText(items), 'B*1');
    final ids = beginRound(items);
    expect((a.exemptions, a.exempt), (0, false));
    applyRoundResult(items, ids, 'B');
    // 참가 +1, 연속 0. 다음 판부터 다시 추첨에 들어간다.
    expect((a.streak, a.played, a.wins), (0, 1, 0));
    expect(buildNamesText(items), 'A*1, B*1');
  });

  test('스위치를 끈 불참자는 기록이 그대로다', () {
    final a = item('A', enabled: false), b = item('B');
    a.streak = 2;
    play([a, b], 'B');
    expect((a.streak, a.played), (2, 0));
  });

  test('기록 초기화: 통계만 0으로, 이름·구슬 수·스위치·계정 연결은 그대로', () {
    final a = RosterItem(
      id: 'a',
      name: 'A',
      count: 20,
      enabled: false,
      played: 5,
      wins: 3,
      streak: 2,
      exemptions: 1,
      exempt: true,
      memberUid: 'u1',
    );
    resetStats([a]);
    expect(
      (a.played, a.wins, a.streak, a.exemptions, a.exempt),
      (0, 0, 0, 0, false),
    );
    expect((a.name, a.count, a.enabled, a.memberUid), ('A', 20, false, 'u1'));
  });

  test('명단에 없는 당첨자는 통계에 반영하지 않는다', () {
    final a = item('A');
    final o = play([a], 'Z');
    expect(o.winner, isNull);
    expect(a.streak, 0);
  });

  test('면제권을 쓰면 1명만 남을 때: 게임 없이 면제권만 쓴다', () {
    final a = item('A')
      ..exemptions = 1
      ..exempt = true
      ..played = 5
      ..wins = 3;
    final b = item('B')
      ..played = 5
      ..wins = 2
      ..streak = 1;
    final items = [a, b];
    expect(exemptionLeavesOne(items), isTrue);
    expect(useExemptionsOnly(items), ['A']);
    expect([a.exemptions, a.exempt, a.played, a.wins], [0, false, 5, 3]);
    expect([b.played, b.wins, b.streak], [5, 2, 1]); // B 기록도 그대로
  });

  test('면제권을 써도 2명 이상 남으면 평소대로, 면제 신청이 없으면 해당 없음', () {
    RosterItem ex(String n) => item(n)
      ..exemptions = 1
      ..exempt = true;
    expect(exemptionLeavesOne([ex('A'), item('B'), item('C')]), isFalse);
    expect(exemptionLeavesOne([item('B')]), isFalse); // 면제 신청 없음
    // 면제권이 없는데 신청만 된 경우는 면제가 아니다
    expect(exemptionLeavesOne([item('A')..exempt = true, item('B')]), isFalse);
  });
}
