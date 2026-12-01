import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

/// 최신 버전 정보: Firebase Hosting 의 version.json (hosting/version.json).
/// 새 APK 를 GitHub Release 에 올린 뒤 이 파일의 build 를 올려 배포한다.
/// 개발 중에는 --dart-define=VERSION_URL=... 로 다른 파일을 볼 수 있다.
const latestVersionUrl = String.fromEnvironment(
  'VERSION_URL',
  defaultValue: 'https://werwe-hangari.web.app/version.json',
);

/// version.json 내용.
class LatestVersion {
  const LatestVersion({
    required this.versionName,
    required this.build,
    required this.url,
    this.notes = const [],
    this.publishedAt,
  });

  final String versionName;
  final int build;
  final String url;
  final List<String> notes;
  final String? publishedAt;

  factory LatestVersion.fromJson(Map<String, dynamic> j) => LatestVersion(
    versionName: j['versionName'] as String? ?? '',
    build: (j['build'] as num?)?.toInt() ?? 0,
    url: j['url'] as String? ?? '',
    notes: [for (final n in (j['notes'] as List?) ?? const []) '$n'],
    publishedAt: j['publishedAt'] as String?,
  );
}

/// 설치된 앱의 빌드 번호를 pubspec 의 빌드 번호로 맞춘다.
/// ABI 별로 나눈 APK 는 versionCode 에 ABI 값(arm64 = 2000)이 더해지므로 1000 으로 나눈 나머지를 쓴다.
int normalizeBuild(String buildNumber) {
  final n = int.tryParse(buildNumber) ?? 0;
  return n >= 1000 ? n % 1000 : n;
}

bool isNewer(LatestVersion latest, int currentBuild) =>
    latest.build > currentBuild && latest.url.isNotEmpty;

Future<LatestVersion> fetchLatestVersion() async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    final req = await client.getUrl(
      Uri.parse('$latestVersionUrl?t=${DateTime.now().millisecondsSinceEpoch}'),
    );
    final res = await req.close().timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) {
      throw HttpException('버전 정보를 받지 못했습니다 (${res.statusCode})');
    }
    final body = await res.transform(utf8.decoder).join();
    return LatestVersion.fromJson(jsonDecode(body) as Map<String, dynamic>);
  } finally {
    client.close(force: true);
  }
}

/// 앱 정보 화면(바텀 시트): 현재 버전, 업데이트 확인, 오픈소스 라이선스.
class AppInfoSheet extends StatefulWidget {
  const AppInfoSheet({super.key});

  static Future<void> show(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => const AppInfoSheet(),
  );

  @override
  State<AppInfoSheet> createState() => _AppInfoSheetState();
}

enum _CheckState { idle, checking, upToDate, available, failed }

class _AppInfoSheetState extends State<AppInfoSheet> {
  PackageInfo? _info;
  _CheckState _state = _CheckState.idle;
  LatestVersion? _latest;
  String? _error;

  int get _currentBuild => normalizeBuild(_info?.buildNumber ?? '0');

  @override
  void initState() {
    super.initState();
    PackageInfo.fromPlatform().then((i) {
      if (mounted) setState(() => _info = i);
    });
  }

  Future<void> _check() async {
    setState(() {
      _state = _CheckState.checking;
      _error = null;
    });
    try {
      final latest = await fetchLatestVersion();
      if (!mounted) return;
      setState(() {
        _latest = latest;
        _state = isNewer(latest, _currentBuild)
            ? _CheckState.available
            : _CheckState.upToDate;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _state = _CheckState.failed;
        _error = e is SocketException ? '인터넷에 연결되어 있지 않습니다' : '$e';
      });
    }
  }

  Future<void> _download() async {
    final url = _latest?.url;
    if (url == null || url.isEmpty) return;
    final ok = await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    );
    if (!ok && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('브라우저를 열지 못했습니다')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final info = _info;
    final version = info == null
        ? '확인 중…'
        : '${info.version} (빌드 $_currentBuild)';

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.asset(
                  'assets/icon/icon_256.png',
                  width: 48,
                  height: 48,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('구슬항아리', style: theme.textTheme.titleLarge),
                    Text('현재 버전 $version', style: theme.textTheme.bodyMedium),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          _updateSection(theme),
          const Divider(height: 32),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.description_outlined),
            title: const Text('오픈소스 라이선스'),
            subtitle: const Text('Based on Marble Roulette by lazygyu (MIT)'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showLicensePage(
              context: context,
              applicationName: '구슬항아리',
              applicationVersion: info?.version,
              applicationLegalese:
                  'Based on Marble Roulette by lazygyu (MIT License).',
            ),
          ),
        ],
      ),
    );
  }

  Widget _updateSection(ThemeData theme) {
    // 업데이트 파일(version.json 의 url)은 Android APK 다. iOS 는 TestFlight/App Store 로 받는다.
    if (Theme.of(context).platform == TargetPlatform.iOS) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(14),
        ),
        child: const Row(
          children: [
            Icon(Icons.info_outline),
            SizedBox(width: 10),
            Expanded(child: Text('iPhone 은 TestFlight 또는 App Store 에서 업데이트해요')),
          ],
        ),
      );
    }
    switch (_state) {
      case _CheckState.idle:
      case _CheckState.failed:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FilledButton.tonalIcon(
              onPressed: _info == null ? null : _check,
              icon: const Icon(Icons.system_update_alt),
              label: const Text('업데이트 확인'),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
            ],
          ],
        );
      case _CheckState.checking:
        return const Center(
          child: Padding(
            padding: EdgeInsets.all(8),
            child: CircularProgressIndicator(),
          ),
        );
      case _CheckState.upToDate:
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(14),
          ),
          child: const Row(
            children: [
              Icon(Icons.check_circle, color: Colors.tealAccent),
              SizedBox(width: 10),
              Expanded(child: Text('최신 버전이에요')),
            ],
          ),
        );
      case _CheckState.available:
        final latest = _latest!;
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: theme.colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '새 버전이 있어요',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                [
                  '${latest.versionName} (빌드 ${latest.build})',
                  if (latest.publishedAt != null) latest.publishedAt!,
                ].join(' · '),
                style: theme.textTheme.bodySmall,
              ),
              if (latest.notes.isNotEmpty) ...[
                const SizedBox(height: 10),
                for (final n in latest.notes)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text('• $n'),
                  ),
              ],
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _download,
                  icon: const Icon(Icons.download),
                  label: const Text('다운로드'),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '받은 파일을 열어 설치하면 업데이트돼요. 명단과 기록은 그대로 남아요.',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        );
    }
  }
}
