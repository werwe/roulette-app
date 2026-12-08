import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'roster.dart';

/// 이름으로 정해지는 구슬 색(같은 이름은 항상 같은 색).
Color marbleColor(String name) {
  var h = 0;
  for (final c in name.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return HSLColor.fromAHSL(1, (h % 360).toDouble(), 0.85, 0.68).toColor();
}

/// 명단 한 줄.
/// [구슬 아바타] [이름 · 나 / 기록 한 줄 · 면제권] [구슬 수 −n+] [참가 스위치]
/// - 이름 줄을 누르면 수정, 길게 눌러 끌면 순서 변경, 왼쪽으로 밀면 삭제
/// - 참가하지 않는 사람은 흐리게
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

  /// 게임 진행 중에는 면제권 버튼을 잠근다.
  final bool locked;
  final ValueChanged<bool> onToggle;
  final ValueChanged<int> onCount;
  final ValueChanged<bool> onExempt;
  final VoidCallback onTap;

  /// 로그인한 내 계정과 연결된 이름이면 "나" 표시를 붙인다.
  final bool isMe;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final on = item.participating;
    final muted = scheme.onSurfaceVariant;

    final meta = [
      if (item.streak > 0) '🔥 ${item.streak}연속',
      '당첨 ${item.wins}/${item.played}',
      if (item.exemptions > 0) '🎟️ ${item.exemptions}',
    ].join('  ·  ');

    Widget? exemptChip;
    if (item.exempt) {
      exemptChip = _SmallChip(
        label: '면제 중',
        icon: Icons.close,
        color: const Color(0xFFFFD86B),
        onTap: locked ? null : () => onExempt(false),
      );
    } else if (item.exemptions > 0 && item.enabled) {
      exemptChip = _SmallChip(
        label: '면제권 사용',
        color: const Color(0xFFFFD86B),
        onTap: locked ? null : () => onExempt(true),
      );
    }

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(
          children: [
            AnimatedOpacity(
              opacity: on ? 1 : 0.35,
              duration: const Duration(milliseconds: 150),
              child: MarbleAvatar(name: item.name, photoUrl: item.avatarUrl),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: AnimatedOpacity(
                opacity: on ? 1 : 0.55,
                duration: const Duration(milliseconds: 150),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            item.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (isMe) ...[
                          const SizedBox(width: 6),
                          _Tag(text: '나', color: scheme.primary),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(color: muted),
                    ),
                    if (exemptChip != null) ...[
                      const SizedBox(height: 6),
                      exemptChip,
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            _CountStepper(value: item.count, dim: !on, onChanged: onCount),
            Transform.scale(
              scale: 0.8,
              child: Switch(
                value: item.enabled && !item.exempt,
                // 면제 중에는 스위치 대신 "면제 중" 칩으로 취소한다.
                onChanged: item.exempt ? null : onToggle,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 이름 첫 글자가 들어간 구슬 모양 원. 사진이 있으면 구슬 색 테두리 안에 사진을 넣는다.
class MarbleAvatar extends StatelessWidget {
  const MarbleAvatar({
    super.key,
    required this.name,
    this.photoUrl,
    this.size = 38,
  });

  final String name;
  final String? photoUrl;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = marbleColor(name);
    final marble = _marble(c);
    final url = photoUrl;
    if (url == null || url.isEmpty) return marble;
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: c,
        boxShadow: [BoxShadow(color: c.withValues(alpha: 0.35), blurRadius: 8)],
      ),
      child: ClipOval(
        child: Image.network(
          url,
          fit: BoxFit.cover,
          // 불러오는 중이거나 실패하면 구슬을 그대로 보여준다.
          loadingBuilder: (_, child, progress) =>
              progress == null ? child : _marble(c, inner: true),
          errorBuilder: (_, _, _) => _marble(c, inner: true),
        ),
      ),
    );
  }

  Widget _marble(Color c, {bool inner = false}) {
    final initial = name.isEmpty ? '?' : String.fromCharCode(name.runes.first);
    return Container(
      width: inner ? null : size,
      height: inner ? null : size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          center: const Alignment(-0.35, -0.45),
          radius: 0.9,
          colors: [
            Color.lerp(c, Colors.white, 0.55)!,
            c,
            Color.lerp(c, Colors.black, 0.35)!,
          ],
          stops: const [0, 0.55, 1],
        ),
        boxShadow: inner
            ? null
            : [BoxShadow(color: c.withValues(alpha: 0.35), blurRadius: 8)],
      ),
      child: Text(
        initial.toUpperCase(),
        style: TextStyle(
          color: const Color(0xFF0B1424),
          fontWeight: FontWeight.w800,
          fontSize: size * 0.4,
        ),
      ),
    );
  }
}

class _CountStepper extends StatelessWidget {
  const _CountStepper({
    required this.value,
    required this.onChanged,
    this.dim = false,
  });

  final int value;
  final ValueChanged<int> onChanged;
  final bool dim;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget button(IconData icon, VoidCallback? onTap) => InkResponse(
      onTap: onTap,
      radius: 18,
      child: SizedBox(
        width: 30,
        height: 32,
        child: Icon(
          icon,
          size: 16,
          color: onTap == null
              ? scheme.onSurface.withValues(alpha: 0.25)
              : scheme.onSurfaceVariant,
        ),
      ),
    );
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          button(Icons.remove, value > 1 ? () => onChanged(value - 1) : null),
          SizedBox(
            width: 26,
            child: Text(
              '$value',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: dim
                    ? scheme.onSurface.withValues(alpha: 0.5)
                    : scheme.onSurface,
              ),
            ),
          ),
          button(Icons.add, () => onChanged(value + 1)),
        ],
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.18),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      text,
      style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w700),
    ),
  );
}

class _SmallChip extends StatelessWidget {
  const _SmallChip({
    required this.label,
    required this.color,
    this.icon,
    this.onTap,
  });

  final String label;
  final Color color;
  final IconData? icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: color.withValues(alpha: 0.14),
    shape: StadiumBorder(side: BorderSide(color: color.withValues(alpha: 0.5))),
    child: InkWell(
      customBorder: const StadiumBorder(),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '🎟️ $label',
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (icon != null) ...[
              const SizedBox(width: 4),
              Icon(icon, size: 14, color: color),
            ],
          ],
        ),
      ),
    ),
  );
}

/// 당첨 팝업: 게임과 같은 어두운 네온 톤의 카드.
/// - 빛나는 트로피 엠블럼, "당첨" 라벨, 큰 당첨자 이름, 연속 배지
/// - 3연속(면제권 발급)이면 큰 면제권 아이콘과 한 줄 안내만 보여 준다
/// 당첨 팝업을 누구 기준으로 띄울지(호스트·세션 화면·웹이 같은 규칙을 쓴다).
/// 내 이름이 있으면: 내가 걸리면 true(축하), 다른 사람이면 false(결과 안내).
/// 내 이름이 없으면 null(누가 걸렸든 축하).
bool? winnerIsMe(String? myName, String winnerName) =>
    myName == null ? null : myName == winnerName;

class WinnerDialog extends StatelessWidget {
  const WinnerDialog({super.key, required this.outcome, this.isMe});

  final RoundOutcome outcome;

  /// 참가자 화면에서: 내가 당첨이면 true(축하), 다른 사람이면 false(결과 안내).
  /// 호스트 화면은 null(누가 걸렸든 축하).
  final bool? isMe;

  static const _neon = Color(0xFF5FF6FF);
  static const _gold = Color(0xFFFFD86B);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final issued = outcome.exemptionIssued;
    final inRoster = outcome.winner != null;
    final other = isMe == false;
    final accent = other
        ? Colors.white.withValues(alpha: 0.7)
        : (issued ? _gold : _neon);

    final dialog = Dialog(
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
                icon: other
                    ? Icons.campaign_rounded
                    : (issued ? null : Icons.emoji_events_rounded),
              ),
              const SizedBox(height: 14),
              Text(
                switch (isMe) {
                  true => '내가 당첨',
                  false => '이번 당첨',
                  null => '당첨',
                },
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
                  other
                      ? '$streakForExemption연속이라 면제권을 받았어요'
                      : '$streakForExemption연속 이시네요, 면제권을 넣어드렸어요',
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
    if (other) return dialog;
    // 축하 폭죽: 게임 화면의 폭죽은 팝업에 가려지므로 팝업 위에 함께 터뜨린다(터치는 통과).
    return Stack(
      children: [
        dialog,
        Positioned.fill(
          child: IgnorePointer(
            child: Fireworks(colors: issued ? _goldBurst : _neonBurst),
          ),
        ),
      ],
    );
  }

  static const _neonBurst = [
    Color(0xFF5FF6FF),
    Color(0xFFFF6BD6),
    Color(0xFFFFD86B),
    Color(0xFF8BFF8B),
    Colors.white,
  ];
  static const _goldBurst = [
    Color(0xFFFFD86B),
    Color(0xFFFFB347),
    Color(0xFFFFF3C4),
    Color(0xFF5FF6FF),
    Colors.white,
  ];
}

/// 화면 위쪽 여기저기서 터지는 폭죽. 약 3초 동안 다섯 번 터지고 사라진다.
class Fireworks extends StatefulWidget {
  const Fireworks({super.key, required this.colors});

  final List<Color> colors;

  @override
  State<Fireworks> createState() => _FireworksState();
}

class _FireworksState extends State<Fireworks>
    with SingleTickerProviderStateMixin {
  static const _duration = Duration(milliseconds: 3200);
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: _duration,
  )..forward();
  late final List<_Burst> _bursts = _makeBursts();

  List<_Burst> _makeBursts() {
    final r = Random();
    return List.generate(5, (i) {
      final color = widget.colors[i % widget.colors.length];
      return _Burst(
        start: i * 0.13 + r.nextDouble() * 0.05,
        // 화면 비율 좌표(0~1). 팝업 둘레와 위쪽에서 터진다.
        center: Offset(
          0.15 + r.nextDouble() * 0.7,
          0.12 + r.nextDouble() * 0.4,
        ),
        sparks: List.generate(36, (k) {
          final a = k / 36 * 2 * pi + r.nextDouble() * 0.2;
          final speed = 140 + r.nextDouble() * 110;
          return _Spark(
            Offset(cos(a), sin(a)) * speed,
            r.nextBool()
                ? color
                : widget.colors[r.nextInt(widget.colors.length)],
          );
        }),
      );
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    builder: (_, _) => CustomPaint(
      painter: _FireworksPainter(_bursts, _c.value, _duration),
      size: Size.infinite,
    ),
  );
}

class _Burst {
  const _Burst({
    required this.start,
    required this.center,
    required this.sparks,
  });
  final double start;
  final Offset center;
  final List<_Spark> sparks;
}

class _Spark {
  const _Spark(this.velocity, this.color);
  final Offset velocity;
  final Color color;
}

class _FireworksPainter extends CustomPainter {
  _FireworksPainter(this.bursts, this.t, this.duration);

  final List<_Burst> bursts;
  final double t;
  final Duration duration;

  static const _life = 1.3; // 초

  @override
  void paint(Canvas canvas, Size size) {
    final total = duration.inMilliseconds / 1000;
    final now = t * total;
    final paint = Paint()..style = PaintingStyle.fill;
    for (final b in bursts) {
      final age = now - b.start * total;
      if (age < 0 || age > _life) continue;
      final p = age / _life;
      final center = Offset(
        b.center.dx * size.width,
        b.center.dy * size.height,
      );
      final fade = (1 - p).clamp(0.0, 1.0);
      // 터지는 순간의 섬광
      if (p < 0.15) {
        paint.color = Colors.white.withValues(alpha: (1 - p / 0.15) * 0.8);
        canvas.drawCircle(center, 18 * (1 - p / 0.15) + 4, paint);
      }
      for (final s in b.sparks) {
        // 바깥으로 퍼지며 느려지고, 중력으로 처진다.
        final spread = 1 - pow(1 - p, 3).toDouble();
        final pos = center + s.velocity * spread + Offset(0, 90 * p * p);
        paint.color = s.color.withValues(alpha: fade);
        canvas.drawCircle(pos, 2.6 * fade + 0.8, paint);
        // 꼬리
        final tail =
            center + s.velocity * (spread * 0.86) + Offset(0, 90 * p * p);
        canvas.drawLine(
          tail,
          pos,
          Paint()
            ..color = s.color.withValues(alpha: fade * 0.5)
            ..strokeWidth = 1.6 * fade + 0.4,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_FireworksPainter old) => old.t != t;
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
