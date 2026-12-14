import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tasklens/services/vision.dart';

class VisionSettings extends StatefulWidget {
  const VisionSettings({super.key});
  @override
  State<VisionSettings> createState() => _VisionSettingsState();
}

class _VisionSettingsState extends State<VisionSettings> {
  final _key = TextEditingController();
  static const provider = VisionProvider.deepseek;
  bool busy = true;
  bool reveal = false;
  Future<void> _paste() async {
    final value = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final text = value?.text?.trim();
    if (text == null ||
        text.isEmpty ||
        RegExp(r'\s').hasMatch(text) ||
        (!RegExp(r'^sk-[A-Za-z0-9_-]{12,}$').hasMatch(text))) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请先复制完整的 API Key')));
      return;
    }
    _key.text = text;
    await _save();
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
      final saved = await VisionConfig.profiles();
      if (!mounted) return;
      _key.text = saved.firstOrNull?.key ?? '';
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
    final model = provider.defaultModel;
    final key = _key.text.trim();
    if (!clear &&
        (model.isEmpty || key.isEmpty || RegExp(r'\s').hasMatch(key))) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请填写有效的 API Key')));
      return;
    }
    final config = VisionConfig(provider, model, key);
    setState(() => busy = true);
    try {
      if (clear) {
        await VisionConfig.clear();
      } else {
        await config.save();
      }
      if (mounted) Navigator.pop(context, !clear);
    } catch (_) {
      _error();
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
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
              const Text(
                'DeepSeek · deepseek-flash',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              const Text('复制测试人员分发的专属 Key，点击「粘贴并保存」。请勿转发密钥。'),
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
                    label: const Text('粘贴并保存'),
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
                '各服务分别保存，识别时只使用最后保存的服务。密钥存入设备安全存储。每次识别前需确认发送当前图片和本地时间，服务商可能收费。分享给手机 AI 无需密钥。',
              ),
              const SizedBox(height: 16),
              FilledButton(onPressed: () => _save(), child: const Text('保存配置')),
              TextButton(
                onPressed: () => _save(clear: true),
                child: const Text('清除全部服务配置和密钥'),
              ),
            ],
          ),
  );
}
