import 'dart:convert';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'auth.dart';
import 'roster.dart';

/// 세션에서의 역할. 호스트는 게임을 돌리고, 참가자는 결과와 자기 기록을 본다.
enum SessionRole { host, member }

/// 이 기기가 들어가 있는 세션. 앱을 다시 켜도 유지된다.
class SessionInfo {
  const SessionInfo(this.code, this.role);

  final String code;
  final SessionRole role;

  bool get isHost => role == SessionRole.host;

  static const _key = 'current_session';
  static const _lastKey = 'last_joined_session';

  /// 앱 전체가 지켜보는 현재 세션(null이면 세션 없이 혼자 쓰는 중).
  static final current = ValueNotifier<SessionInfo?>(null);

  /// 마지막으로 참가자로 들어갔던 세션 코드. 나간 뒤 "다시 참가"에 쓴다.
  static final lastJoined = ValueNotifier<String?>(null);

  static Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    lastJoined.value = prefs.getString(_lastKey);
    final raw = prefs.getString(_key);
    if (raw == null) return;
    final j = jsonDecode(raw) as Map<String, dynamic>;
    current.value = SessionInfo(
      j['code'] as String,
      SessionRole.values.byName(j['role'] as String),
    );
  }

  static Future<void> set(SessionInfo? info) async {
    final prefs = await SharedPreferences.getInstance();
    if (info == null) {
      await prefs.remove(_key);
    } else {
      await prefs.setString(
        _key,
        jsonEncode({'code': info.code, 'role': info.role.name}),
      );
      if (!info.isHost) {
        await prefs.setString(_lastKey, info.code);
        lastJoined.value = info.code;
      }
    }
    current.value = info;
  }

  static Future<void> forgetLastJoined() async {
    await (await SharedPreferences.getInstance()).remove(_lastKey);
    lastJoined.value = null;
  }
}

/// 코드로 세션에 들어간다(세션 메뉴, 초대 링크, "다시 참가"가 함께 쓴다).
/// 내가 만든 세션이면 호스트로 돌아가고, 아니면 참가자로 들어간다.
Future<SessionRole> enterSession(String code) async {
  final user = await Auth.ensureSignedIn();
  final repo = SessionRepo();
  if (await repo.isHostOf(code, user.uid)) {
    await SessionInfo.set(SessionInfo(code, SessionRole.host));
    return SessionRole.host;
  }
  await repo.join(code, uid: user.uid, nickname: user.displayName);
  await SessionInfo.set(SessionInfo(code, SessionRole.member));
  return SessionRole.member;
}

/// 참가 코드: 헷갈리는 글자(0/O, 1/I/L)를 뺀 대문자·숫자 6자리. 세션 문서 id로 쓴다.
const codeAlphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
final codePattern = RegExp('^[$codeAlphabet]{6}\$');

String newSessionCode([Random? random]) {
  final r = random ?? Random.secure();
  return List.generate(
    6,
    (_) => codeAlphabet[r.nextInt(codeAlphabet.length)],
  ).join();
}

String normalizeCode(String raw) =>
    raw.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

/// 기본 명단 갯수: 로그인한 내 이름을 처음 넣을 때 쓴다.
const selfDefaultCount = 20;

/// Firestore에 쓸 명단 한 줄. 순서(order)를 함께 저장한다.
/// memberUid는 참가자가 정하는 값이라 호스트는 쓰지 않는다.
/// 단, 호스트 자신과 연결된 이름(memberUid == hostUid)은 그대로 올려서 참가자가 고르지 못하게 한다.
Map<String, dynamic> rosterDoc(RosterItem item, int order, {String? hostUid}) {
  final j = item.toJson()..remove('memberUid');
  if (hostUid != null && item.memberUid == hostUid) j['memberUid'] = hostUid;
  j['order'] = order;
  return j;
}

/// 직전에 받은 서버 값과 달라진 항목만 고른다(쓰기 횟수와 덮어쓰기 충돌을 줄이기 위해).
({Map<String, Map<String, dynamic>> upserts, Set<String> deletes}) diffRoster(
  List<RosterItem> items,
  Map<String, Map<String, dynamic>> remote, {
  String? hostUid,
}) {
  final upserts = <String, Map<String, dynamic>>{};
  for (var i = 0; i < items.length; i++) {
    final doc = rosterDoc(items[i], i, hostUid: hostUid);
    final before = remote[items[i].id];
    if (before == null ||
        doc.entries.any((e) => !_same(before[e.key], e.value))) {
      upserts[items[i].id] = doc;
    }
  }
  final ids = items.map((e) => e.id).toSet();
  return (upserts: upserts, deletes: remote.keys.toSet().difference(ids));
}

bool _same(Object? a, Object? b) {
  if (a is num && b is num) return a == b;
  return a == b;
}

/// 한 판 결과(세션 문서의 lastResult). 참가자 앱이 이걸 보고 당첨 팝업을 띄운다.
class SessionResult {
  const SessionResult({
    required this.roundId,
    required this.winnerName,
    required this.streak,
    required this.exemptionIssued,
    required this.exemptions,
  });

  final String roundId;
  final String winnerName;
  final int streak;
  final bool exemptionIssued;
  final int exemptions;

  static SessionResult? fromJson(Object? raw) {
    if (raw is! Map) return null;
    return SessionResult(
      roundId: raw['roundId'] as String? ?? '',
      winnerName: raw['winnerName'] as String? ?? '',
      streak: (raw['streak'] as num?)?.toInt() ?? 0,
      exemptionIssued: raw['exemptionIssued'] as bool? ?? false,
      exemptions: (raw['exemptions'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Firestore 구조:
/// sessions/{code}             hostUid, createdAt, closed, lastResult
/// sessions/{code}/roster/{id} 명단 한 줄 + order + memberUid
/// sessions/{code}/members/{uid}  nickname, rosterItemId, joinedAt
/// sessions/{code}/rounds/{id} at, winnerName, participants, exempted, order
class SessionRepo {
  SessionRepo([FirebaseFirestore? db]) : _db = db ?? FirebaseFirestore.instance;

  final FirebaseFirestore _db;

  DocumentReference<Map<String, dynamic>> session(String code) =>
      _db.collection('sessions').doc(code);
  CollectionReference<Map<String, dynamic>> roster(String code) =>
      session(code).collection('roster');
  CollectionReference<Map<String, dynamic>> members(String code) =>
      session(code).collection('members');
  CollectionReference<Map<String, dynamic>> rounds(String code) =>
      session(code).collection('rounds');

  // ---- 호스트 ----

  /// 지금 명단으로 세션을 만들고 참가 코드를 돌려준다.
  Future<String> create({
    required String hostUid,
    required List<RosterItem> items,
  }) async {
    for (var attempt = 0; attempt < 8; attempt++) {
      final code = newSessionCode();
      final ref = session(code);
      final created = await _db.runTransaction<bool>((tx) async {
        if ((await tx.get(ref)).exists) return false;
        tx.set(ref, {
          'hostUid': hostUid,
          'createdAt': FieldValue.serverTimestamp(),
          'closed': false,
          'lastResult': null,
        });
        return true;
      });
      if (!created) continue;
      final batch = _db.batch();
      for (var i = 0; i < items.length; i++) {
        batch.set(
          roster(code).doc(items[i].id),
          rosterDoc(items[i], i, hostUid: hostUid),
        );
      }
      await batch.commit();
      return code;
    }
    throw StateError('참가 코드를 만들지 못했습니다. 다시 시도해 주세요.');
  }

  /// 호스트가 바꾼 명단을 반영한다(달라진 항목만).
  Future<void> syncRoster(
    String code,
    List<RosterItem> items,
    Map<String, Map<String, dynamic>> remote, {
    String? hostUid,
  }) async {
    final d = diffRoster(items, remote, hostUid: hostUid);
    if (d.upserts.isEmpty && d.deletes.isEmpty) return;
    final batch = _db.batch();
    d.upserts.forEach((id, doc) {
      batch.set(roster(code).doc(id), doc, SetOptions(merge: true));
    });
    for (final id in d.deletes) {
      batch.delete(roster(code).doc(id));
    }
    await batch.commit();
  }

  /// 한 판 결과를 기록한다. 참가자 앱은 lastResult를 보고 팝업을 띄운다.
  Future<void> recordRound(
    String code, {
    required RoundOutcome outcome,
    required List<String> participants,
    required List<String> exempted,
    required List<String> finishOrder,
  }) async {
    final round = rounds(code).doc();
    final batch = _db.batch()
      ..set(round, {
        'at': FieldValue.serverTimestamp(),
        'winnerName': outcome.winnerName,
        'streak': outcome.streak,
        'exemptionIssued': outcome.exemptionIssued,
        'participants': participants,
        'exempted': exempted,
        'finishOrder': finishOrder,
      })
      ..update(session(code), {
        'lastResult': {
          'roundId': round.id,
          'winnerName': outcome.winnerName,
          'streak': outcome.streak,
          'exemptionIssued': outcome.exemptionIssued,
          'exemptions': outcome.winner?.exemptions ?? 0,
          'at': FieldValue.serverTimestamp(),
        },
        // 진행 상황 카드를 닫는다(결과 팝업으로 넘어간다).
        'live': {'running': false},
      });
    await batch.commit();
  }

  /// 게임 진행 상황(4-2 레인 경주). updatedAt 은 참가자가 끊김을 알아채는 데 쓴다.
  Future<void> writeLive(String code, Map<String, dynamic> live) =>
      session(code).update({
        'live': {...live, 'updatedAt': FieldValue.serverTimestamp()},
      });

  Future<void> close(String code) => session(code).update({'closed': true});

  /// 내가 호스트인 열린 세션인지(끝난 세션은 false).
  Future<bool> isHostOf(String code, String uid) async {
    final data = (await session(code).get()).data();
    return data != null && data['closed'] != true && data['hostUid'] == uid;
  }

  // ---- 고정 세션 ----
  // 계정마다 하나. users/{uid}.pinnedSession 에 두어 앱을 다시 깔거나
  // 다른 폰에서도 같은 구글 계정이면 그대로 남는다. 호스트는 고정 세션에서 나가도 세션이 닫히지 않는다.

  DocumentReference<Map<String, dynamic>> _user(String uid) =>
      _db.collection('users').doc(uid);

  Stream<String?> watchPinned(String uid) =>
      _user(uid).snapshots().map((s) => s.data()?['pinnedSession'] as String?);

  /// 돌아갈 수 있는 고정 세션 코드(끝났거나 내 세션이 아니면 null).
  Future<String?> pinnedSession(String uid) async {
    final code = (await _user(uid).get()).data()?['pinnedSession'] as String?;
    if (code == null || !await isHostOf(code, uid)) return null;
    return code;
  }

  Future<void> setPinned(String uid, String? code) => _user(uid).set({
    'pinnedSession': code ?? FieldValue.delete(),
  }, SetOptions(merge: true));

  /// 기록을 초기화할 때 참가자 화면의 '최근 당첨'도 비운다.
  Future<void> clearLastResult(String code) =>
      session(code).update({'lastResult': null});

  // ---- 참가자 ----

  /// 코드로 세션에 들어간다. 세션이 없거나 끝났으면 예외.
  Future<void> join(
    String code, {
    required String uid,
    String? nickname,
  }) async {
    final snap = await session(code).get();
    if (!snap.exists) throw const SessionError('없는 참가 코드입니다');
    if (snap.data()?['closed'] == true) {
      throw const SessionError('이미 끝난 세션입니다');
    }
    await members(code).doc(uid).set({
      'nickname': nickname,
      'rosterItemId': null,
      'joinedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  /// 명단에서 내 이름을 고른다.
  /// [photoUrl]: 구글 로그인한 참가자의 프로필 사진(명단 아바타에 보인다).
  Future<void> claim(
    String code, {
    required String uid,
    required String itemId,
    String? photoUrl,
  }) {
    final batch = _db.batch()
      ..update(members(code).doc(uid), {'rosterItemId': itemId})
      ..update(roster(code).doc(itemId), {
        'memberUid': uid,
        'photoUrl': photoUrl,
      });
    return batch.commit();
  }

  /// 내 이름의 사진을 지금 계정 사진으로 맞춘다(구글 연결·사진 변경 후).
  Future<void> setMyPhoto(String code, String itemId, String? photoUrl) =>
      roster(code).doc(itemId).update({'photoUrl': photoUrl});

  Future<void> setMyEnabled(String code, String itemId, bool enabled) =>
      roster(code).doc(itemId).update({'enabled': enabled});

  Future<void> setMyExempt(String code, String itemId, bool exempt) =>
      roster(code).doc(itemId).update({'exempt': exempt});

  /// 세션에서 나간다. 고른 이름이 있으면 연결을 푼다.
  Future<void> leave(String code, {required String uid, String? itemId}) async {
    final batch = _db.batch();
    if (itemId != null) {
      batch.update(roster(code).doc(itemId), {
        'memberUid': null,
        'photoUrl': null,
      });
    }
    batch.delete(members(code).doc(uid));
    await batch.commit();
  }

  // ---- 공통 ----

  Stream<DocumentSnapshot<Map<String, dynamic>>> watchSession(String code) =>
      session(code).snapshots();

  Stream<QuerySnapshot<Map<String, dynamic>>> watchRoster(String code) =>
      roster(code).orderBy('order').snapshots();

  Stream<DocumentSnapshot<Map<String, dynamic>>> watchMember(
    String code,
    String uid,
  ) => members(code).doc(uid).snapshots();

  Stream<int> watchMemberCount(String code) =>
      members(code).snapshots().map((s) => s.size);
}

/// 서버 문서를 명단 항목으로 바꾼다(order는 정렬에만 쓴다).
RosterItem rosterItemFromDoc(Map<String, dynamic> data) =>
    RosterItem.fromJson(Map.of(data)..remove('order'));

class SessionError implements Exception {
  const SessionError(this.message);
  final String message;
  @override
  String toString() => message;
}
