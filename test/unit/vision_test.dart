import 'package:flutter_test/flutter_test.dart';
import 'package:tasklens/services/vision.dart';

void main() {
  test('升级时跳过已停用的网关，保留独立的 DeepSeek 配置', () {
    final saved = VisionConfig.availableProfiles({
      'provider': 'gateway',
      'key': 'unused',
      'others': [
        {'provider': 'deepseek', 'model': 'deepseek-flash', 'key': 'test'},
      ],
    });
    expect(saved.single.provider, VisionProvider.deepseek);
    expect(saved.single.key, 'test');
  });

  test('旧配置仍可用，免费入口不允许替换成付费模型', () {
    final old = VisionConfig.decode({
      'provider': 'deepseek',
      'model': 'deepseek-flash',
      'key': 'test',
    });
    expect(old.endpoint.host, 'api.deepseek.com');
    const glm = VisionConfig(VisionProvider.glm, 'glm-4.6v-flashx', 'test');
    expect(glm.endpoint.host, 'open.bigmodel.cn');
    expect(
      glm.requestBody('test', 'data:image/png;base64,AA==')['model'],
      'glm-4.6v-flash',
    );
  });
  test('AI 识别按开考时间、日期或 24 小时默认值生成待核对任务', () {
    final now = DateTime(2026, 12, 12, 21, 18);
    final entries = parseTasks(
      '''{"tasks":[{"title":"剩余"},{"title":"数字逻辑","deadline":"2026-12-13 19:00","notes":"博1-B101 结束 20:40"},{"title":"报告","deadline":null},{"title":"阅读","deadline":"2026-12-18"},{"title":"无效日期","deadline":"2027-02-30"}]}''',
      now,
    );
    expect(entries.length, 4);
    expect(entries.first.deadline, DateTime(2026, 12, 13, 19));
    expect(entries.first.notes, contains('20:40'));
    expect(entries[1].deadline, now.add(const Duration(days: 1)));
    expect(entries[2].deadline, DateTime(2026, 12, 18, 23, 59));
    expect(entries.last.timeHint, isNotNull);
  });
}
