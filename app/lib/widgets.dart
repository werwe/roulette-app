import 'package:material_ui/material_ui.dart';

import 'roster.dart';

class RosterTile extends StatelessWidget {
  const RosterTile({
    super.key,
    required this.item,
    required this.locked,
    required this.onToggle,
    required this.onCount,
    required this.onExempt,
    required this.onTap,
    this.isMe = false,
  });

  final RosterItem item;

  /// 로그인한 내 계정과 연결된 이름이면 "나" 표시를 붙인다.
  final bool isMe;

  /// 게임 진행 중에는 면제권 버튼을 잠근다.
  final bool locked;
  final ValueChanged<bool> onToggle;
  final ValueChanged<int> onCount;
  final ValueChanged<bool> onExempt;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dim = item.participating ? null : theme.disabledColor;
    final stats = [
      if (item.streak > 0) '🔥 연속 ${item.streak}',
      '당첨 ${item.wins}/${item.played}',
      if (item.exemptions > 0) '🎟️ 면제권 ${item.exemptions}',
    ].join(' · ');

    Widget? exemptButton;
    if (item.exempt) {
      exemptButton = InputChip(
        label: const Text('면제 중'),
        avatar: const Icon(Icons.shield, size: 16),
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        onDeleted: locked ? null : () => onExempt(false),
        deleteButtonTooltipMessage: '면제 취소',
      );
    } else if (item.exemptions > 0 && item.enabled) {
      exemptButton = FilledButton.tonal(
        style: FilledButton.styleFrom(
          visualDensity: VisualDensity.compact,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.symmetric(horizontal: 10),
        ),
        onPressed: locked ? null : () => onExempt(true),
        child: const Text('면제권 사용'),
      );
    }

    return ListTile(
      contentPadding: const EdgeInsets.only(left: 8, right: 40),
      onTap: onTap,
      leading: Switch(
        value: item.enabled && !item.exempt,
        // 면제 중에는 스위치 대신 "면제 중" 칩으로 취소한다.
        onChanged: item.exempt ? null : onToggle,
      ),
      title: Row(
        children: [
          Flexible(
            child: Text(
              item.name,
              style: TextStyle(color: dim),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (isMe) ...[
            const SizedBox(width: 6),
            Icon(Icons.person, size: 16, color: theme.colorScheme.primary),
          ],
          if (exemptButton != null) ...[const SizedBox(width: 8), exemptButton],
        ],
      ),
      subtitle: Text(stats, style: theme.textTheme.bodySmall),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            icon: const Icon(Icons.remove),
            onPressed: item.count > 1 ? () => onCount(item.count - 1) : null,
          ),
          SizedBox(
            width: 28,
            child: Text(
              '${item.count}',
              textAlign: TextAlign.center,
              style: TextStyle(color: dim, fontWeight: FontWeight.bold),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.add),
            onPressed: () => onCount(item.count + 1),
          ),
        ],
      ),
    );
  }
}

class WinnerDialog extends StatelessWidget {
  const WinnerDialog({super.key, required this.outcome});

  final RoundOutcome outcome;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final winner = outcome.winner;
    return AlertDialog(
      icon: const Text('🎯', style: TextStyle(fontSize: 40)),
      title: const Text('당첨'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            outcome.winnerName,
            style: theme.textTheme.headlineMedium?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          if (winner != null)
            Text(
              '🔥 ${outcome.streak}연속 당첨',
              style: theme.textTheme.titleMedium,
            ),
          if (outcome.exemptionIssued) ...[
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.tertiaryContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                children: [
                  Text(
                    '🎟️ 면제권 발급',
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: theme.colorScheme.onTertiaryContainer,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '$streakForExemption연속 당첨으로 면제권 1장을 받았습니다.\n'
                    '보유 ${winner!.exemptions}장 · 연속 기록은 0부터 다시 셉니다.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: theme.colorScheme.onTertiaryContainer,
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (winner == null)
            Text(
              '명단에 없는 이름이라 통계에 반영하지 않았습니다.',
              style: theme.textTheme.bodySmall,
            ),
        ],
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('확인'),
        ),
      ],
    );
  }
}

class ItemDialog extends StatefulWidget {
  const ItemDialog({
    super.key,
    this.item,
    this.takenNames = const {},
    this.title,
    this.message,
    this.initialName,
    this.initialCount,
    this.confirmLabel = '저장',
  });

  final RosterItem? item;
  final Set<String> takenNames;

  /// 기본 제목(명단 추가/수정) 대신 쓸 제목과 안내 문구.
  final String? title;
  final String? message;
  final String? initialName;
  final int? initialCount;
  final String confirmLabel;

  @override
  State<ItemDialog> createState() => ItemDialogState();
}

class ItemDialogState extends State<ItemDialog> {
  late final _name = TextEditingController(
    text: widget.item?.name ?? widget.initialName ?? '',
  );
  late final _count = TextEditingController(
    text: '${widget.item?.count ?? widget.initialCount ?? 1}',
  );
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _count.dispose();
    super.dispose();
  }

  void _submit() {
    final name = sanitizeName(_name.text);
    final count = int.tryParse(_count.text.trim()) ?? 0;
    if (name.isEmpty || count < 1) return;
    if (widget.takenNames.contains(name)) {
      setState(() => _error = '이미 있는 이름입니다');
      return;
    }
    Navigator.pop(context, (name, count));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title ?? (widget.item == null ? '명단 추가' : '명단 수정')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.message != null) ...[
            Text(widget.message!),
            const SizedBox(height: 8),
          ],
          TextField(
            controller: _name,
            autofocus: true,
            decoration: InputDecoration(labelText: '이름', errorText: _error),
            textInputAction: TextInputAction.next,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
          TextField(
            controller: _count,
            decoration: const InputDecoration(labelText: '갯수'),
            keyboardType: TextInputType.number,
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('취소'),
        ),
        FilledButton(onPressed: _submit, child: Text(widget.confirmLabel)),
      ],
    );
  }
}
