import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:zhique_core/zhique_core.dart';

import '../data/database.dart';
import '../services/services.dart';

/// 应用全局状态（ChangeNotifier），负责装配核心引擎与平台服务。
class AppState extends ChangeNotifier {
  AppState();

  late AppDatabase db;
  final SecureKeyStore keyStore = SecureKeyStore();
  final ExportService exportService = const ExportService();
  final ProgressNotifier notifier = ProgressNotifier();

  late AiClient aiClient;
  late SettingsRepository settingsRepo;
  late ImportService importService;

  AppSettings settings = const AppSettings();
  List<AiModelConfig> models = [];
  List<GradingTask> tasks = [];
  List<Paper> papers = [];
  List<Student> students = [];
  String exportTemplatesJson = '';

  bool ready = false;
  String? lastError;
  String? notice;

  GradingTask? activeTask;
  EtaEstimate? activeEta;
  TaskRunner? _runner;
  final List<TaskLogEntry> liveLogs = [];

  Paper? activePaper;
  List<StudentResult> activeResults = [];
  TaskStatistics? activeStatistics;

  Future<void> init() async {
    db = await AppDatabase.open();
    settingsRepo = SettingsRepository(db);
    settings = await settingsRepo.load();
    exportTemplatesJson = await settingsRepo.loadExportTemplates();
    aiClient = AiClient(
      apiKeyResolver: keyStore.read,
      logger: (message, {error}) {
        // 仅保留内存中的脱敏日志，绝不写文件中的密钥。
        liveLogs.add(TaskLogEntry(
          at: DateTime.now(),
          taskId: activeTask?.id ?? '',
          message: LogRedactor.redact(message),
        ));
      },
    );
    importService = ImportService(aiClient: aiClient, keyStore: keyStore);
    models = await db.loadModels();
    if (models.isEmpty) models = [];
    tasks = await db.loadTasks();
    papers = await db.loadPapers();
    students = await db.loadStudents();
    await notifier.init();
    ready = true;
    notifyListeners();
  }

  // ------------------------------------------------------------------ 设置

  Future<void> updateSettings(AppSettings next) async {
    settings = next;
    await settingsRepo.save(next);
    notifyListeners();
  }

  Future<void> saveTemplates(String json) async {
    exportTemplatesJson = json;
    await settingsRepo.saveExportTemplates(json);
    notifyListeners();
  }

  // ------------------------------------------------------------------ 模型

  AiModelConfig? modelById(String id) {
    for (final m in models) {
      if (m.id == id) return m;
    }
    return null;
  }

  AiModelConfig? defaultModelFor(ModelPurpose purpose) {
    for (final m in models.where((m) => m.enabled && m.purposes.contains(purpose))) {
      if (m.isDefault) return m;
    }
    for (final m in models.where((m) => m.enabled && m.purposes.contains(purpose))) {
      return m;
    }
    return null;
  }

  Future<void> saveModel(AiModelConfig model, {String? apiKey}) async {
    final ref = model.apiKeyRef.isEmpty ? 'key-${model.id}' : model.apiKeyRef;
    final withRef = model.copyWith(apiKeyRef: ref);
    if (apiKey != null && apiKey.trim().isNotEmpty) {
      await keyStore.write(ref, apiKey.trim());
    }
    if (withRef.isDefault) {
      models = models.map((m) => m.copyWith(isDefault: false)).toList();
      for (final m in models) {
        await db.saveModel(m);
      }
    }
    final idx = models.indexWhere((m) => m.id == withRef.id);
    if (idx >= 0) {
      models[idx] = withRef;
    } else {
      models.add(withRef);
    }
    await db.saveModel(withRef, sort: models.length);
    notifyListeners();
  }

  Future<void> deleteModel(String id) async {
    final model = modelById(id);
    models.removeWhere((m) => m.id == id);
    await db.deleteModel(id);
    if (model != null && model.apiKeyRef.isNotEmpty) {
      await keyStore.delete(model.apiKeyRef);
    }
    notifyListeners();
  }

  Future<ConnectionTestResult> testModel(AiModelConfig model, {String? apiKey}) async {
    var target = model;
    if (apiKey != null && apiKey.trim().isNotEmpty) {
      final tempRef = 'temp-${DateTime.now().microsecondsSinceEpoch}';
      await keyStore.write(tempRef, apiKey.trim());
      target = model.copyWith(apiKeyRef: tempRef);
    }
    final result = await aiClient.testConnection(target);
    notifyListeners();
    return result;
  }

  // ------------------------------------------------------------- 试卷导入

  Future<PaperDraft?> importPaper({
    required List<PlatformFile> files,
    required AiModelConfig model,
    required AdvancedSettings settings,
  }) async {
    try {
      lastError = null;
      final draft = await importService.analyze(
        files: files,
        model: model,
        settings: settings,
        modelApiKeyRef: model.apiKeyRef,
      );
      notifyListeners();
      return draft;
    } catch (e) {
      lastError = '试卷解析失败：$e';
      notifyListeners();
      return null;
    }
  }

  Future<void> savePaper(Paper paper) async {
    await db.savePaper(paper);
    papers = await db.loadPapers();
    notifyListeners();
  }

  // --------------------------------------------------------------- 任务

  Future<GradingTask> createTask({
    required String name,
    required Paper paper,
    required AdvancedSettings settings,
    required List<String> answerSheetPaths,
  }) async {
    final task = GradingTask(
      id: 'task-${DateTime.now().microsecondsSinceEpoch}',
      name: name,
      paperId: paper.id,
      paperTitle: paper.title,
      className: students.isEmpty ? '' : students.first.className,
      subject: paper.subject,
      createdAt: DateTime.now(),
      status: TaskStatus.queued,
      settings: settings,
      progress: TaskProgress(
        totalStudents: answerSheetPaths.isEmpty ? 0 : buildStudentInputs(answerSheetPaths).length,
        totalQuestions: paper.questions.length,
      ),
    );
    await db.savePaper(paper);
    await db.saveTask(task);
    for (final path in answerSheetPaths) {
      await db.saveAttachment(
        id: 'att-${DateTime.now().microsecondsSinceEpoch}-${path.hashCode}',
        taskId: task.id,
        kind: DocumentKind.answerSheet.name,
        path: path,
        mime: 'image',
        pages: 1,
      );
    }
    tasks = await db.loadTasks();
    papers = await db.loadPapers();
    notifyListeners();
    return task;
  }

  Map<ModelPurpose, AiModelConfig> _modelsFor(AdvancedSettings settings) {
    final map = <ModelPurpose, AiModelConfig>{};
    for (final purpose in ModelPurpose.values) {
      final id = settings.modelFor(purpose);
      final model = id.isEmpty ? defaultModelFor(purpose) : modelById(id);
      if (model != null && model.enabled) map[purpose] = model;
    }
    if (!map.containsKey(ModelPurpose.ocrVision)) {
      final vision = models.where((m) => m.enabled && m.capabilities.vision).toList();
      if (vision.isNotEmpty) map[ModelPurpose.ocrVision] = vision.first;
    }
    if (!map.containsKey(ModelPurpose.solving)) {
      final m = defaultModelFor(ModelPurpose.solving);
      if (m != null) map[ModelPurpose.solving] = m;
    }
    if (!map.containsKey(ModelPurpose.subjectiveGrading)) {
      final m = defaultModelFor(ModelPurpose.subjectiveGrading);
      if (m != null) map[ModelPurpose.subjectiveGrading] = m;
    }
    return map;
  }

  /// 启动/继续任务。已有结果的学生会被跳过（断点续跑，不重复扣费）。
  Future<void> startTask(String taskId) async {
    final task = await db.loadTask(taskId);
    if (task == null) return;
    final paper = await db.loadPaper(task.paperId);
    if (paper == null) {
      lastError = '任务关联的试卷已不存在';
      notifyListeners();
      return;
    }
    final paths = await _answerSheetPaths(task.id);
    if (paths.isEmpty) {
      lastError = '该任务没有可用的答题卡文件，请重新创建任务并上传';
      notifyListeners();
      return;
    }

    final modelsFor = _modelsFor(task.settings);
    if (modelsFor.isEmpty) {
      lastError = '尚未配置可用的 AI 模型，请先在“AI 模型”中添加并启用';
      notifyListeners();
      return;
    }
    if (modelsFor[ModelPurpose.ocrVision] == null) {
      lastError = '缺少支持图片输入的视觉模型，无法识别答题卡';
      notifyListeners();
      return;
    }

    activeTask = task;
    activePaper = paper;
    activeEta = null;
    notifyListeners();

    final pipeline = GradingPipeline(invoke: aiClient.complete);
    final runner = TaskRunner(
      pipeline: pipeline,
      repository: db,
      eta: EtaEstimator.fromJson(task.etaJson),
      paper: paper,
      models: modelsFor,
      onProgress: (t, eta) {
        activeTask = t;
        activeEta = eta;
        notifier.update(
          title: '智阅 · ${t.name}',
          body: '${t.progress.percentInt}% · ${t.progress.currentStage.label} · ${eta.describe()}',
          progress: t.progress.percentInt,
        );
        notifyListeners();
      },
      onStudentDone: (result) {
        activeResults = [...activeResults.where((r) => r.student.id != result.student.id), result];
        notifyListeners();
      },
    );
    _runner = runner;
    try {
      final inputs = buildStudentInputs(paths);
      final summary = await runner.run(task: task, students: inputs);
      await notifier.done(body: '处理 ${summary.processed} 份答题卡，待复核 ${summary.reviewPending} 题');
      activeTask = await db.loadTask(taskId);
      await refreshResults(taskId);
      tasks = await db.loadTasks();
      notice = '任务已${summary.status.label}：处理 ${summary.processed} 份，失败 ${summary.failed} 份';
    } catch (e) {
      lastError = '任务执行失败：$e';
      activeTask = await db.loadTask(taskId);
    } finally {
      _runner = null;
      notifyListeners();
    }
  }

  Future<List<String>> _answerSheetPaths(String taskId) async {
    final rows = await db.answerSheetsOf(taskId);
    return rows;
  }

  void pauseTask() {
    _runner?.pause();
    notifyListeners();
  }

  void resumeTask() {
    _runner?.resume();
    notifyListeners();
  }

  void cancelTask() {
    _runner?.cancel();
    notifyListeners();
  }

  Future<void> refreshResults(String taskId) async {
    final task = await db.loadTask(taskId);
    if (task == null) return;
    final paper = await db.loadPaper(task.paperId);
    if (paper == null) return;
    activeTask = task;
    activePaper = paper;
    activeResults = await db.loadResults(taskId);
    activeStatistics = TaskStatistics.compute(paper: paper, results: activeResults);
    notifyListeners();
  }

  // --------------------------------------------------------------- 复核

  Future<void> applyReview({
    required String taskId,
    required String studentId,
    required String questionId,
    required double newScore,
    required String reason,
    required String reviewer,
  }) async {
    final paper = await db.loadPaper((await db.loadTask(taskId))!.paperId);
    if (paper == null) return;
    final question = paper.questions.firstWhere((q) => q.id == questionId);
    final results = await db.loadResults(taskId);
    final index = results.indexWhere((r) => r.student.id == studentId);
    if (index < 0) return;
    final result = results[index];
    final current = result.scores[questionId];
    if (current == null) return;
    final engine = GradingEngine();
    final out = engine.applyTeacherOverride(
      question: question,
      current: current,
      studentId: studentId,
      newScore: newScore,
      reason: reason,
      reviewer: reviewer,
    );
    final scores = Map<String, ScoreResult>.from(result.scores)..[questionId] = out.score;
    final updated = result.copyWith(
      scores: scores,
      reviewRecords: [...result.reviewRecords, out.record],
      updatedAt: DateTime.now(),
    );
    await db.saveReview(taskId: taskId, result: updated, record: out.record);
    await refreshResults(taskId);
  }

  Future<void> confirmStudent(String taskId, String studentId) async {
    final results = await db.loadResults(taskId);
    final index = results.indexWhere((r) => r.student.id == studentId);
    if (index < 0) return;
    final result = results[index];
    final scores = result.scores.map((k, v) => MapEntry(
          k,
          v.status == ScoreStatus.needsReview ? v.copyWith(status: ScoreStatus.confirmed, reviewReasons: const {}) : v.copyWith(status: ScoreStatus.confirmed),
        ));
    final updated = result.copyWith(scores: scores, confirmed: true, updatedAt: DateTime.now());
    await db.saveStudentResult(updated);
    await refreshResults(taskId);
  }

  Future<void> confirmAll(String taskId) async {
    final results = await db.loadResults(taskId);
    for (final r in results) {
      final scores = r.scores.map((k, v) => MapEntry(
            k,
            v.status.isFinal ? v : v.copyWith(status: ScoreStatus.confirmed, reviewReasons: const {}),
          ));
      await db.saveStudentResult(r.copyWith(scores: scores, confirmed: true, updatedAt: DateTime.now()));
    }
    await refreshResults(taskId);
  }

  // --------------------------------------------------------------- 导出

  Uint8List buildExport({required ExportConfig config}) {
    final stats = activeStatistics;
    final paper = activePaper;
    final task = activeTask;
    if (stats == null || paper == null || task == null) {
      throw StateError('没有可导出的成绩数据');
    }
    return exportService.buildBytes(
      paper: paper,
      statistics: stats,
      config: config,
      taskName: task.name,
    );
  }

  Future<String?> exportToFile({required ExportConfig config}) async {
    final bytes = buildExport(config: config);
    final path = await exportService.saveToUserLocation(
      bytes: bytes,
      suggestedName: config.fileName,
      preferredDir: settings.exportDir,
    );
    if (path != null) notice = '已导出：$path';
    notifyListeners();
    return path;
  }

  // --------------------------------------------------------------- 数据

  Future<String?> backup() async {
    final raw = await db.exportBackup();
    final dir = await FilePicker.platform.getDirectoryPath(dialogTitle: '选择备份目录');
    if (dir == null) return null;
    final file = File('$dir/zhique-backup-${DateTime.now().millisecondsSinceEpoch}.json');
    await file.writeAsString(raw);
    notice = '备份已保存：${file.path}';
    notifyListeners();
    return file.path;
  }

  Future<int?> restore() async {
    final picked = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['json']);
    final path = picked?.files.single.path;
    if (path == null) return null;
    final raw = await File(path).readAsString();
    final count = await db.importBackup(raw);
    await refreshAll();
    notice = '已恢复 $count 条记录';
    notifyListeners();
    return count;
  }

  Future<void> clearCache() async {
    await db.clearCache();
    notice = '运行日志与缓存已清理';
    notifyListeners();
  }

  Future<void> deleteTask(String taskId) async {
    await db.deleteTask(taskId);
    tasks = await db.loadTasks();
    if (activeTask?.id == taskId) {
      activeTask = null;
      activeResults = [];
      activeStatistics = null;
    }
    notifyListeners();
  }

  Future<void> refreshAll() async {
    tasks = await db.loadTasks();
    papers = await db.loadPapers();
    students = await db.loadStudents();
    models = await db.loadModels();
    notifyListeners();
  }

  /// 导出任务日志（脱敏后），用于排障。
  Future<String> exportLogs(String taskId) async {
    final logs = await db.loadLogs(taskId);
    return logs.map((e) => '${e.at.toIso8601String()} [${e.level}] ${e.message}').join('\n');
  }

  String get versionLabel => '1.0.0';
  String get buildNumberLabel => '1';
  String get buildDateLabel => '2026-05-20';
  String get appName => '智阅';
  String get appSubtitle => '智能 AI 阅卷系统';
  String get developer => '炸裂小學生';
}
