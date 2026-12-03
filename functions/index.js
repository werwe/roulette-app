// 구슬항아리 Cloud Functions
//
// notifyRoundResult: 호스트 앱이 sessions/{code}/rounds/{roundId} 를 만들면
// 그 세션 참가자(members)에게 결과 푸시를 보낸다.
// - 토큰은 users/{uid}.fcmToken (본인만 읽기, 함수는 관리자 권한으로 읽음)
// - 당첨된 본인에게는 "당첨됐어요!", 나머지에게는 "이번 당첨: 이름"
// - 더 이상 쓸 수 없는 토큰은 지운다
import { setGlobalOptions } from 'firebase-functions/v2';
import { onDocumentCreated } from 'firebase-functions/v2/firestore';
import { logger } from 'firebase-functions';
import { initializeApp } from 'firebase-admin/app';
import { FieldValue, getFirestore } from 'firebase-admin/firestore';
import { getMessaging } from 'firebase-admin/messaging';

import { buildResultNotification, isDeadTokenError } from './messages.js';

initializeApp();
// Firestore 와 같은 서울 지역. 작은 앱이라 인스턴스 수를 제한한다.
setGlobalOptions({ region: 'asia-northeast3', maxInstances: 5 });

export const notifyRoundResult = onDocumentCreated('sessions/{code}/rounds/{roundId}', async (event) => {
  const round = event.data?.data();
  if (!round) return;
  const { code, roundId } = event.params;
  const db = getFirestore();

  const members = await db.collection(`sessions/${code}/members`).get();
  if (members.empty) return;

  // 참가자가 고른 명단 이름(당첨 본인 문구용)
  const roster = await db.collection(`sessions/${code}/roster`).get();
  const nameById = new Map(roster.docs.map((d) => [d.id, d.get('name')]));

  const userRefs = members.docs.map((m) => db.doc(`users/${m.id}`));
  const users = await db.getAll(...userRefs);

  const targets = [];
  users.forEach((u, i) => {
    const token = u.exists ? u.get('fcmToken') : null;
    if (!token) return;
    const member = members.docs[i];
    const myName = nameById.get(member.get('rosterItemId')) ?? null;
    targets.push({ ref: u.ref, token, myName });
  });
  if (targets.length === 0) {
    logger.info('no push targets', { code, roundId, members: members.size });
    return;
  }

  const messages = targets.map(({ token, myName }) => {
    const { title, body } = buildResultNotification(round, myName);
    return {
      token,
      notification: { title, body },
      data: { type: 'round', code, roundId, winnerName: String(round.winnerName ?? '') },
      android: {
        priority: 'high',
        // 같은 세션 알림은 최신 결과 하나로 바꿔 쌓이지 않게 한다
        notification: { tag: `round-${code}` },
      },
      // 웹(참가자 PWA, iPhone 홈 화면 앱 포함): 아이콘·같은 세션 알림 교체, 누르면 세션 페이지를 연다
      webpush: {
        notification: {
          icon: 'https://werwe-hangari.web.app/icon-192.png',
          tag: `round-${code}`,
        },
        fcmOptions: { link: `https://werwe-hangari.web.app/j/${code}` },
      },
    };
  });

  const res = await getMessaging().sendEach(messages);
  const dead = [];
  res.responses.forEach((r, i) => {
    if (!r.success && isDeadTokenError(r.error?.code)) dead.push(targets[i].ref);
  });
  await Promise.all(dead.map((ref) => ref.update({ fcmToken: FieldValue.delete() })));
  logger.info('round push sent', {
    code,
    roundId,
    targets: targets.length,
    success: res.successCount,
    failure: res.failureCount,
    removedTokens: dead.length,
  });
});
