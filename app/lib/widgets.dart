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

/// 당첨 팝업: 게임과 같은 어두운 네온 톤의 카드.
/// - 빛나는 트로피 엠블럼, "당첨" 라벨, 큰 당첨자 이름, 연속 배지
/// - 3연속(면제권 발급)이면 큰 면제권 아이콘과 한 줄 안내만 보여 준다
class WinnerDialog extends StatelessWidget {
  const WinnerDialog({super.key, required this.outcome});

  final RoundOutcome outcome;

  static const _neon = Color(0xFF5FF6FF);
  static const _gold = Color(0xFFFFD86B);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final issued = outcome.exemptionIssued;
    final inRoster = outcome.winner != null;
    final accent = issued ? _gold : _neon;

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 36),
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0.85, end: 1),
        duration: const Duration(milliseconds: 380),
        curve: Curves.easeOutBack,
        builder: (context, scale, child) => Transform.scale(
          scale: scale,
          child: Opacity(
            opacity: ((scale - 0.85) / 0.15).clamp(0, 1),
            child: child,
          ),
        ),
        child: Container(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            gradient: const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF13284A), Color(0xFF070D1C)],
            ),
            border: Border.all(
              color: accent.withValues(alpha: 0.55),
              width: 1.5,
            ),
            boxShadow: [
              BoxShadow(
                color: accent.withValues(alpha: 0.28),
                blurRadius: 32,
                spreadRadius: 1,
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _Emblem(
                color: accent,
                icon: issued ? null : Icons.emoji_events_rounded,
              ),
              const SizedBox(height: 14),
              Text(
                '당첨',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: accent,
                  letterSpacing: 6,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  outcome.winnerName,
                  maxLines: 1,
                  style: theme.textTheme.displaySmall?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              if (issued)
                Text(
                  '$streakForExemption연속 이시네요, 면제권을 넣어드렸어요',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: Colors.white.withValues(alpha: 0.9),
                    height: 1.4,
                  ),
                )
              else if (inRoster && outcome.streak > 0)
                _Pill(text: '🔥 ${outcome.streak}연속', color: accent)
              else if (!inRoster)
                Text(
                  '명단에 없는 이름이에요',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: Colors.white54,
                  ),
                ),
              const SizedBox(height: 22),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: const Color(0xFF04121A),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    textStyle: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  onPressed: () => Navigator.pop(context),
                  child: const Text('확인'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 빛나는 원형 엠블럼. icon 이 없으면 큰 면제권(🎟️)을 보여 준다.
class _Emblem extends StatelessWidget {
  const _Emblem({required this.color, this.icon});

  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final big = icon == null;
    final size = big ? 112.0 : 88.0;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: [
            color.withValues(alpha: 0.35),
            color.withValues(alpha: 0.06),
          ],
        ),
        border: Border.all(color: color.withValues(alpha: 0.7), width: 2),
        boxShadow: [
          BoxShadow(color: color.withValues(alpha: 0.45), blurRadius: 28),
        ],
      ),
      alignment: Alignment.center,
      child: big
          ? const Text('🎟️', style: TextStyle(fontSize: 60))
          : Icon(icon, size: 48, color: color),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(999),
      border: Border.all(color: color.withValues(alpha: 0.45)),
    ),
    child: Text(
      text,
      style: TextStyle(color: color, fontWeight: FontWeight.w700),
    ),
  );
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
