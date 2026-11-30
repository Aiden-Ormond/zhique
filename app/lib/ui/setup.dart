import 'dart:io';

import 'package:collection/collection.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:zhique_core/zhique_core.dart';

import '../main.dart';
import '../services/services.dart';
import '../state/app_state.dart';
import 'tasks.dart';
import 'theme.dart';

class NewTaskPage extends StatefulWidget {
  const NewTaskPage({super.key});

  @override
  State<NewTaskPage> createState() => _NewTaskPageState();
}

class _NewTaskPageState extends State<NewTaskPage> {
  final _nameController = TextEditingController();
  final List<PlatformFile> _paperFiles = [];
  final List<PlatformFile> _answerFiles = [];
  final List<PlatformFile> _answerSheetFiles = [];
  final List<PlatformFile> _supplementFiles = [];

  PaperDraft? _draft;
  bool _busy = false;
  String? _message;

  AdvancedSettings _settings = const AdvancedSettings();
  final Map<ModelPurpose, String> _selectedModels = {};

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _pick(List<PlatformFile> target, {bool imagesOnly = false}) async {
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      type: FileType.custom,
      allowedExtensions: imagesOnly
          ? ['png', 'jpg', 'jpeg']
          : ['pdf', 'png', 'jpg', 'jpeg', 'docx', 'xlsx', 'txt'],
    );
    if (result == null) return;
    setState(() {
      target.addAll(result.files);
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ZhiqueScope.of(context);
    final visionModels = state.models.where((m) => m.enabled && m.capabilities.vision).toList();
    final textModels = state.models.where((m) => m.enabled).toList();
    final canParse = _paperFiles.isNotEmpty && visionModels.isNotEmpty && !_busy;
    final canStart = _draft != null && _draft!.questions.isNotEmpty && _answerSheetFiles.isNotEmpty && !_busy;

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(title: const Text('新建阅卷'), backgroundColor: Colors.transparent),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SectionCard(
            title: '1. 任务信息',
            child: TextField(
              controller: _nameController,
              decoration: const InputDecoration(
                labelText: '任务名称',
                hintText: '例如：高三(2)班 历史月考',
              ),
            ),
          ),
          const SizedBox(height: 12),
          SectionCard(
            title: '2. 上传资料',
            child: Column(
              children: [
                _fileRow('原始试卷（必填）', _paperFiles, () => _pick(_paperFiles)),
                _fileRow('教师标准答案', _answerFiles, () => _pick(_answerFiles)),
                _fileRow('评分细则', _supplementFiles, () => _pick(_supplementFiles)),
                _fileRow('学生答题卡（图片，可多选）', _answerSheetFiles, () => _pick(_answerSheetFiles, imagesOnly: true)),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '支持 PDF / PNG / JPG / JPEG / DOCX / XLSX / TXT。'
                    '扫描版 PDF 请先导出为图片；答题卡请上传清晰图片，文件名相同前缀的多页会归为同一学生。',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.outline,
                        ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SectionCard(
            title: '3. AI 模型与高级控制',
            child: Column(
              children: [
                _modelPicker('OCR / 图片理解', ModelPurpose.ocrVision, visionModels),
                _modelPicker('独立解题', ModelPurpose.solving, textModels),
                _modelPicker('主观题评分', ModelPurpose.subjectiveGrading, textModels),
                _modelPicker('复核（可选）', ModelPurpose.review, textModels),
                const Divider(height: 24),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _settings.searchEnabled,
                  onChanged: (v) => setState(() => _settings = _settings.copyWith(searchEnabled: v)),
                  title: const Text('联网搜索'),
                  subtitle: const Text('仅对声明支持原生搜索的模型生效，不支持时会明确提示'),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('思考强度'),
                  subtitle: Text(_settings.thinking.label),
                  trailing: DropdownButton<ThinkingLevel>(
                    value: _settings.thinking,
                    onChanged: (v) => setState(() => _settings = _settings.copyWith(thinking: v ?? ThinkingLevel.standard)),
                    items: [
                      for (final t in ThinkingLevel.values)
                        DropdownMenuItem(value: t, child: Text(t.label)),
                    ],
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _settings.multiModelCrossCheck,
                  onChanged: (v) => setState(() => _settings = _settings.copyWith(multiModelCrossCheck: v)),
                  title: const Text('多模型交叉验证'),
                  subtitle: const Text('评分差异明显时自动进入人工复核'),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _settings.enableReviewModel,
                  onChanged: (v) => setState(() => _settings = _settings.copyWith(enableReviewModel: v)),
                  title: const Text('启用复核模型'),
                ),
                Row(
                  children: [
                    Expanded(
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('单题超时（秒）'),
                        subtitle: Text('${_settings.perQuestionTimeoutMs ~/ 1000}'),
                      ),
                    ),
                    SizedBox(
                      width: 140,
                      child: Slider(
                        value: (_settings.perQuestionTimeoutMs ~/ 1000).toDouble().clamp(30, 600),
                        min: 30,
                        max: 600,
                        divisions: 19,
                        label: '${_settings.perQuestionTimeoutMs ~/ 1000}s',
                        onChanged: (v) => setState(() =>
                            _settings = _settings.copyWith(perQuestionTimeoutMs: (v * 1000).round())),
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    Expanded(
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('单题最大重试次数'),
                        subtitle: Text('${_settings.maxRetriesPerQuestion}'),
                      ),
                    ),
                    SizedBox(
                      width: 140,
                      child: Slider(
                        value: _settings.maxRetriesPerQuestion.toDouble().clamp(0, 5),
                        min: 0,
                        max: 5,
                        divisions: 5,
                        onChanged: (v) => setState(() =>
                            _settings = _settings.copyWith(maxRetriesPerQuestion: v.round())),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SectionCard(
            title: '4. 解析与确认',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (state.models.isEmpty)
                  Text(
                    '尚未配置 AI 模型。请先在“AI 模型”中添加视觉模型与文本模型。',
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                if (_draft != null) ...[
                  Text('识别到 ${_draft!.questions.length} 道题，满分 ${_draft!.questions.fold<double>(0, (s, q) => s + q.maxScore).toStringAsFixed(1)} 分',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  for (final q in _draft!.questions.take(8))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Text(
                        '第${q.number}题 · ${q.maxScore.toStringAsFixed(0)} 分 · ${q.rubric.isEmpty ? '无评分细则' : '${q.rubric.length} 个评分点'}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  if (_draft!.warnings.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    for (final w in _draft!.warnings)
                      Text(w, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.error)),
                  ],
                  const SizedBox(height: 8),
                  Text(
                    '提示：AI 会先独立解题，再读取教师标准答案并与评分细则比对；'
                    '存在冲突时不会自动覆盖教师答案，将进入人工复核。',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.outline,
                        ),
                  ),
                ],
                if (_message != null) ...[
                  const SizedBox(height: 8),
                  Text(_message!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    OutlinedButton.icon(
                      onPressed: canParse ? _parse : null,
                      icon: const Icon(Icons.document_scanner_outlined),
                      label: Text(_busy ? '解析中…' : '解析试卷'),
                    ),
                    FilledButton.icon(
                      onPressed: canStart ? _createAndStart : null,
                      icon: const Icon(Icons.play_arrow),
                      label: const Text('创建并开始阅卷'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _modelPicker(String label, ModelPurpose purpose, List<AiModelConfig> models) {
    final state = ZhiqueScope.of(context);
    final selected = _selectedModels[purpose] ??
        state.defaultModelFor(purpose)?.id ??
        (models.isEmpty ? '' : models.first.id);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(label, style: const TextStyle(fontSize: 14)),
      trailing: DropdownButton<String>(
        value: models.any((m) => m.id == selected) ? selected : null,
        hint: const Text('未选择'),
        items: [
          for (final m in models)
            DropdownMenuItem(value: m.id, child: Text(m.displayName, style: const TextStyle(fontSize: 13))),
        ],
        onChanged: (v) {
          if (v == null) return;
          setState(() {
            _selectedModels[purpose] = v;
            _settings = _settings.copyWith(modelByPurpose: {..._selectedModels});
          });
        },
      ),
    );
  }

  Widget _fileRow(String label, List<PlatformFile> files, VoidCallback onPick) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
                if (files.isNotEmpty)
                  Text(
                    files.map((f) => f.name).take(3).join('、') + (files.length > 3 ? ' 等 ${files.length} 个文件' : ''),
                    style: Theme.of(context).textTheme.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          TextButton(onPressed: onPick, child: Text(files.isEmpty ? '选择文件' : '重新选择')),
        ],
      ),
    );
  }

  Future<void> _parse() async {
    final state = ZhiqueScope.of(context);
    final modelId = _selectedModels[ModelPurpose.ocrVision] ?? state.defaultModelFor(ModelPurpose.ocrVision)?.id;
    final model = modelId == null ? null : state.modelById(modelId);
    if (model == null) {
      setState(() => _message = '请先选择用于识别图片的模型');
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    final all = [..._paperFiles, ..._answerFiles, ..._supplementFiles];
    final draft = await state.importPaper(files: all, model: model, settings: _settings);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _draft = draft;
      _message = draft == null ? state.lastError : null;
      if (draft != null && _nameController.text.trim().isEmpty) {
        _nameController.text = draft.title;
      }
    });
  }

  Future<void> _createAndStart() async {
    final state = ZhiqueScope.of(context);
    final draft = _draft;
    if (draft == null) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final paper = draft.toPaper();
      final name = _nameController.text.trim().isEmpty ? draft.title : _nameController.text.trim();
      final task = await state.createTask(
        name: name,
        paper: paper,
        settings: _settings.copyWith(modelByPurpose: {..._selectedModels}),
        answerSheetPaths: _answerSheetFiles.map((f) => f.path ?? '').where((e) => e.isNotEmpty).toList(),
      );
      await state.refreshResults(task.id);
      if (!mounted) return;
      setState(() => _busy = false);
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => TaskDetailPage(taskId: task.id)),
      );
      await state.startTask(task.id);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _message = '创建任务失败：$e';
      });
    }
  }
}

class PapersPage extends StatelessWidget {
  const PapersPage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = ZhiqueScope.of(context);
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(title: const Text('试卷管理'), backgroundColor: Colors.transparent),
      body: state.papers.isEmpty
          ? const EmptyHint(icon: Icons.description_outlined, text: '还没有导入试卷，可在“新建阅卷”中上传')
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: state.papers.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (context, i) {
                final paper = state.papers[i];
                final issues = paper.validate();
                return SectionCard(
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(paper.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                            const SizedBox(height: 4),
                            Text(
                              '${paper.subject.isEmpty ? '未设置学科' : paper.subject} · '
                              '${paper.questions.length} 题 · 满分 ${paper.effectiveFullScore.toStringAsFixed(0)}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            if (issues.isNotEmpty)
                              Text(
                                issues.first,
                                style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.error),
                              ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: '删除',
                        onPressed: () async {
                          await state.db.deletePaper(paper.id);
                          await state.refreshAll();
                        },
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}

class StudentsPage extends StatelessWidget {
  const StudentsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = ZhiqueScope.of(context);
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('学生管理'),
        backgroundColor: Colors.transparent,
        actions: [
          IconButton(
            tooltip: '导入学生（CSV）',
            onPressed: () => _importCsv(context, state),
            icon: const Icon(Icons.upload_file_outlined),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _addStudent(context, state),
        icon: const Icon(Icons.person_add_alt),
        label: const Text('添加学生'),
      ),
      body: state.students.isEmpty
          ? const EmptyHint(icon: Icons.people_outline, text: '还没有学生数据，可手动添加或导入 CSV')
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              itemCount: state.students.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (context, i) {
                final s = state.students[i];
                return ListTile(
                  leading: CircleAvatar(child: Text(s.displayName.substring(0, 1))),
                  title: Text(s.displayName),
                  subtitle: Text('${s.studentNo.isEmpty ? '无学号' : s.studentNo} · ${s.className}'),
                  trailing: s.identityConfirmed
                      ? const Icon(Icons.verified_outlined, size: 18)
                      : const Chip(label: Text('待确认'), visualDensity: VisualDensity.compact),
                );
              },
            ),
    );
  }

  Future<void> _addStudent(BuildContext context, AppState state) async {
    final name = TextEditingController();
    final no = TextEditingController();
    final cls = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('添加学生'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: name, decoration: const InputDecoration(labelText: '姓名')),
            const SizedBox(height: 10),
            TextField(controller: no, decoration: const InputDecoration(labelText: '学号')),
            const SizedBox(height: 10),
            TextField(controller: cls, decoration: const InputDecoration(labelText: '班级')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('保存')),
        ],
      ),
    );
    if (ok != true) return;
    final student = Student(
      id: 'stu-${DateTime.now().microsecondsSinceEpoch}',
      name: name.text.trim(),
      studentNo: no.text.trim(),
      className: cls.text.trim(),
    );
    await state.db.upsertStudent(student);
    await state.refreshAll();
  }

  Future<void> _importCsv(BuildContext context, AppState state) async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['csv', 'txt'],
    );
    final path = picked?.files.single.path;
    if (path == null) return;
    final lines = await File(path).readAsLines();
    var count = 0;
    for (final line in lines.skip(1)) {
      final cells = line.split(RegExp(r'[,\t]'));
      if (cells.isEmpty) continue;
      final name = cells.first.trim();
      if (name.isEmpty) continue;
      await state.db.upsertStudent(Student(
        id: 'stu-${DateTime.now().microsecondsSinceEpoch}-$count',
        name: name,
        studentNo: cells.length > 1 ? cells[1].trim() : '',
        className: cells.length > 2 ? cells[2].trim() : '',
      ));
      count++;
    }
    await state.refreshAll();
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已导入 $count 名学生')));
    }
  }
}
