import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';

/// 진행 상황(레인 경주)은 자주 바뀌어서 Realtime Database 에 둔다.
///
/// live/{code} = {hostUid, json, at}
/// - json: 진행 보고(LiveProgress.toJson)를 문자열로. 이름에 '.' 같은 글자가 있어도 키로 쓰지 않게.
/// - hostUid: 처음 쓴 사람만 이후에도 쓸 수 있다(database.rules.json).
const liveDbUrl =
    'https://werwe-hangari-default-rtdb.asia-southeast1.firebasedatabase.app';

DatabaseReference _ref(String code) => FirebaseDatabase.instanceFor(
  app: Firebase.app(),
  databaseURL: liveDbUrl,
).ref('live/$code');

Future<void> writeLiveRt(
  String code,
  String hostUid,
  Map<String, dynamic> live,
) => _ref(code).set({
  'hostUid': hostUid,
  'json': jsonEncode(live),
  'at': ServerValue.timestamp,
});

/// 노드가 없으면(예전 호스트 앱) null.
Stream<Map<String, dynamic>?> watchLiveRt(String code) =>
    _ref(code).onValue.map((e) => decodeLiveRt(e.snapshot.value));

Map<String, dynamic>? decodeLiveRt(Object? v) {
  if (v is! Map) return null;
  final j = v['json'];
  if (j is! String) return null;
  try {
    final m = jsonDecode(j);
    return m is Map<String, dynamic> ? m : null;
  } catch (_) {
    return null;
  }
}
