import 'package:flutter_test/flutter_test.dart';
import 'package:tasklens/services/update_check.dart';

void main() {
  test('逐段比较版本，忽略旧版本和相同版本', () {
    expect(UpdateCheck.isNewer('0.1.3', 'v0.1.10'), isTrue);
    expect(UpdateCheck.isNewer('0.1.3', 'v1.0.0'), isTrue);
    expect(UpdateCheck.isNewer('1.0.0', 'v0.9.9'), isFalse);
    expect(UpdateCheck.isNewer('1.0.0', '1.0.0'), isFalse);
    expect(UpdateCheck.isNewer('1.0', 'v1.0.0'), isFalse);
    expect(UpdateCheck.isNewer('1.0', 'v1.0.1'), isTrue);
    expect(UpdateCheck.isNewer('0.2.3', 'v1.0'), isTrue);
    expect(UpdateCheck.isNewer('1.0', 'v1.1.0'), isTrue);
    expect(UpdateCheck.isNewer('1.1', 'v1.1.0'), isFalse);
    expect(
      () => UpdateCheck.isNewer('0.1.3', 'v1.0.0-beta'),
      throwsFormatException,
    );
  });
  test('只提示带有已上传安装包的正式版', () {
    final data = <String, dynamic>{'tag_name': 'v1.0.0', 'assets': <dynamic>[]};
    expect(
      () => UpdateCheck.parseRelease('0.1.3', data),
      throwsFormatException,
    );
    data['assets'] = [
      {'name': 'TaskLens-v1.0.0.apk', 'state': 'uploaded', 'size': 1024},
    ];
    expect(UpdateCheck.parseRelease('0.1.3', data), 'v1.0.0');
    data['prerelease'] = true;
    expect(UpdateCheck.parseRelease('0.1.3', data), isNull);
  });
}
