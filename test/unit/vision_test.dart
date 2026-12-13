import 'package:flutter_test/flutter_test.dart';
import 'package:tasklens/services/vision.dart';
import 'package:tasklens/domain/entities/ocr_models.dart';
import 'package:tasklens/domain/services/batch_parser.dart';

void main() {
  test('未开通云端时免配置，本机识别缺日期默认一天后', () {
    expect(VisionConfig.managed(url: ''), isNull);
    expect(VisionConfig.managed(url: 'http://example.com'), isNull);
    final builtIn = VisionConfig.managed(url: 'https://example.com/v1')!;
    expect(
      builtIn.endpoint.toString(),
      'https://example.com/v1/chat/completions',
    );
    expect(builtIn.key, isEmpty);
    const doc = OcrDocument(
      fullText: '提交实验报告',
      blocks: [],
      durationMs: 1,
      engineId: 'test',
    );
    final item = BatchParser.automatic(
      doc,
      nowLocal: DateTime(2026, 12, 13, 9),
    ).single;
    expect(item.title, contains('实验报告'));
    expect(item.deadline, DateTime(2026, 12, 14, 9));
  });
  test('本机识别多条考试和考场', () {
    const doc = OcrDocument(
      fullText:
          '大学物理\n博2-B203\n2027-01-09 19:00-20:40\n数字逻辑\n博1-B101\n2027-01-10 09:00-10:30',
      blocks: [],
      durationMs: 1,
      engineId: 'test',
    );
    expect(BatchParser.automatic(doc).map((e) => e.title), ['大学物理', '数字逻辑']);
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
  test('网关只接受 HTTPS，统一拼接路径，支持自动视觉路由', () {
    for (final suffix in ['', '/v1/', '/v1/chat/completions']) {
      final config = VisionConfig(
        VisionProvider.gateway,
        'auto',
        'test',
        baseUrl: 'https://example.com/proxy$suffix',
      );
      expect(
        config.endpoint.toString(),
        'https://example.com/proxy/v1/chat/completions',
      );
      final body = config.requestBody('test', 'data:image/png;base64,AA==');
      expect(body['model'], 'auto');
      expect(body.containsKey('thinking'), false);
      expect(body['messages'].toString(), contains('image_url'));
      expect(VisionConfig.decode(config.record).endpoint, config.endpoint);
    }
    for (final url in [
      '',
      'http://example.com',
      'https://user@host',
      'https://host?key=x',
      'https://host#x',
    ]) {
      expect(
        () => VisionConfig(
          VisionProvider.gateway,
          'auto',
          'test',
          baseUrl: url,
        ).endpoint,
        throwsFormatException,
      );
    }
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
  test('离线识别剔除独立倒计时行', () {
    const doc = OcrDocument(
      fullText: '数字逻辑与数字系统设计\n剩余\n1 天\n博1-B101 2026-12-13(19:00-20:40)',
      blocks: [],
      durationMs: 0,
      engineId: 'test',
    );
    expect(BatchParser.parse(doc).single.title, '数字逻辑与数字系统设计');
  });
}
