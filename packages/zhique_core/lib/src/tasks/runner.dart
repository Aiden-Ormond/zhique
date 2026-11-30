import 'dart:async';
import 'dart:convert';

import '../ai/ai_client.dart';
import '../models/ai_model.dart';
import '../models/enums.dart';
import '../models/paper.dart';
import '../models/student.dart';
import 'eta.dart';
import '../grading/pipeline.dart';
import 'task.dart';

/// 一个待处理的学生答题卡输入。
class StudentInput {
  const StudentInput({required this.student, required this.pages});
  final Student student;
  final List<AiImage> pages;
}

/// 任务日志（不包含学生答案正文与任何密钥）。
class TaskLogEntry {
  const TaskLogEntry({
    required this.at,
    required this.taskId,
    this.studentId,
    this.questionId,
    this.level = 'info',
    this.message = '',
    this.model = '',
    this.durationMs = 0,
    this.tokens = 0,
  });

  final DateTime at;
  final String taskId;
  final String? studentId;
  final String? questionId;
  final String level;
  final String message;
  final String model;
  final int durationMs;
  final int tokens;

  Map<String, dynamic> toJson() => {
        'at': at.toIso8601String(),
        'taskId': taskId,
        'studentId': studentId,
        'questionId': questionId,
        'level': level,
        'message': message,
        'model': model,
        'durationMs': durationMs,
        'tokens': tokens,
      };
}

/// 日志脱敏：任何形如 sk-... / 长随机串的密钥都要抹掉，学生答案不进日志。
class LogRedactor {
  static final RegExp _keyPattern =
      RegExp(r'(sk-[A-Za-z0-9_\-]{6,}|AIza[0-9A-Za-z_\-]{10,}|[A-Fa-f0-9]{32,})');

  static String redact(String input) => input.replaceAll(_keyPattern, '***');

  static String summarizeError(Object error) {
    final text = error.toString();
    return redact(text.length > 300 ? '${text.substring(0, 300)}…' : text);
  }
}

/// 任务持久化接口（由 App 层用 SQLite 实现）。
abstract class TaskRepository {
  Future<void> saveTask(GradingTask task);
  Future<void> saveStudentResult(StudentResult result);
  Future<StudentResult?> loadStudentResult(String taskId, String studentId);
  Future<void> appendLog(TaskLogEntry entry);
}

class TaskRunSummary {
  const TaskRunSummary({
    required this.taskId,
    required this.status,
    required this.processed,
    required this.skipped,
    required this.failed,
    required this.reviewPending,
    required this.elapsed,
    required this.errors,
  });

  final String taskId;
  final TaskStatus status;
  final int processed;
  final int skipped;
  final int failed;
  final int reviewPending;
  final Duration elapsed;
  final List<String> errors;
}

/// 任务执行器：真实进度、真实剩余时间、可暂停/恢复/取消、可断点续跑。
///
/// 设计原则
///  * 每处理完一份答题卡立即持久化（崩溃/关闭后可续跑，不重复调用模型）；
///  * 单个学生失败只累计 failedCards，不中断整体；
///  * 进度与 ETA 全部来自真实计数与真实耗时样本。
class TaskRunner {
  TaskRunner({
    required this.pipeline,
    required this.repository,
    required this.eta,
    required this.paper,
    required this.models,
    this.onProgress,
    this.onStudentDone,
  });

  final GradingPipeline pipeline;
  final TaskRepository repository;
  final EtaEstimator eta;
  final Paper paper;
  final Map<ModelPurpose, AiModelConfig> models;
  final void Function(GradingTask task, EtaEstimate eta)? onProgress;
  final void Function(StudentResult result)? onStudentDone;

  bool _running = false;
  bool _paused = false;
  bool _cancelled = false;
  Completer<void>? _resumeSignal;

  bool get isRunning => _running;
  bool get isPaused => _paused;
  bool get isCancelled => _cancelled;

  /// 暂停：当前正在进行的模型调用允许完成，之后不再启动新学生。
  void pause() {
    _paused = true;
    _resumeSignal ??= Completer<void>();
  }

  void resume() {
    _paused = false;
    final signal = _resumeSignal;
    _resumeSignal = null;
    if (signal != null && !signal.isCompleted) signal.complete();
  }

  /// 取消：已完成的学生结果保留，未完成的丢弃。
  void cancel() {
    _cancelled = true;
    resume();
  }

  Future<TaskRunSummary> run({
    required GradingTask task,
    required List<StudentInput> students,
    List<Question>? questionsToSolve,
  }) async {
    if (_running) throw StateError('任务正在运行中');
    _running = true;
    final startedAt = DateTime.now();
    var progress = task.progress.copyWith(
      totalStudents: students.length,
      totalQuestions: paper.questions.length,
      startedAt: task.progress.startedAt ?? startedAt,
      currentStage: WorkStage.ocrRecognition,
      stageMessage: '准备识别答题卡',
    );
    var current = task.copyWith(status: TaskStatus.recognizing, progress: progress);
    final errors = <String>[];
    var processed = 0;
    var skipped = 0;
    var failed = 0;

    await repository.saveTask(current);
    _notify(current);

    try {
      // 阶段一：AI 独立解题（整卷一次，先于读取教师答案进入评分流程）。
      final solveModel = models[ModelPurpose.solving] ?? models[ModelPurpose.ocrVision];
      Map<String, SolvedQuestion> solved = {};
      if (solveModel != null) {
        current = current.copyWith(
          status: TaskStatus.solving,
          progress: progress.copyWith(currentStage: WorkStage.independentSolve, stageMessage: 'AI 独立解题'),
        );
        _notify(current);
        solved = await pipeline.solvePaper(
          paper: paper,
          model: solveModel,
          settings: current.settings,
          only: questionsToSolve,
        );
        progress = progress.copyWith(solvedQuestions: solved.length);
        current = current.copyWith(progress: progress);
        await repository.saveTask(current);
      }

      // 阶段二：逐份答题卡识别 + 评分。
      current = current.copyWith(
        status: TaskStatus.grading,
        progress: progress.copyWith(currentStage: WorkStage.grading, stageMessage: '识别与评分'),
      );
      for (final input in students) {
        if (_cancelled) break;
        if (_paused) {
          current = current.copyWith(status: TaskStatus.paused);
          await repository.saveTask(current);
          _notify(current);
          final signal = _resumeSignal ??= Completer<void>();
          await signal.future;
          if (_cancelled) break;
          current = current.copyWith(status: TaskStatus.grading);
          _notify(current);
        }

        final studentId = input.student.id;
        final cached = await repository.loadStudentResult(task.id, studentId);
        if (cached != null && cached.scores.isNotEmpty) {
          skipped++;
          processed++;
          progress = progress.copyWith(
            processedCards: processed,
            gradedQuestions: progress.gradedQuestions +
                cached.scores.values.where((s) => s.status != ScoreStatus.failed).length,
            reviewPending: progress.reviewPending + cached.reviewCount,
          );
          current = current.copyWith(progress: progress);
          _notify(current);
          continue;
        }

        final sw = Stopwatch()..start();
        try {
          final recon = await pipeline.recognize(
            paper: paper,
            pages: input.pages,
            model: models[ModelPurpose.ocrVision] ?? models[ModelPurpose.solving]!,
            settings: current.settings,
          );
          if (recon.failed) {
            throw StateError('答题卡识别失败：${recon.issues.join('；')}');
          }
          final student = _mergeStudent(input.student, recon.student);
          final outcome = await pipeline.gradeStudent(
            paper: paper,
            student: student,
            taskId: task.id,
            answers: recon.answers,
            solved: solved,
            models: models,
            settings: current.settings,
            ocrCalls: recon.calls,
          );
          sw.stop();

          final result = StudentResult(
            student: student,
            taskId: task.id,
            answers: recon.answers,
            scores: outcome.studentResult.scores,
            ocrIssues: recon.issues,
            confirmed: false,
            updatedAt: DateTime.now(),
          );
          await repository.saveStudentResult(result);
          onStudentDone?.call(result);

          eta.recordCard(seconds: sw.elapsedMilliseconds / 1000, studentId: studentId);
          final scored = result.scores.length;
          eta.recordQuestions(seconds: sw.elapsedMilliseconds / 1000, questions: scored, studentId: studentId);

          processed++;
          progress = progress.copyWith(
            processedCards: processed,
            gradedQuestions: progress.gradedQuestions + scored,
            reviewPending: progress.reviewPending + result.reviewCount,
            currentStage: WorkStage.grading,
            stageMessage: '已处理 ${student.displayName}',
          );
          errors.addAll(outcome.errors.map((e) => '${student.displayName}：$e'));
          await repository.appendLog(TaskLogEntry(
            at: DateTime.now(),
            taskId: task.id,
            studentId: studentId,
            message: '答题卡处理完成：${scored} 题，待复核 ${result.reviewCount} 题',
            durationMs: sw.elapsedMilliseconds,
            tokens: outcome.aiCalls,
          ));
        } catch (e) {
          sw.stop();
          failed++;
          progress = progress.copyWith(failedCards: progress.failedCards + 1);
          errors.add('${input.student.displayName}：处理失败（${LogRedactor.summarizeError(e)}）');
          await repository.appendLog(TaskLogEntry(
            at: DateTime.now(),
            taskId: task.id,
            studentId: studentId,
            level: 'error',
            message: '答题卡处理失败：${LogRedactor.summarizeError(e)}',
            durationMs: sw.elapsedMilliseconds,
          ));
        }

        current = current.copyWith(progress: progress);
        await repository.saveTask(current);
        _notify(current);
      }

      final status = _cancelled
          ? TaskStatus.cancelled
          : (failed > 0 ? TaskStatus.partiallyFailed : TaskStatus.completed);
      progress = progress.copyWith(
        finishedAt: DateTime.now(),
        stageMessage: _cancelled ? '已取消' : (failed > 0 ? '部分答题卡失败' : '全部完成'),
      );
      current = current.copyWith(
        status: status,
        progress: progress,
        etaJson: eta.estimate(remaining: const RemainingWork(), elapsed: progress.elapsed).toJson(),
      );
      await repository.saveTask(current);
      _notify(current);

      return TaskRunSummary(
        taskId: task.id,
        status: status,
        processed: processed,
        skipped: skipped,
        failed: failed,
        reviewPending: progress.reviewPending,
        elapsed: progress.elapsed,
        errors: errors,
      );
    } finally {
      _running = false;
    }
  }

  void _notify(GradingTask task) {
    final estimate = eta.estimate(remaining: task.progress.remaining, elapsed: task.progress.elapsed);
    onProgress?.call(task, estimate);
  }

  Student _mergeStudent(Student base, Student? recognized) {
    if (recognized == null) return base;
    final name = recognized.name.trim().isNotEmpty ? recognized.name : base.name;
    final confirmed = recognized.identityConfirmed && name.trim().isNotEmpty;
    return base.copyWith(
      name: name,
      studentNo: recognized.studentNo.trim().isNotEmpty ? recognized.studentNo : base.studentNo,
      className: recognized.className.trim().isNotEmpty ? recognized.className : base.className,
      tempCode: base.tempCode,
      identityConfirmed: confirmed,
    );
  }

  /// 续跑：从数据库已有结果继续（不重复调用模型）。
  static String encodeEta(EtaEstimator eta) => jsonEncode(eta.toJson());
}
