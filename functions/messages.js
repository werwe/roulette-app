// 결과 푸시 문구 만들기(순수 함수, 테스트용으로 분리).

/**
 * 한 판 결과를 받는 사람에게 보낼 알림 제목·본문.
 * @param {{winnerName?: string, streak?: number, exemptionIssued?: boolean}} round
 * @param {string | null} myName 받는 사람이 고른 명단 이름(없으면 null)
 */
export function buildResultNotification(round, myName) {
  const winner = (round.winnerName ?? '').trim() || '알 수 없음';
  const streak = Number(round.streak ?? 0);
  const issued = round.exemptionIssued === true;
  const isMe = myName != null && myName === winner;

  const title = isMe ? '🎯 당첨됐어요!' : `🎯 이번 당첨: ${winner}`;
  const parts = [];
  if (isMe) parts.push(winner);
  if (streak > 0) parts.push(`🔥 ${streak}연속 당첨`);
  if (issued) parts.push(isMe ? '🎟️ 면제권을 받았어요' : '🎟️ 면제권 발급');
  return { title, body: parts.join(' · ') || '결과를 확인하세요' };
}

/** 더 이상 쓸 수 없는 토큰이라 지워야 하는 오류인지. */
// 'messaging/invalid-argument' 는 넣지 않는다: 토큰이 아니라 메시지 형식이 잘못됐을 때도 나와서,
// 페이로드 실수 하나로 모든 사용자의 토큰을 지울 수 있다.
export function isDeadTokenError(code) {
  return (
    code === 'messaging/registration-token-not-registered' ||
    code === 'messaging/invalid-registration-token'
  );
}
