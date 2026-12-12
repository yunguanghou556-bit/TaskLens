import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tasklens/services/vision.dart';

class VisionSettings extends StatefulWidget {
  const VisionSettings({super.key});
  @override
  State<VisionSettings> createState() => _VisionSettingsState();
}

class _VisionSettingsState extends State<VisionSettings> {
  final _model = TextEditingController();
  final _key = TextEditingController();
  VisionProvider provider = VisionProvider.doubao;
  bool busy = true;
  bool reveal = false;
  Future<void> _paste() async {
    final value = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final text = value?.text?.trim();
    if (text == null || text.isEmpty) return;
    _key.text = text;
  }

  Future<void> _copy() async {
    if (_key.text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: _key.text.trim()));
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('密钥已复制，请勿分享给他人')));
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final current = await VisionConfig.load();
      if (!mounted) return;
      if (current != null) {
        provider = current.provider;
        _model.text = current.model;
        _key.text = current.key;
      }
    } catch (_) {
      _error();
    }
    if (mounted) setState(() => busy = false);
  }

  void _error() {
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('设备安全存储不可用，请稍后重试')));
    }
  }

  Future<void> _save({bool clear = false}) async {
    final model = _model.text.trim();
    final key = _key.text.trim();
    if (!clear &&
        (model.isEmpty || key.isEmpty || RegExp(r'\s').hasMatch(key))) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请填写模型 ID 和有效的 API Key')));
      return;
    }
    setState(() => busy = true);
    try {
      if (clear) {
        await VisionConfig.clear();
      } else {
        await VisionConfig(provider, model, key).save();
      }
      if (mounted) Navigator.pop(context, !clear);
    } catch (_) {
      _error();
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    _model.dispose();
    _key.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('AI 截图识别')),
    body: busy
        ? const Center(child: CircularProgressIndicator())
        : ListView(
            padding: const EdgeInsets.all(20),
            children: [
              SegmentedButton<VisionProvider>(
                segments: [
                  for (final p in VisionProvider.values)
                    ButtonSegment(value: p, label: Text(p.label)),
                ],
                selected: {provider},
                onSelectionChanged: (values) {
                  if (values.first == provider) return;
                  setState(() {
                    provider = values.first;
                    _model.text = provider.defaultModel;
                    _key.clear();
                  });
                },
              ),
              const SizedBox(height: 20),
              Text(
                provider == VisionProvider.doubao
                    ? '在火山方舟控制台开通支持图片的豆包模型，复制模型 ID 或接入点 ID 和 API Key。'
                    : '在 DeepSeek 开放平台创建 API Key，默认使用 deepseek-flash 识图。',
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _model,
                decoration: const InputDecoration(labelText: '视觉模型 ID 或接入点 ID'),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _key,
                obscureText: !reveal,
                enableSuggestions: false,
                autocorrect: false,
                decoration: InputDecoration(
                  labelText: 'API Key',
                  suffixIcon: IconButton(
                    tooltip: reveal ? '隐藏密钥' : '显示密钥',
                    onPressed: () => setState(() => reveal = !reveal),
                    icon: Icon(
                      reveal ? Icons.visibility_off : Icons.visibility,
                    ),
                  ),
                ),
              ),
              Wrap(
                children: [
                  TextButton.icon(
                    onPressed: _paste,
                    icon: const Icon(Icons.content_paste),
                    label: const Text('粘贴密钥'),
                  ),
                  TextButton.icon(
                    onPressed: _copy,
                    icon: const Icon(Icons.copy),
                    label: const Text('复制密钥'),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const Text(
                '仅保留一组配置，保存会替换旧配置。密钥存入设备安全存储。每次识别前需确认发送当前图片和本地时间，服务商可能收费。分享给手机 AI 无需密钥。',
              ),
              const SizedBox(height: 16),
              FilledButton(onPressed: () => _save(), child: const Text('保存配置')),
              TextButton(
                onPressed: () => _save(clear: true),
                child: const Text('清除配置和密钥'),
              ),
            ],
          ),
  );
}
