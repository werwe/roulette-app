import 'package:flutter_test/flutter_test.dart';
import 'package:marble_roulette_app/app_update.dart';

void main() {
  test('ABI 로 나눈 APK 의 versionCode 를 pubspec 빌드 번호로 맞춘다', () {
    expect(normalizeBuild('2002'), 2); // arm64 분할 APK
    expect(normalizeBuild('2'), 2); // 분할하지 않은 APK
    expect(normalizeBuild('x'), 0);
  });

  test('빌드 번호가 더 크면 새 버전', () {
    const latest = LatestVersion(
      versionName: '1.0.0',
      build: 3,
      url: 'https://e/x.apk',
    );
    expect(isNewer(latest, 2), isTrue);
    expect(isNewer(latest, 3), isFalse);
    expect(
      isNewer(const LatestVersion(versionName: '1', build: 9, url: ''), 2),
      isFalse,
    );
  });

  test('version.json 을 읽는다', () {
    final v = LatestVersion.fromJson({
      'versionName': '1.0.0',
      'build': 2,
      'url': 'https://u',
      'notes': ['a', 'b'],
      'publishedAt': '2026-12-01',
    });
    expect((v.build, v.notes.length, v.publishedAt), (2, 2, '2026-12-01'));
  });
}
