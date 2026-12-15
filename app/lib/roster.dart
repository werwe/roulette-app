import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// 면제권을 받는 연속 당첨 횟수.
const streakForExemption = 3;

/// 명단 한 줄: 이름, 갯수, 켜고 끄는 스위치와 개인 통계.
class RosterItem {
  RosterItem({
    required this.id,
    required this.name,
    required this.count,
    this.enabled = true,
    this.played = 0,
    this.wins = 0,
    this.streak = 0,
    this.exemptions = 0,
    this.exempt = false,
    this.memberUid,
    this.photoUrl,
  });

  final String id;
  String name;
  int count;
  bool enabled;

  /// 참가한 판 수.
  int played;

  /// 당첨 횟수.
  int wins;

  /// 현재 연속 당첨 횟수(참가한 판 기준, 불참한 판은 건너뜀).
  int streak;

  /// 보유한 면제권 수.
  int exemptions;

  /// 다음 판에 면제권을 쓰기로 했는지. 게임을 시작할 때 면제권 1장을 쓴다.
  bool exempt;

  /// 세션에서 이 이름을 고른 참가자의 uid(없으면 null). 참가자가 직접 정한다.
  String? memberUid;

  /// 이 이름을 고른 사람의 구글 프로필 사진(구글 로그인한 경우만). memberUid 가 있을 때만 보여준다.
  String? photoUrl;

  /// 명단에 보여줄 사진: 누군가와 연결된 이름일 때만.
  String? get avatarUrl => memberUid == null ? null : photoUrl;

  /// 이번 판 추첨에 들어가는지.
  bool get participating => enabled && !exempt && name.isNotEmpty && count > 0;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'count': count,
    'enabled': enabled,
    'played': played,
    'wins': wins,
    'streak': streak,
    'exemptions': exemptions,
    'exempt': exempt,
    'memberUid': memberUid,
    'photoUrl': photoUrl,
  };

  factory RosterItem.fromJson(Map<String, dynamic> json) => RosterItem(
    id: json['id'] as String,
    name: json['name'] as String,
    count: json['count'] as int,
    enabled: json['enabled'] as bool? ?? true,
    played: json['played'] as int? ?? 0,
    wins: json['wins'] as int? ?? 0,
    streak: json['streak'] as int? ?? 0,
    exemptions: json['exemptions'] as int? ?? 0,
    exempt: json['exempt'] as bool? ?? false,
    memberUid: json['memberUid'] as String?,
    photoUrl: json['photoUrl'] as String?,
  );
}

/// 게임 입력 문법(쉼표·엔터 구분, `*`로 갯수 지정)과 충돌하는 문자를 제거한다.
String sanitizeName(String raw) => raw
    .replaceAll(RegExp(r'[,*\n\r]'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// 추첨에 들어가는 항목만 모아 "A*10, B*10" 형태의 문자열을 만든다.
String buildNamesText(Iterable<RosterItem> items) => items
    .where((e) => e.participating)
    .map((e) => '${e.name}*${e.count}')
    .join(', ');

/// 게임을 시작한다: 결과에 반영할 사람의 id를 돌려주고, 면제 신청자는 면제권 1장을 쓴다.
/// 면제권을 쓴 사람은 추첨(구슬)에서는 빠지지만 기록상 "참가했지만 당첨되지 않은 판"이 된다
/// (참가 수 +1, 연속 0). 그래서 돌려주는 id에 함께 넣는다.
Set<String> beginRound(List<RosterItem> items) {
  final participants = {
    for (final e in items)
      if (e.participating || (e.exempt && e.exemptions > 0)) e.id,
  };
  for (final e in items.where((e) => e.exempt)) {
    if (e.exemptions > 0) e.exemptions--;
    e.exempt = false;
  }
  return participants;
}

/// 면제권을 쓰면 추첨에 남는 사람이 1명뿐인지. 이때는 판을 돌려도 뻔하므로
/// 게임 없이 면제권만 쓴다([useExemptionsOnly]). 이름이 같으면 한 사람으로 센다.
bool exemptionLeavesOne(Iterable<RosterItem> items) =>
    items.any((e) => e.exempt && e.exemptions > 0) &&
    {for (final e in items) if (e.participating) e.name}.length == 1;

/// 게임 없이 면제 신청자의 면제권 1장만 쓴다. 참가·당첨·연속은 그대로. 쓴 사람 이름을 돌려준다.
List<String> useExemptionsOnly(List<RosterItem> items) {
  final used = <String>[];
  for (final e in items.where((e) => e.exempt)) {
    if (e.exemptions > 0) {
      e.exemptions--;
      used.add(e.name);
    }
    e.exempt = false;
  }
  return used;
}

/// 한 판의 결과.
class RoundOutcome {
  const RoundOutcome({
    required this.winnerName,
    this.winner,
    this.streak = 0,
    this.exemptionIssued = false,
  });

  final String winnerName;

  /// 명단에서 찾은 당첨자(참가자가 아니면 null).
  final RosterItem? winner;

  /// 이번 당첨으로 이어진 연속 횟수(면제권을 받았으면 3).
  final int streak;

  /// 이번 당첨으로 면제권을 받았는지.
  final bool exemptionIssued;
}

/// 게임이 끝나면 통계를 반영한다.
/// - 참가자 전원: 참가 +1
/// - 당첨자: 당첨 +1, 연속 +1, 3연속이면 면제권 +1 후 연속 0
/// - 당첨되지 않은 참가자: 연속 0
/// - 면제권으로 빠진 사람: 당첨되지 않은 참가자와 같다(참가 +1, 연속 0)
/// - 불참자(스위치 끔): 변화 없음
/// 기록 초기화: 참가·당첨·연속·면제권·면제 신청을 0으로. 이름·구슬 수·참가 스위치·계정 연결은 그대로.
void resetStats(Iterable<RosterItem> items) {
  for (final e in items) {
    e
      ..played = 0
      ..wins = 0
      ..streak = 0
      ..exemptions = 0
      ..exempt = false;
  }
}

RoundOutcome applyRoundResult(
  List<RosterItem> items,
  Set<String> participantIds,
  String winnerName,
) {
  RosterItem? winner;
  var streak = 0;
  var issued = false;
  for (final e in items.where((e) => participantIds.contains(e.id))) {
    e.played++;
    if (winner == null && e.name == winnerName) {
      winner = e;
      e.wins++;
      e.streak++;
      streak = e.streak;
      if (e.streak >= streakForExemption) {
        e.exemptions++;
        e.streak = 0;
        issued = true;
      }
    } else {
      e.streak = 0;
    }
  }
  return RoundOutcome(
    winnerName: winnerName,
    winner: winner,
    streak: streak,
    exemptionIssued: issued,
  );
}

/// 명단을 기기에 저장한다.
class RosterStore {
  static const _key = 'roster_items';

  Future<List<RosterItem>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return [];
    final list = jsonDecode(raw) as List<dynamic>;
    return list
        .map((e) => RosterItem.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> save(List<RosterItem> items) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode(items.map((e) => e.toJson()).toList()),
    );
  }
}
