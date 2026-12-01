import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import 'auth.dart';
import 'invite.dart';
import 'roster.dart';
import 'session.dart';

/// 세션 메뉴(바텀 시트).
/// - 세션 없음: 지금 명단으로 세션 만들기 / 코드로 참가하기
/// - 호스트: 참가 코드와 공유, 참가자 수, 세션 끝내기
/// - 공통: 계정(익명/구글) 표시와 구글 계정 연결
class SessionSheet extends StatefulWidget {
  const SessionSheet({
    super.key,
    required this.items,
    required this.onEnded,
    this.onSignedIn,
  });

  /// 세션을 만들 때 올릴 지금 명단.
  final List<RosterItem> items;

  /// 호스트가 세션을 끝냈을 때(명단을 기기에 다시 저장하는 데 쓴다).
  final VoidCallback onEnded;

  /// 구글 계정 연결(로그인)이 끝났을 때. 명단에 내 이름을 넣는 데 쓴다.
  final VoidCallback? onSignedIn;

  static Future<void> show(
    BuildContext context, {
    required List<RosterItem> items,
    required VoidCallback onEnded,
    VoidCallback? onSignedIn,
  }) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) =>
        SessionSheet(items: items, onEnded: onEnded, onSignedIn: onSignedIn),
  );

  @override
  State<SessionSheet> createState() => _SessionSheetState();
}

class _SessionSheetState extends State<SessionSheet> {
  final _repo = SessionRepo();
  final _code = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on SessionError catch (e) {
      _error = e.message;
    } on FirebaseException catch (e) {
      _error = e.code == 'unavailable'
          ? '인터넷에 연결되어 있지 않습니다'
          : '실패했습니다 (${e.code})';
    } catch (e) {
      _error = '실패했습니다: $e';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _create() => _run(() async {
    final user = await Auth.ensureSignedIn();
    final code = await _repo.create(hostUid: user.uid, items: widget.items);
    await SessionInfo.set(SessionInfo(code, SessionRole.host));
  });

  Future<void> _join() => _run(() async {
    final code = normalizeCode(_code.text);
    if (!codePattern.hasMatch(code)) {
      throw const SessionError('참가 코드 6자리를 확인해 주세요');
    }
    await joinAsMember(code);
    if (mounted) Navigator.pop(context);
  });

  Future<void> _rejoin(String code) => _run(() async {
    await joinAsMember(code);
    if (mounted) Navigator.pop(context);
  });

  Future<void> _end(String code) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('세션을 끝낼까요?'),
        content: const Text('참가자들은 더 이상 결과를 받지 못합니다.\n명단과 통계는 이 기기에 그대로 남습니다.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('끝내기'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _run(() async {
      await _repo.close(code);
      widget.onEnded();
      await SessionInfo.set(null);
    });
  }

  Future<void> _linkGoogle() => _run(() async {
    final result = await Auth.linkGoogle();
    if (!mounted) return;
    final msg = switch (result) {
      GoogleLinkResult.linked => '구글 계정을 연결했습니다',
      GoogleLinkResult.switched => '이미 쓰던 구글 계정으로 전환했습니다',
      GoogleLinkResult.canceled => null,
    };
    if (msg != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      // 시트를 닫고 명단 화면에서 내 이름 등록 창을 띄운다.
      Navigator.pop(context);
      widget.onSignedIn?.call();
    }
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: ValueListenableBuilder<SessionInfo?>(
        valueListenable: SessionInfo.current,
        builder: (context, info, _) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('세션', style: theme.textTheme.titleLarge),
              const SizedBox(height: 12),
              if (info?.isHost == true)
                ..._hostSection(theme, info!.code)
              else
                ..._idleSection(theme),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
              ],
              const Divider(height: 32),
              _accountRow(theme),
            ],
          );
        },
      ),
    );
  }

  List<Widget> _idleSection(ThemeData theme) => [
    // 최근에 참가했던 세션: 코드를 다시 입력하지 않고 바로 들어간다.
    ValueListenableBuilder<String?>(
      valueListenable: SessionInfo.lastJoined,
      builder: (context, last, _) {
        if (last == null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Card(
            margin: EdgeInsets.zero,
            color: theme.colorScheme.primaryContainer,
            child: ListTile(
              leading: const Icon(Icons.history),
              title: Text('최근 참가한 세션 $last'),
              subtitle: const Text('나간 세션에 다시 들어가요'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FilledButton(
                    onPressed: _busy ? null : () => _rejoin(last),
                    child: const Text('다시 참가'),
                  ),
                  IconButton(
                    tooltip: '목록에서 지우기',
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: SessionInfo.forgetLastJoined,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
    Text(
      '세션을 만들면 참가 코드가 생깁니다. 참가자는 코드를 입력하고 명단에서 자기 이름을 고르면 '
      '결과와 자기 기록을 앱에서 볼 수 있습니다.',
      style: theme.textTheme.bodyMedium,
    ),
    const SizedBox(height: 12),
    FilledButton.icon(
      onPressed: _busy || widget.items.isEmpty ? null : _create,
      icon: const Icon(Icons.add),
      label: Text(widget.items.isEmpty ? '명단을 먼저 추가하세요' : '지금 명단으로 세션 만들기'),
    ),
    const SizedBox(height: 20),
    Row(
      children: [
        Expanded(
          child: TextField(
            controller: _code,
            textCapitalization: TextCapitalization.characters,
            maxLength: 6,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp('[a-zA-Z0-9]')),
            ],
            decoration: const InputDecoration(
              labelText: '참가 코드',
              counterText: '',
              border: OutlineInputBorder(),
            ),
            onSubmitted: (_) => _join(),
          ),
        ),
        const SizedBox(width: 12),
        OutlinedButton(
          onPressed: _busy ? null : _join,
          child: const Text('참가'),
        ),
      ],
    ),
  ];

  List<Widget> _hostSection(ThemeData theme, String code) => [
    Text('참가 코드', style: theme.textTheme.labelLarge),
    Row(
      children: [
        Expanded(
          child: SelectableText(
            code,
            style: theme.textTheme.displaySmall?.copyWith(
              fontWeight: FontWeight.bold,
              letterSpacing: 6,
            ),
          ),
        ),
        IconButton(
          tooltip: '복사',
          icon: const Icon(Icons.copy),
          onPressed: () {
            Clipboard.setData(ClipboardData(text: code));
            ScaffoldMessenger.of(context)
                .showSnackBar(const SnackBar(content: Text('복사했습니다')));
          },
        ),
        IconButton.filledTonal(
          tooltip: '공유',
          icon: const Icon(Icons.share),
          onPressed: () => SharePlus.instance.share(
            ShareParams(
              text:
                  '구슬항아리 세션에 초대합니다.\n'
                  '${inviteLink(code)}\n'
                  '(앱에서 참가 코드 $code 를 입력해도 됩니다)',
            ),
          ),
        ),
      ],
    ),
    StreamBuilder<int>(
      stream: _repo.watchMemberCount(code),
      builder: (context, snap) =>
          Text('참가자 ${snap.data ?? 0}명', style: theme.textTheme.bodyMedium),
    ),
    const SizedBox(height: 12),
    // 초대 QR: 휴대폰 카메라로 찍으면 초대 링크가 열린다.
    Center(
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
        ),
        child: QrImageView(
          data: inviteLink(code),
          size: 168,
          padding: EdgeInsets.zero,
          backgroundColor: Colors.white,
        ),
      ),
    ),
    const SizedBox(height: 6),
    Center(
      child: SelectableText(inviteLink(code), style: theme.textTheme.bodySmall),
    ),
    if (!Auth.isGoogleLinked) ...[
      const SizedBox(height: 8),
      Text(
        '익명으로 만든 세션은 앱을 지우면 관리할 수 없게 됩니다. 아래에서 구글 계정을 연결해 두세요.',
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.tertiary,
        ),
      ),
    ],
    const SizedBox(height: 12),
    OutlinedButton.icon(
      onPressed: _busy ? null : () => _end(code),
      icon: const Icon(Icons.stop_circle_outlined),
      label: const Text('세션 끝내기'),
    ),
  ];

  Widget _accountRow(ThemeData theme) => StreamBuilder<User?>(
    stream: Auth.changes,
    builder: (context, _) => Row(
      children: [
        Icon(
          Auth.isGoogleLinked ? Icons.verified_user : Icons.person_outline,
          size: 20,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text('계정: ${Auth.label}', overflow: TextOverflow.ellipsis),
        ),
        if (!Auth.isGoogleLinked)
          TextButton.icon(
            onPressed: _busy ? null : _linkGoogle,
            icon: const Icon(Icons.link),
            label: const Text('구글 계정 연결'),
          )
        else
          TextButton.icon(
            onPressed: _busy ? null : _signOut,
            icon: const Icon(Icons.logout),
            label: const Text('로그아웃'),
          ),
      ],
    ),
  );

  Future<void> _signOut() async {
    // 세션 중에 사용자가 바뀌면 호스트 권한을 잃으므로 먼저 끝내게 한다.
    if (SessionInfo.current.value != null) {
      setState(() => _error = '세션을 끝낸 뒤에 로그아웃할 수 있습니다');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('로그아웃할까요?'),
        content: Text(
          '이 기기에서 ${Auth.label} 연결을 끊고 익명으로 다시 시작합니다.\n'
          '나중에 "구글 계정 연결"을 누르면 이 계정으로 돌아옵니다.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('로그아웃'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _run(Auth.signOut);
  }
}
