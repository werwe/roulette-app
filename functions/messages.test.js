import { test } from 'node:test';
import assert from 'node:assert/strict';
import { buildResultNotification, isDeadTokenError } from './messages.js';

test('당첨된 본인에게는 "당첨됐어요!"', () => {
  const n = buildResultNotification({ winnerName: '지훈', streak: 2 }, '지훈');
  assert.equal(n.title, '🎯 당첨됐어요!');
  assert.equal(n.body, '지훈 · 🔥 2연속 당첨');
});

test('다른 사람에게는 당첨자 이름', () => {
  const n = buildResultNotification({ winnerName: '지훈', streak: 1 }, '현진');
  assert.equal(n.title, '🎯 이번 당첨: 지훈');
  assert.equal(n.body, '🔥 1연속 당첨');
});

test('3연속 면제권 발급을 알린다', () => {
  assert.match(buildResultNotification({ winnerName: 'A', streak: 3, exemptionIssued: true }, 'A').body, /면제권을 받았어요/);
  assert.match(buildResultNotification({ winnerName: 'A', streak: 3, exemptionIssued: true }, null).body, /면제권 발급/);
});

test('정보가 비어도 문구가 나온다', () => {
  const n = buildResultNotification({}, null);
  assert.equal(n.title, '🎯 이번 당첨: 알 수 없음');
  assert.equal(n.body, '결과를 확인하세요');
});

test('만료 토큰 오류만 지운다', () => {
  assert.equal(isDeadTokenError('messaging/registration-token-not-registered'), true);
  assert.equal(isDeadTokenError('messaging/internal-error'), false);
  // 메시지 형식 오류일 수도 있으므로 토큰을 지우지 않는다
  assert.equal(isDeadTokenError('messaging/invalid-argument'), false);
});
