import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:zhique_core/zhique_core.dart';

import '../main.dart';
import '../state/app_state.dart';
import 'theme.dart';

class ModelsPage extends StatelessWidget {
  const ModelsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = ZhiqueScope.of(context);
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('AI 模型'),
        backgroundColor: Colors.transparent,
        actions: [
          IconButton(
            tooltip: '添加模型',
            onPressed: () => _edit(context, state, null),
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SectionCard(
            title: '说明',
            child: Text(
              '每个任务可独立选择 OCR / 解题 / 评分 / 复核模型。API Key 保存在系统安全存储中，'
              '不会写入数据库、日志或备份文件。若模型不支持图片、联网搜索或深度思考，'
              '智阅会明确提示，不会伪造功能。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          const SizedBox(height: 12),
          if (state.models.isEmpty)
            const EmptyHint(icon: Icons.smart_toy_outlined, text: '还没有配置模型，点击右上角添加')
          else
            for (final m in state.models)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: SectionCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(m.displayName,
                                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                                Text('${m.provider.label} · ${m.modelId}',
                                    style: Theme.of(context).textTheme.bodySmall),
                              ],
                            ),
                          ),
                          if (m.isDefault)
                            const Chip(label: Text('默认'), visualDensity: VisualDensity.compact),
                          Switch(
                            value: m.enabled,
                            onChanged: (v) async {
                              await state.saveModel(m.copyWith(enabled: v));
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          Chip(
                            label: Text(m.capabilities.vision ? '图片输入' : '无图片输入'),
                            visualDensity: VisualDensity.compact,
                          ),
                          Chip(
                            label: Text(m.capabilities.nativeSearch ? '原生联网' : '无联网'),
                            visualDensity: VisualDensity.compact,
                          ),
                          for (final t in m.capabilities.thinkingLevels)
                            Chip(label: Text(t.label), visualDensity: VisualDensity.compact),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        children: [
                          TextButton.icon(
                            onPressed: () => _test(context, state, m),
                            icon: const Icon(Icons.wifi_tethering, size: 18),
                            label: const Text('连接测试'),
                          ),
                          TextButton.icon(
                            onPressed: () => _edit(context, state, m),
                            icon: const Icon(Icons.edit_outlined, size: 18),
                            label: const Text('编辑'),
                          ),
                          TextButton.icon(
                            onPressed: () async {
                              final ok = await showDialog<bool>(
                                context: context,
                                builder: (context) => AlertDialog(
                                  title: const Text('删除模型'),
                                  content: Text('确定删除“${m.displayName}”吗？对应的 API Key 也会一并清除。'),
                                  actions: [
                                    TextButton(
                                        onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
                                    FilledButton(
                                        onPressed: () => Navigator.pop(context, true), child: const Text('删除')),
                                  ],
                                ),
                              );
                              if (ok == true) await state.deleteModel(m.id);
                            },
                            icon: const Icon(Icons.delete_outline, size: 18),
                            label: const Text('删除'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
        ],
      ),
    );
  }

  Future<void> _test(BuildContext context, AppState state, AiModelConfig model) async {
    final result = await state.testModel(model);
    if (!context.mounted) return;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(result.ok ? '连接成功' : '连接失败'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(result.message),
            if (result.ok) ...[
              const SizedBox(height: 8),
              Text('耗时 ${result.latencyMs} 毫秒'),
              if (result.reply.isNotEmpty) Text('模型回复：${result.reply}'),
            ],
          ],
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('关闭'))],
      ),
    );
  }

  Future<void> _edit(BuildContext context, AppState state, AiModelConfig? existing) async {
    final result = await showDialog<({AiModelConfig model, String apiKey})>(
      context: context,
      builder: (context) => _ModelEditor(existing: existing),
    );
    if (result == null) return;
    await state.saveModel(result.model, apiKey: result.apiKey);
  }
}

class _ModelEditor extends StatefulWidget {
  const _ModelEditor({this.existing});
  final AiModelConfig? existing;

  @override
  State<_ModelEditor> createState() => _ModelEditorState();
}

class _ModelEditorState extends State<_ModelEditor> {
  late ProviderKind _provider;
  late TextEditingController _name;
  late TextEditingController _baseUrl;
  late TextEditingController _modelId;
  late TextEditingController _apiKey;
  late TextEditingController _timeout;
  late TextEditingController _retries;
  late TextEditingController _reasoningModel;
  late bool _vision;
  late bool _search;
  late bool _jsonMode;
  late Set<ThinkingLevel> _levels;
  late Set<ModelPurpose> _purposes;
  late bool _enabled;
  late bool _isDefault;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _provider = e?.provider ?? ProviderKind.openai;
    _name = TextEditingController(text: e?.displayName ?? 'OpenAI GPT-4o');
    _baseUrl = TextEditingController(text: e?.baseUrl ?? ProviderKind.openai.defaultBaseUrl);
    _modelId = TextEditingController(text: e?.modelId ?? 'gpt-4o');
    _apiKey = TextEditingController();
    _timeout = TextEditingController(text: '${(e?.timeoutMs ?? 120000) ~/ 1000}');
    _retries = TextEditingController(text: '${e?.maxRetries ?? 2}');
    _reasoningModel = TextEditingController(text: e?.reasoningModelId ?? '');
    final caps = e?.capabilities ?? ProviderTemplates.defaults(ProviderKind.openai, 'gpt-4o');
    _vision = caps.vision;
    _search = caps.nativeSearch;
    _jsonMode = caps.jsonMode;
    _levels = {...caps.thinkingLevels};
    _purposes = {...(e?.purposes ?? {ModelPurpose.subjectiveGrading})};
    _enabled = e?.enabled ?? true;
    _isDefault = e?.isDefault ?? false;
  }

  @override
  void dispose() {
    for (final c in [_name, _baseUrl, _modelId, _apiKey, _timeout, _retries, _reasoningModel]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existing == null ? '添加模型' : '编辑模型'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DropdownButtonFormField<ProviderKind>(
                value: _provider,
                decoration: const InputDecoration(labelText: '服务商模板'),
                items: [
                  for (final p in ProviderKind.values) DropdownMenuItem(value: p, child: Text(p.label)),
                ],
                onChanged: (p) {
                  if (p == null) return;
                  setState(() {
                    _provider = p;
                    _baseUrl.text = p.defaultBaseUrl;
                    final caps = ProviderTemplates.defaults(p, _modelId.text.trim());
                    _vision = caps.vision;
                    _search = caps.nativeSearch;
                    _jsonMode = caps.jsonMode;
                    _levels = {...caps.thinkingLevels};
                  });
                },
              ),
              const SizedBox(height: 10),
              TextField(controller: _name, decoration: const InputDecoration(labelText: '显示名称')),
              const SizedBox(height: 10),
              TextField(controller: _baseUrl, decoration: const InputDecoration(labelText: 'API Base URL')),
              const SizedBox(height: 10),
              TextField(controller: _modelId, decoration: const InputDecoration(labelText: 'Model ID')),
              const SizedBox(height: 10),
              TextField(
                controller: _apiKey,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: 'API Key',
                  hintText: widget.existing == null ? '必填' : '留空表示不修改已保存的 Key',
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _timeout,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: '超时（秒）'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _retries,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: '重试次数'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _reasoningModel,
                decoration: const InputDecoration(
                  labelText: '推理模型 ID（可选）',
                  hintText: '用于把“深度思考”切换到该模型，如 deepseek-reasoner',
                ),
              ),
              const SizedBox(height: 6),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('支持图片输入（多模态）'),
                value: _vision,
                onChanged: (v) => setState(() => _vision = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('支持原生联网搜索'),
                value: _search,
                onChanged: (v) => setState(() => _search = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('支持 JSON 输出模式'),
                value: _jsonMode,
                onChanged: (v) => setState(() => _jsonMode = v),
              ),
              const SizedBox(height: 4),
              const Text('可用思考强度'),
              Wrap(
                spacing: 8,
                children: [
                  for (final t in ThinkingLevel.values)
                    FilterChip(
                      label: Text(t.label),
                      selected: _levels.contains(t),
                      onSelected: (v) => setState(() {
                        if (v) {
                          _levels.add(t);
                        } else {
                          _levels.remove(t);
                        }
                      }),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              const Text('模型用途'),
              Wrap(
                spacing: 8,
                children: [
                  for (final p in ModelPurpose.values)
                    FilterChip(
                      label: Text(p.label),
                      selected: _purposes.contains(p),
                      onSelected: (v) => setState(() {
                        if (v) {
                          _purposes.add(p);
                        } else {
                          _purposes.remove(p);
                        }
                      }),
                    ),
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('启用'),
                value: _enabled,
                onChanged: (v) => setState(() => _enabled = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('设为默认模型'),
                value: _isDefault,
                onChanged: (v) => setState(() => _isDefault = v),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(
          onPressed: () {
            final model = AiModelConfig(
              id: widget.existing?.id ?? 'model-${DateTime.now().microsecondsSinceEpoch}',
              displayName: _name.text.trim().isEmpty ? _modelId.text.trim() : _name.text.trim(),
              provider: _provider,
              baseUrl: _baseUrl.text.trim(),
              modelId: _modelId.text.trim(),
              apiKeyRef: widget.existing?.apiKeyRef ?? '',
              timeoutMs: (int.tryParse(_timeout.text.trim()) ?? 120) * 1000,
              maxRetries: int.tryParse(_retries.text.trim()) ?? 2,
              capabilities: ModelCapabilities(
                vision: _vision,
                nativeSearch: _search,
                thinkingLevels: _levels.isEmpty ? {ThinkingLevel.standard} : _levels,
                jsonMode: _jsonMode,
              ),
              purposes: _purposes.isEmpty ? {ModelPurpose.subjectiveGrading} : _purposes,
              enabled: _enabled,
              isDefault: _isDefault,
              reasoningModelId: _reasoningModel.text.trim().isEmpty ? null : _reasoningModel.text.trim(),
            );
            Navigator.pop(context, (model: model, apiKey: _apiKey.text));
          },
          child: const Text('保存'),
        ),
      ],
    );
  }
}

class StatisticsPage extends StatelessWidget {
  const StatisticsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = ZhiqueScope.of(context);
    final stats = state.activeStatistics;
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('成绩统计'),
        backgroundColor: Colors.transparent,
        actions: [
          if (state.tasks.isNotEmpty)
            PopupMenuButton<GradingTask>(
              tooltip: '选择任务',
              itemBuilder: (context) => [
                for (final t in state.tasks) PopupMenuItem(value: t, child: Text(t.name)),
              ],
              onSelected: (t) => state.refreshResults(t.id),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12),
                child: Text('选择任务'),
              ),
            ),
        ],
      ),
      body: stats == null
          ? const EmptyHint(icon: Icons.bar_chart_outlined, text: '请选择要查看的任务')
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                SectionCard(
                  title: state.activeTask?.name ?? '统计',
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      _StatBox('学生数', '${stats.count}'),
                      _StatBox('平均分', stats.average.toStringAsFixed(1)),
                      _StatBox('最高分', stats.highest.toStringAsFixed(0)),
                      _StatBox('最低分', stats.lowest.toStringAsFixed(0)),
                      _StatBox('平均得分率', '${(stats.averageRate * 100).toStringAsFixed(1)}%'),
                      _StatBox('及格率', '${(stats.passRate * 100).toStringAsFixed(0)}%'),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                SectionCard(
                  title: '成绩分布',
                  child: Column(
                    children: [
                      for (final b in stats.distribution)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              SizedBox(width: 90, child: Text(b.label)),
                              Expanded(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(4),
                                  child: LinearProgressIndicator(
                                    value: stats.count == 0 ? 0 : b.count / stats.count,
                                    minHeight: 8,
                                    backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Text('${b.count} 人'),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                SectionCard(
                  title: '排名状态',
                  child: Text(stats.rankingNote),
                ),
                const SizedBox(height: 12),
                SectionCard(
                  title: '学生成绩',
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: DataTable(
                      columns: const [
                        DataColumn(label: Text('姓名')),
                        DataColumn(label: Text('学号')),
                        DataColumn(label: Text('总分')),
                        DataColumn(label: Text('得分率')),
                        DataColumn(label: Text('排名')),
                        DataColumn(label: Text('待复核')),
                      ],
                      rows: [
                        for (final s in stats.students)
                          DataRow(cells: [
                            DataCell(Text(s.student.displayName)),
                            DataCell(Text(s.student.studentNo)),
                            DataCell(Text(s.total.toStringAsFixed(1))),
                            DataCell(Text('${(s.rate * 100).toStringAsFixed(1)}%')),
                            DataCell(Text(s.rank?.toString() ?? '—')),
                            DataCell(Text('${s.reviewCount}')),
                          ]),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

class _StatBox extends StatelessWidget {
  const _StatBox(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 130,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.outline)),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
        ],
      ),
    );
  }
}

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = ZhiqueScope.of(context);
    final settings = state.settings;
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(title: const Text('设置'), backgroundColor: Colors.transparent),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SectionCard(
            title: '通用设置',
            child: Column(
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('主题'),
                  subtitle: Text(switch (settings.themeMode) {
                    'light' => '浅色',
                    'dark' => '深色',
                    _ => '跟随系统',
                  }),
                  trailing: DropdownButton<String>(
                    value: settings.themeMode,
                    items: const [
                      DropdownMenuItem(value: 'system', child: Text('跟随系统')),
                      DropdownMenuItem(value: 'light', child: Text('浅色')),
                      DropdownMenuItem(value: 'dark', child: Text('深色')),
                    ],
                    onChanged: (v) {
                      if (v != null) state.updateSettings(settings.copyWith(themeMode: v));
                    },
                  ),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('默认导出目录'),
                  subtitle: Text(settings.exportDir.isEmpty ? '每次导出时选择' : settings.exportDir),
                  trailing: TextButton(
                    onPressed: () async {
                      final dir = await FilePicker.platform.getDirectoryPath(dialogTitle: '选择默认导出目录');
                      if (dir != null) await state.updateSettings(settings.copyWith(exportDir: dir));
                    },
                    child: const Text('选择'),
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('上传前提示数据外发'),
                  subtitle: const Text('学生答题卡与试卷内容会发送到所选第三方模型服务'),
                  value: settings.confirmBeforeSend,
                  onChanged: (v) => state.updateSettings(settings.copyWith(confirmBeforeSend: v)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SectionCard(
            title: '默认阅卷设置',
            child: Column(
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('默认思考强度'),
                  trailing: DropdownButton<ThinkingLevel>(
                    value: settings.thinking,
                    items: [
                      for (final t in ThinkingLevel.values) DropdownMenuItem(value: t, child: Text(t.label)),
                    ],
                    onChanged: (v) {
                      if (v != null) state.updateSettings(settings.copyWith(thinking: v));
                    },
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('默认开启联网搜索'),
                  value: settings.searchEnabled,
                  onChanged: (v) => state.updateSettings(settings.copyWith(searchEnabled: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('默认启用复核模型'),
                  value: settings.enableReviewModel,
                  onChanged: (v) => state.updateSettings(settings.copyWith(enableReviewModel: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('默认多模型交叉验证'),
                  value: settings.multiModelCrossCheck,
                  onChanged: (v) => state.updateSettings(settings.copyWith(multiModelCrossCheck: v)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SectionCard(
            title: '数据管理',
            child: Column(
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.backup_outlined),
                  title: const Text('数据备份'),
                  subtitle: const Text('导出任务、学生、成绩与模型配置（不含 API Key）'),
                  onTap: () async {
                    final path = await state.backup();
                    if (path != null && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('备份已保存：$path')));
                    }
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.restore_outlined),
                  title: const Text('数据恢复'),
                  onTap: () async {
                    final count = await state.restore();
                    if (count != null && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已恢复 $count 条记录')));
                    }
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.cleaning_services_outlined),
                  title: const Text('清理运行日志'),
                  onTap: () async {
                    await state.clearCache();
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('日志已清理')));
                    }
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.folder_open_outlined),
                  title: const Text('原始文件位置'),
                  subtitle: Text(state.db.attachmentsDir.path),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SectionCard(
            title: '关于智阅',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Image.asset('assets/images/logo.png', width: 48, height: 48),
                    const SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(state.appName,
                            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                        Text(state.appSubtitle, style: Theme.of(context).textTheme.bodySmall),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _kv('开发者', state.developer),
                _kv('身份', '独立开发者'),
                _kv('版本号', state.versionLabel),
                _kv('Build Number', state.buildNumberLabel),
                _kv('构建日期', state.buildDateLabel),
                _kv('支持平台', 'Windows 10/11 · Android 8.0+'),
                const SizedBox(height: 10),
                Text(
                  '智阅是一款面向教育工作者的智能 AI 阅卷软件，通过多模型接入、独立解题、'
                  '语义理解、评分细则分析和成绩统计，辅助教师完成试卷批阅。',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            SizedBox(width: 110, child: Text(k, style: const TextStyle(fontSize: 13))),
            Expanded(child: Text(v, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500))),
          ],
        ),
      );
}
