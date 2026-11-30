import 'package:flutter_test/flutter_test.dart';
import 'package:marble_roulette_app/invite.dart';

void main() {
  test('초대 링크를 만들고 다시 코드를 꺼낸다', () {
    final link = inviteLink('ABC234');
    expect(link, 'https://werwe-hangari.web.app/j/ABC234');
    expect(codeFromInviteUri(Uri.parse(link)), 'ABC234');
  });

  test('소문자·끝 슬래시도 받아 준다', () {
    expect(
      codeFromInviteUri(Uri.parse('https://werwe-hangari.web.app/j/abc234/')),
      'ABC234',
    );
  });

  test('다른 사이트, 다른 경로, 잘못된 코드는 무시한다', () {
    expect(
      codeFromInviteUri(Uri.parse('https://example.com/j/ABC234')),
      isNull,
    );
    expect(
      codeFromInviteUri(Uri.parse('https://werwe-hangari.web.app/x/ABC234')),
      isNull,
    );
    expect(
      codeFromInviteUri(Uri.parse('https://werwe-hangari.web.app/j/ABC10O')),
      isNull,
    );
    expect(
      codeFromInviteUri(Uri.parse('https://werwe-hangari.web.app/j/')),
      isNull,
    );
  });
}
