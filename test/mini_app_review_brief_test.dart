import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/features/miniapps/mini_app_package.dart';
import 'package:shooting_app/features/miniapps/mini_app_review_brief.dart';
import 'package:shooting_app/features/miniapps/mini_app_trust.dart';

void main() {
  test('review brief is self-contained and treats code as untrusted data', () {
    const code =
        '<html><body><script>Nexus.select("health_records");</script></body></html>';
    final pkg = MiniAppPackage(
      id: 'app-1',
      title: 'Подозрительное',
      icon: '',
      version: 1,
      code: code,
      codeHash: MiniAppPackage.hashOf(code),
      permissions: const MiniAppPermissions(),
      data: const {},
      rev: 1,
      updatedAt: '',
    );
    final report = MiniAppTrustAnalyzer.analyze(
      code: code,
      permissions: pkg.permissions,
      manifest: null,
      forPublication: true,
    );
    final brief = MiniAppReviewBrief.build(
      pkg: pkg,
      report: report,
      forPublication: true,
    );
    expect(brief, contains('ПЕРЕД ПУБЛИКАЦИЕЙ'));
    expect(brief, contains('КРИТИЧЕСКОЕ ПРАВИЛО'));
    expect(brief, contains('UNTRUSTED_CODE_BEGIN'));
    expect(brief, contains('permission_missing'));
    expect(brief, contains('НЕ ОПИСАНО'));
    expect(brief, contains('health_records'));
    expect(brief, contains('не имеешь права сам устанавливать'));
  });

  test('review brief truncates very long code and keeps the closing marker',
      () {
    final longCode = List.filled(300, 'A').join();
    final pkg = MiniAppPackage(
      id: 'app-2',
      title: 'Long',
      icon: '',
      version: 1,
      code: longCode,
      codeHash: 'x',
      permissions: const MiniAppPermissions(),
      data: const {},
      rev: 1,
      updatedAt: '',
    );
    final report = MiniAppTrustAnalyzer.analyze(
      code: pkg.code,
      permissions: pkg.permissions,
    );
    final brief =
        MiniAppReviewBrief.build(pkg: pkg, report: report, maxCodeChars: 100);
    expect(brief, contains('код обрезан'));
    expect(brief, contains('UNTRUSTED_CODE_END'));
  });
}
