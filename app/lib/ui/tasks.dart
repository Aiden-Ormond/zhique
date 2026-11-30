import 'package:flutter/material.dart';
import 'package:collection/collection.dart';
import 'package:zhique_core/zhique_core.dart';

import '../main.dart';
import '../state/app_state.dart';
import 'theme.dart';

class TasksPage extends StatelessWidget {
  const TasksPage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = ZhiqueScope.of(context);
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(title: const Text('阅卷任务'), backgroundColor: Colors.transparent),
      body: state.tasks.isEmpty
          ? const EmptyHint(icon: Icons.assignment_outlined, text: '还没有阅卷任务')
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              itemCount: state.tasks.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (context, i) {
                final task = state.tasks[i];
                return SectionCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(task.name,
                                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                                const SizedBox(height: 2),
                                Text(
                                  '${task.subject.isEmpty ? '未设置学科' : task.subject} · '
                                  '${task.progress.totalStudents} 份 · ${task.progress.totalQuestions} 题',
                                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                        color: Theme.of(context).colorScheme.outline,
                                      ),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: statusColor(Theme.of(context), task.status.label).withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(task.status.label,
                                style: TextStyle(
                                    fontSize: 12, color: statusColor(Theme.of(context), task.status.label))),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: task.progress.percent,
                          minHeight: 6,
                          backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Text('进度 ${task.progress.percentInt}%',
                              style: Theme.of(context).textTheme.bodySmall),
                          const SizedBox(width: 12),
                          Text('待复核 ${task.progress.reviewPending}',
                              style: Theme.of(context).textTheme.bodySmall),
                          const Spacer(),
                          TextButton(
                            onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute<void>(builder: (_) => TaskDetailPage(taskId: task.id)),
                            ),
                            child: const Text('查看'),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}

class TaskDetailPage extends StatefulWidget {
  const TaskDetailPage({super.key, required this.taskId});
  final String taskId;

  @override
  State<TaskDetailPage> createState() => _TaskDetailPageState();
}

class _TaskDetailPageState extends State<TaskDetailPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ZhiqueScope.of(context).refreshResults(widget.taskId);
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ZhiqueScope.of(context);
    GradingTask? found;
    for (final t in state.tasks) {
      if (t.id == widget.taskId) found = t;
    }
    if (found == null && state.activeTask?.id == widget.taskId) found = state.activeTask;
    if (found == null) {
      return Scaffold(appBar: AppBar(title: const Text('任务详情')), body: const Center(child: Text('任务不存在')));
    }
    final task = found;
    final eta = state.activeEta;
    final progress = task.progress;
    final isRunning = state.activeTask?.id == task.id &&
        (task.status.isRunning || task.status == TaskStatus.paused);

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: Text(task.name),
        backgroundColor: Colors.transparent,
        actions: [
          IconButton(
            tooltip: '成绩导出',
            onPressed: () {
              state.refreshResults(task.id);
              Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => ExportPage(taskId: task.id)),
              );
            },
            icon: const Icon(Icons.file_download_outlined),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SectionCard(
            title: '任务进度',
            action: Wrap(
              spacing: 8,
              children: [
                if (!isRunning)
                  FilledButton.icon(
                    onPressed: () => state.startTask(task.id),
                    icon: const Icon(Icons.play_arrow),
                    label: Text(task.status == TaskStatus.queued ? '开始阅卷' : '继续任务'),
                  ),
                if (isRunning && state.activeTask?.status != TaskStatus.paused)
                  OutlinedButton.icon(onPressed: state.pauseTask, icon: const Icon(Icons.pause), label: const Text('暂停')),
                if (state.activeTask?.status == TaskStatus.paused)
                  FilledButton.icon(onPressed: state.resumeTask, icon: const Icon(Icons.play_arrow), label: const Text('恢复')),
                if (isRunning)
                  TextButton(onPressed: state.cancelTask, child: const Text('取消')),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text('${progress.percentInt}%',
                        style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: Theme.of(context).colorScheme.primary,
                            )),
                    const SizedBox(width: 10),
                    Text(progress.currentStage.label,
                        style: Theme.of(context).textTheme.bodyMedium),
                  ],
                ),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: progress.percent,
                    minHeight: 10,
                    backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
                  ),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    _Stat('答题卡', '${progress.processedCards} / ${progress.totalStudents}'),
                    _Stat('已评分题目', '${progress.gradedQuestions}'),
                    _Stat('试卷题目', '${progress.totalQuestions}'),
                    _Stat('待复核', '${progress.reviewPending}'),
                    _Stat('失败', '${progress.failedCards + progress.failedQuestions}'),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  eta?.describe() ?? '正在估算剩余时间……',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                Text(
                  '已运行 ${_fmtDuration(progress.elapsed)}'
                  '${eta?.etaTime != null ? ' · 预计完成 ${_hm(eta!.etaTime!)}' : ''}'
                  '${eta != null && eta.lastAverageSeconds > 0 ? ' · 最近平均 ${eta.lastAverageSeconds.toStringAsFixed(1)} 秒/题' : ''}',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.outline,
                      ),
                ),
                if (eta?.note.isNotEmpty == true) ...[
                  const SizedBox(height: 4),
                  Text(eta!.note,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: Theme.of(context).colorScheme.outline,
                          )),
                ],
                if (task.lastError.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(task.lastError, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),
          SectionCard(
            title: '学生成绩（${state.activeResults.length}）',
            action: TextButton(
              onPressed: state.activeResults.isEmpty ? null : () => _confirmAll(context, state, task.id),
              child: const Text('全部确认'),
            ),
            child: state.activeResults.isEmpty
                ? const EmptyHint(icon: Icons.people_outline, text: '还没有阅卷结果')
                : Column(
                    children: [
                      for (final r in state.activeResults) ...[
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(r.student.displayName),
                          subtitle: Text(
                            '${r.student.className.isEmpty ? '班级未填' : r.student.className} · '
                            '总分 ${r.totalScore.toStringAsFixed(1)} · 待复核 ${r.reviewCount}',
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (r.confirmed)
                                const Chip(label: Text('已确认'), visualDensity: VisualDensity.compact)
                              else
                                TextButton(
                                  onPressed: () => _openReview(context, state, task.id, r),
                                  child: const Text('复核'),
                                ),
                              const Icon(Icons.chevron_right, size: 18),
                            ],
                          ),
                          onTap: () => _openReview(context, state, task.id, r),
                        ),
                        const Divider(height: 1),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmAll(BuildContext context, AppState state, String taskId) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('确认全部成绩'),
        content: const Text('确认后将生成正式成绩，排名将依据确认后的成绩计算。是否继续？'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('确认')),
        ],
      ),
    );
    if (ok == true) {
      await state.confirmAll(taskId);
    }
  }

  void _openReview(BuildContext context, AppState state, String taskId, StudentResult result) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => StudentReviewPage(taskId: taskId, studentId: result.student.id),
      ),
    );
  }

  static String _fmtDuration(Duration d) {
    if (d.inMinutes < 1) return '${d.inSeconds} 秒';
    if (d.inHours < 1) return '${d.inMinutes} 分钟';
    return '${d.inHours} 小时 ${d.inMinutes % 60} 分钟';
  }

  static String _hm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.outline)),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}

class StudentReviewPage extends StatelessWidget {
  const StudentReviewPage({super.key, required this.taskId, required this.studentId});

  final String taskId;
  final String studentId;

  @override
  Widget build(BuildContext context) {
    final state = ZhiqueScope.of(context);
    final paper = state.activePaper;
    StudentResult? result;
    for (final r in state.activeResults) {
      if (r.student.id == studentId) result = r;
    }
    if (paper == null || result == null) {
      return Scaffold(appBar: AppBar(title: const Text('人工复核')), body: const Center(child: Text('数据加载中…')));
    }
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: Text('复核 · ${result.student.displayName}'),
        backgroundColor: Colors.transparent,
        actions: [
          if (!result.confirmed)
            TextButton(
              onPressed: () async {
                await state.confirmStudent(taskId, studentId);
                if (context.mounted) Navigator.pop(context);
              },
              child: const Text('确认该生成绩'),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SectionCard(
            title: '基本信息',
            child: Column(
              children: [
                _kv(context, '姓名', result.student.displayName),
                _kv(context, '学号', result.student.studentNo.isEmpty ? '未填写' : result.student.studentNo),
                _kv(context, '班级', result.student.className.isEmpty ? '未填写' : result.student.className),
                _kv(context, '总分',
                    '${result.totalScore.toStringAsFixed(1)} / ${paper.effectiveFullScore.toStringAsFixed(0)}'),
                if (result.ocrIssues.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text('识别提示：${result.ocrIssues.join('；')}',
                        style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12)),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          for (final q in paper.questions)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _QuestionReviewCard(
                taskId: taskId,
                studentId: studentId,
                question: q,
                answer: result.answers[q.id],
                score: result.scores[q.id],
              ),
            ),
        ],
      ),
    );
  }

  Widget _kv(BuildContext context, String k, String v) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 80,
            child: Text(k, style: TextStyle(color: Theme.of(context).colorScheme.outline)),
          ),
          Expanded(child: Text(v)),
        ],
      ),
    );
  }
}

class _QuestionReviewCard extends StatelessWidget {
  const _QuestionReviewCard({
    required this.taskId,
    required this.studentId,
    required this.question,
    required this.answer,
    required this.score,
  });

  final String taskId;
  final String studentId;
  final Question question;
  final OcrAnswer? answer;
  final ScoreResult? score;

  @override
  Widget build(BuildContext context) {
    final state = ZhiqueScope.of(context);
    final theme = Theme.of(context);
    final s = score;
    return SectionCard(
      title: '第${question.number}题 · ${question.maxScore.toStringAsFixed(0)} 分',
      action: s == null
          ? null
          : Text(
              '${s.score.toStringAsFixed(1)} 分',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: s.status == ScoreStatus.failed ? theme.colorScheme.error : theme.colorScheme.primary,
              ),
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(question.stem, maxLines: 3, overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline)),
          const SizedBox(height: 8),
          Text('学生答案', style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.outline)),
          Text(answer?.text.trim().isEmpty == false ? answer!.text : '（空白或未识别）'),
          const SizedBox(height: 8),
          if (question.standardAnswer.isNotEmpty) ...[
            Text('参考答案', style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.outline)),
            Text(question.standardAnswer, maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 8),
          ],
          if (s != null) ...[
            Row(
              children: [
                Chip(
                  label: Text(s.status.label, style: const TextStyle(fontSize: 11)),
                  visualDensity: VisualDensity.compact,
                  backgroundColor: statusColor(theme, s.status.label).withValues(alpha: 0.12),
                ),
                const SizedBox(width: 6),
                if (s.reviewReasons.isNotEmpty)
                  Expanded(
                    child: Text(
                      s.reviewReasons.map((e) => e.label).join('、'),
                      style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFFB26B00)),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 8),
              title: const Text('评分依据', style: TextStyle(fontSize: 13)),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(s.rationale.isEmpty ? '（模型未提供依据）' : s.rationale,
                      style: theme.textTheme.bodySmall),
                ),
                if (s.citations.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text('外部来源：${s.citations.join('、')}', style: theme.textTheme.bodySmall),
                  ),
                ],
              ],
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => _adjust(context, state),
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: const Text('修改分数'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _adjust(BuildContext context, AppState state) async {
    final scoreController = TextEditingController(text: score?.score.toStringAsFixed(1) ?? '0');
    final reasonController = TextEditingController();
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('修改第${question.number}题分数'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: scoreController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: '新分数（0 ~ ${question.maxScore}）'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: reasonController,
              maxLines: 2,
              decoration: const InputDecoration(labelText: '修改原因（必填，会记录留痕）'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('保存')),
        ],
      ),
    );
    if (result != true) return;
    final value = double.tryParse(scoreController.text.trim());
    if (value == null) return;
    if (reasonController.text.trim().isEmpty) return;
    await state.applyReview(
      taskId: taskId,
      studentId: studentId,
      questionId: question.id,
      newScore: value,
      reason: reasonController.text.trim(),
      reviewer: '教师',
    );
  }
}

/// 成绩导出中心：字段勾选、排序、改名、预览、模板、导出。
class ExportPage extends StatefulWidget {
  const ExportPage({super.key, required this.taskId});
  final String taskId;

  @override
  State<ExportPage> createState() => _ExportPageState();
}

class _ExportPageState extends State<ExportPage> {
  late ExportConfig _config;
  late ExportTemplateStore _templates;
  bool _inited = false;
  final _fileCtrl = TextEditingController();
  final _sheetCtrl = TextEditingController();
  final _titleCtrl = TextEditingController();

  @override
  void dispose() {
    _fileCtrl.dispose();
    _sheetCtrl.dispose();
    _titleCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_inited) return;
    final state = ZhiqueScope.of(context);
    final paper = state.activePaper;
    _templates = ExportTemplateStore.fromJson(state.exportTemplatesJson);
    final defaults = <ExportColumn>[
      ...ExportFieldCatalog.studentFields.take(3),
      ...ExportFieldCatalog.scoreFields.take(3),
      if (paper != null)
        for (final q in paper.questions)
          ExportColumn(
            key: 'q.${q.id}.score',
            header: '第${q.number}题',
            width: 12,
            kind: CellKind.decimal,
            group: ExportFieldGroup.perQuestion,
          ),
    ];
    _config = ExportConfig(
      columns: defaults,
      fileName: '智阅-${state.activeTask?.name ?? '成绩表'}',
      sheetName: '成绩表',
      title: '${state.activeTask?.name ?? ''}成绩表',
      includeStats: true,
      includeQuestionDetails: true,
    );
    _fileCtrl.text = _config.fileName;
    _sheetCtrl.text = _config.sheetName;
    _titleCtrl.text = _config.title;
    _inited = true;
  }

  @override
  Widget build(BuildContext context) {
    final state = ZhiqueScope.of(context);
    final stats = state.activeStatistics;
    if (stats == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('成绩导出')),
        body: Center(
          child: FilledButton(
            onPressed: () => state.refreshResults(widget.taskId),
            child: const Text('加载成绩数据'),
          ),
        ),
      );
    }
    final allColumns = <ExportColumn>[
      ...ExportFieldCatalog.studentFields,
      ...ExportFieldCatalog.scoreFields,
      for (final q in state.activePaper?.questions ?? const <Question>[])
        ExportColumn(
          key: 'q.${q.id}.score',
          header: '第${q.number}题',
          width: 12,
          kind: CellKind.decimal,
          group: ExportFieldGroup.perQuestion,
        ),
    ];

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(title: const Text('成绩导出'), backgroundColor: Colors.transparent),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SectionCard(
            title: '文件设置',
            child: Column(
              children: [
                TextField(
                  decoration: const InputDecoration(labelText: '文件名'),
                  controller: _fileCtrl,
                  onChanged: (v) => _config = _config.copyWith(fileName: v),
                ),
                const SizedBox(height: 10),
                TextField(
                  decoration: const InputDecoration(labelText: '工作表名称（≤31 字符）'),
                  controller: _sheetCtrl,
                  onChanged: (v) => _config = _config.copyWith(sheetName: v),
                ),
                const SizedBox(height: 10),
                TextField(
                  decoration: const InputDecoration(labelText: '表格标题（可选）'),
                  controller: _titleCtrl,
                  onChanged: (v) => _config = _config.copyWith(title: v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _config.includeStats,
                  onChanged: (v) => setState(() => _config = _config.copyWith(includeStats: v)),
                  title: const Text('导出统计工作表'),
                  subtitle: const Text('平均分、最高分、最低分、成绩分布'),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _config.includeQuestionDetails,
                  onChanged: (v) => setState(() => _config = _config.copyWith(includeQuestionDetails: v)),
                  title: const Text('导出每小题得分'),
                  subtitle: const Text('题号与原始试卷保持一致'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SectionCard(
            title: '导出字段（可勾选 / 排序 / 改名）',
            child: Column(
              children: [
                for (var i = 0; i < _config.columns.length; i++)
                  _ColumnRow(
                    column: _config.columns[i],
                    onRename: (v) => setState(() {
                      final list = [..._config.columns];
                      list[i] = list[i].copyWith(header: v);
                      _config = _config.copyWith(columns: list);
                    }),
                    onUp: i == 0
                        ? null
                        : () => setState(() {
                              final list = [..._config.columns];
                              final item = list.removeAt(i);
                              list.insert(i - 1, item);
                              _config = _config.copyWith(columns: list);
                            }),
                    onDown: i == _config.columns.length - 1
                        ? null
                        : () => setState(() {
                              final list = [..._config.columns];
                              final item = list.removeAt(i);
                              list.insert(i + 1, item);
                              _config = _config.copyWith(columns: list);
                            }),
                    onRemove: () => setState(() {
                      final list = [..._config.columns]..removeAt(i);
                      _config = _config.copyWith(columns: list);
                    }),
                  ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: PopupMenuButton<ExportColumn>(
                    itemBuilder: (context) => [
                      for (final c in allColumns)
                        if (!_config.columns.any((e) => e.key == c.key))
                          PopupMenuItem(value: c, child: Text(c.header)),
                    ],
                    onSelected: (c) => setState(() {
                      _config = _config.copyWith(columns: [..._config.columns, c]);
                    }),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [Icon(Icons.add, size: 18), SizedBox(width: 6), Text('添加字段')],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SectionCard(
            title: '预览（前 5 行）',
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columnSpacing: 20,
                columns: [for (final c in _config.columns) DataColumn(label: Text(c.header))],
                rows: [
                  for (final s in stats.students.take(5))
                    DataRow(cells: [
                      for (final c in _config.columns) DataCell(Text(_previewValue(c, s, stats))),
                    ]),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: () => _saveTemplate(context, state),
                icon: const Icon(Icons.bookmark_add_outlined),
                label: const Text('保存为模板'),
              ),
              const SizedBox(width: 10),
              if (_templates.templates.isNotEmpty)
                PopupMenuButton<ExportTemplate>(
                  itemBuilder: (context) => [
                    for (final t in _templates.templates)
                      PopupMenuItem(value: t, child: Text(t.name)),
                  ],
                  onSelected: (t) {
                    setState(() {
                      _config = t.config;
                    });
                  },
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                    child: Text('使用模板'),
                  ),
                ),
              const Spacer(),
              FilledButton.icon(
                onPressed: () => _export(context, state),
                icon: const Icon(Icons.file_download_outlined),
                label: const Text('导出 XLSX'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _previewValue(ExportColumn col, StudentStat s, TaskStatistics stats) {
    switch (col.key) {
      case 'name':
        return s.student.displayName;
      case 'studentNo':
        return s.student.studentNo;
      case 'className':
        return s.student.className;
      case 'total':
        return s.total.toStringAsFixed(1);
      case 'fullScore':
        return s.fullScore.toStringAsFixed(0);
      case 'rate':
        return '${(s.rate * 100).toStringAsFixed(1)}%';
      case 'rank':
        return s.rank?.toString() ?? '—';
      default:
        if (col.key.startsWith('q.')) {
          final parts = col.key.split('.');
          return (s.questionScores[parts[1]] ?? 0).toStringAsFixed(1);
        }
        return '';
    }
  }

  Future<void> _saveTemplate(BuildContext context, AppState state) async {
    final name = await showDialog<String>(
      context: context,
      builder: (context) {
        final controller = TextEditingController(text: '我的导出模板');
        return AlertDialog(
          title: const Text('保存导出模板'),
          content: TextField(controller: controller, decoration: const InputDecoration(labelText: '模板名称')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(context, controller.text.trim()), child: const Text('保存')),
          ],
        );
      },
    );
    if (name == null || name.isEmpty) return;
    _templates.save(ExportTemplate(name: name, config: _config, createdAt: DateTime.now()));
    await state.saveTemplates(_templates.toJson());
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('模板“$name”已保存')));
    }
  }

  Future<void> _export(BuildContext context, AppState state) async {
    final issues = validateExportConfig(_config);
    if (issues.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(issues.join('；'))));
      return;
    }
    try {
      final path = await state.exportToFile(config: _config);
      if (path != null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已导出：$path')));
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('导出失败：$e')));
      }
    }
  }
}

class _ColumnRow extends StatelessWidget {
  const _ColumnRow({
    required this.column,
    required this.onRename,
    required this.onRemove,
    this.onUp,
    this.onDown,
  });

  final ExportColumn column;
  final ValueChanged<String> onRename;
  final VoidCallback onRemove;
  final VoidCallback? onUp;
  final VoidCallback? onDown;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: TextFormField(
              initialValue: column.header,
              decoration: const InputDecoration(isDense: true),
              onFieldSubmitted: onRename,
              onChanged: onRename,
            ),
          ),
          IconButton(onPressed: onUp, icon: const Icon(Icons.arrow_upward, size: 18)),
          IconButton(onPressed: onDown, icon: const Icon(Icons.arrow_downward, size: 18)),
          IconButton(onPressed: onRemove, icon: const Icon(Icons.close, size: 18)),
        ],
      ),
    );
  }
}
