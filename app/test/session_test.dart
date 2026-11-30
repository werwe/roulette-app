import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:marble_roulette_app/roster.dart';
import 'package:marble_roulette_app/session.dart';

void main() {
  test('참가 코드는 헷갈리는 글자 없이 6자리', () {
    final r = Random(1);
    for (var i = 0; i < 200; i++) {
      final code = newSessionCode(r);
      expect(codePattern.hasMatch(code), isTrue, reason: code);
      expect(code, isNot(matches(RegExp('[01OIL]'))));
    }
  });

  test('입력한 코드는 대문자로 바꾸고 기호를 뺀다', () {
    expect(normalizeCode(' ab-c 23x '), 'ABC23X');
  });

  test('호스트는 memberUid를 쓰지 않고 순서를 함께 쓴다', () {
    final doc = rosterDoc(
      RosterItem(id: 'a', name: 'A', count: 2, memberUid: 'u1'),
      3,
    );
    expect(doc.containsKey('memberUid'), isFalse);
    expect(doc['order'], 3);
  });

  test('호스트 자신과 연결된 이름은 memberUid를 함께 올린다', () {
    final mine = RosterItem(id: 'h', name: 'H', count: 20, memberUid: 'host');
    final theirs = RosterItem(id: 'p', name: 'P', count: 1, memberUid: 'u2');
    expect(rosterDoc(mine, 0, hostUid: 'host')['memberUid'], 'host');
    expect(
      rosterDoc(theirs, 1, hostUid: 'host').containsKey('memberUid'),
      isFalse,
    );
  });

  test('명단에 내 이름을 처음 넣을 때 기본 갯수는 20', () {
    expect(selfDefaultCount, 20);
  });

  test('서버와 달라진 항목만 쓰고, 사라진 항목은 지운다', () {
    final a = RosterItem(id: 'a', name: 'A', count: 1);
    final b = RosterItem(id: 'b', name: 'B', count: 1);
    final remote = {
      'a': rosterDoc(a, 0)..['memberUid'] = 'u1',
      'b': rosterDoc(b, 1),
      'c': rosterDoc(RosterItem(id: 'c', name: 'C', count: 1), 2),
    };
    b.count = 5;
    final d = diffRoster([a, b], remote);
    expect(d.upserts.keys, ['b']);
    expect(d.deletes, {'c'});
  });

  test('순서가 바뀌면 그 항목들을 다시 쓴다', () {
    final a = RosterItem(id: 'a', name: 'A', count: 1);
    final b = RosterItem(id: 'b', name: 'B', count: 1);
    final remote = {'a': rosterDoc(a, 0), 'b': rosterDoc(b, 1)};
    final d = diffRoster([b, a], remote);
    expect(d.upserts.keys.toSet(), {'a', 'b'});
    expect(d.deletes, isEmpty);
  });
}
