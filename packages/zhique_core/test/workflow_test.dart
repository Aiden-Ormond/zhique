import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:zhique_core/zhique_core.dart';

AiModelConfig _model(String id, {bool vision = true}) => AiModelConfig(
      id: id,
      displayName: '测试模型-$id',
      provider: ProviderKind.customOpenAi,
      baseUrl: 'https://fake.invalid/v1',
      modelId: 'fake-model',
      apiKeyRef: 'k',
      capabilities: ModelCapabilities(
        vision: vision,
        nativeSearch: false,
        thinkingLevels: const {ThinkingLevel.standard, ThinkingLevel.deep},
        jsonMode: true,
      ),
      purposes: const {ModelPurpose.ocrVision, ModelPurpose.solving, ModelPurpose.subjectiveGrading},
    );

Paper _paper() => const Paper(
      id: 'p1',
      title: '高三历史月考试卷',
      subject: '历史',
      questions: [
        Question(
          id: 'q1',
          number: '1',
          stem: '辛亥革命的历史意义是什么？',
          maxScore: 6,
          type: QuestionType.subjective,
          standardAnswer: '推翻清王朝，结束君主专制制度，传播民主共和观念。',
          rubric: [
            RubricPoint(id: 'p1', title: '推翻清王朝统治', score: 2, keywords: ['推翻', '清王朝']),
            RubricPoint(id: 'p2', title: '结束君主专制制度', score: 2, keywords: ['君主专制']),
            RubricPoint(id: 'p3', title: '传播民主共和观念', score: 2, keywords: ['民主共和']),
          ],
        ),
        Question(
          id: 'q2',
          number: '2',
          stem: '下列属于辛亥革命成果的是（ ）',
          maxScore: 2,
          type: QuestionType.objective,
          standardAnswer: 'A,C',
        ),
      ],
    );

class FakeAi {
  FakeAi();

  int calls = 0;
  final List<AiRequest> requests = [];
  final Set<String> failingPurposes = {};
  final Set<String> jsonBrokenPurposes = {};

  Future<AiResponse> call(AiModelConfig model, AiRequest req) async {
    calls++;
    requests.add(req);
    if (failingPurposes.contains(req.purpose)) {
      throw AiException(AiErrorKind.server, '模拟服务端错误 500', provider: model.provider);
    }
    final payload = switch (req.purpose) {
      'ocr_answer_sheet' => {
          'student': {'name': '李四', 'studentNo': '2024002', 'className': '高三(2)班', 'identityConfirmed': true},
          'questions': [
            {'number': '1', 'answer': {'text': '推翻了清王朝，结束了君主专制制度', 'confidence': 0.93}},
            {'number': '2', 'answer': {'text': 'CA', 'confidence': 0.99}},
            {'number': '99', 'answer': {'text': '多余内容'}},
          ],
          'pageIssues': <String>[],
        },
      'independent_solve' => {
          'answer': '推翻清王朝统治，结束君主专制制度，传播民主共和观念',
          'steps': ['分析政治影响', '分析思想影响'],
          'formulas': <String>[],
          'knowledgePoints': ['辛亥革命', '君主专制'],
          'confidence': 0.86,
        },
      _ when req.purpose.startsWith('grade_') => {
          'points': [
            {'pointId': 'p1', 'level': 'full', 'evidence': '推翻了清王朝'},
            {'pointId': 'p2', 'level': 'full', 'evidence': '结束了君主专制制度'},
            {'pointId': 'p3', 'level': 'none', 'evidence': '未提及民主共和'},
          ],
          'rationale': '学生答出前两个知识点，未涉及民主共和观念传播。',
          'confidence': 0.9,
        },
      _ => {'ok': true},
    };
    if (jsonBrokenPurposes.contains(req.purpose)) {
      return AiResponse(text: '（模型没有返回 JSON）', modelId: model.modelId);
    }
    return AiResponse(
      text: '```json\n${jsonEncode(payload)}\n```',
      modelId: model.modelId,
      citations: req.webSearch
          ? const [AiCitation(title: '教育部资料', url: 'https://edu.example/x')]
          : const [],
      usage: const AiUsage(promptTokens: 100, completionTokens: 50),
    );
  }
}

class InMemoryRepo implements TaskRepository {
  final Map<String, GradingTask> tasks = {};
  final Map<String, StudentResult> results = {};
  final List<TaskLogEntry> logs = [];
  int saveCount = 0;

  @override
  Future<void> appendLog(TaskLogEntry entry) async => logs.add(entry);

  @override
  Future<StudentResult?> loadStudentResult(String taskId, String studentId) async =>
      results['$taskId::$studentId'];

  @override
  Future<void> saveStudentResult(StudentResult result) async {
    results['${result.taskId}::${result.student.id}'] = result;
  }

  @override
  Future<void> saveTask(GradingTask task) async {
    tasks[task.id] = task;
    saveCount++;
  }
}

void main() {
  group('剩余时间估算', () {
    test('样本不足时显示“正在估算剩余时间”', () {
      final eta = EtaEstimator();
      final estimate = eta.estimate(
        remaining: const RemainingWork(cards: 10, questions: 120),
        elapsed: const Duration(minutes: 1),
      );
      expect(estimate.insufficient, isTrue);
      expect(estimate.describe(), contains('正在估算'));
    });

    test('样本充足时基于真实耗时估算，并随剩余量线性变化', () {
      final eta = EtaEstimator();
      final base = DateTime(2026, 1, 1, 10);
      for (var i = 0; i < 6; i++) {
        eta.recordCard(seconds: 6, studentId: 's$i', at: base.add(Duration(minutes: i)));
        eta.recordQuestions(seconds: 24, questions: 12, studentId: 's$i', at: base.add(Duration(minutes: i)));
      }
      final small = eta.estimate(
        remaining: const RemainingWork(cards: 2, questions: 24),
        elapsed: const Duration(minutes: 3),
        now: base,
      );
      final large = eta.estimate(
        remaining: const RemainingWork(cards: 4, questions: 48),
        elapsed: const Duration(minutes: 3),
        now: base,
      );
      expect(small.insufficient, isFalse);
      expect(small.remainingMedian!.inSeconds, closeTo(12 + 48, 3));
      expect(large.remainingMedian!.inSeconds, greaterThan(small.remainingMedian!.inSeconds));
      expect(small.etaTime, isNotNull);
      expect(small.describe(), contains('预计'));
    });

    test('耗时波动大时输出时间区间而非精确值', () {
      final eta = EtaEstimator();
      final base = DateTime(2026, 1, 1, 10);
      final durations = [2.0, 30.0, 3.0, 28.0, 4.0, 26.0];
      for (var i = 0; i < durations.length; i++) {
        eta.recordQuestions(seconds: durations[i], questions: 4, at: base.add(Duration(seconds: i)));
      }
      for (var i = 0; i < 4; i++) {
        eta.recordCard(seconds: 5, at: base.add(Duration(seconds: i)));
      }
      final estimate = eta.estimate(
        remaining: const RemainingWork(cards: 5, questions: 40),
        elapsed: const Duration(minutes: 5),
        now: base,
      );
      expect(estimate.insufficient, isFalse);
      expect(estimate.spreadRatio, greaterThan(0.35));
      expect(estimate.describe(), contains('～'));
    });
  });

  group('阅卷流水线', () {
    test('独立解题请求不包含教师标准答案', () async {
      final ai = FakeAi();
      final pipeline = GradingPipeline(invoke: ai.call);
      await pipeline.solvePaper(
        paper: _paper(),
        model: _model('m1'),
        settings: const AdvancedSettings(),
      );
      final solveRequests = ai.requests.where((r) => r.purpose == 'independent_solve');
      expect(solveRequests, isNotEmpty);
      for (final r in solveRequests) {
        expect(r.userPrompt.contains('推翻清王朝，结束君主专制制度，传播民主共和观念。'), isFalse);
        expect(r.userPrompt, contains('辛亥革命的历史意义是什么？'));
      }
    });

    test('识别合并多页、未知题号被忽略并记录问题', () async {
      final ai = FakeAi();
      final pipeline = GradingPipeline(invoke: ai.call);
      final recon = await pipeline.recognize(
        paper: _paper(),
        pages: [
          AiImage(bytes: Uint8List(0), mimeType: 'image/png'),
          AiImage(bytes: Uint8List(0), mimeType: 'image/png'),
        ],
        model: _model('m1'),
        settings: const AdvancedSettings(),
      );
      expect(recon.answers.keys, containsAll(['q1', 'q2']));
      expect(recon.answers['q1']!.text, contains('推翻了清王朝'));
      expect(recon.issues.any((e) => e.contains('99')), isTrue);
      expect(recon.student?.name, '李四');
    });

    test('整卷评分：主观题按评分点计分，客观题本地判分', () async {
      final ai = FakeAi();
      final pipeline = GradingPipeline(invoke: ai.call);
      final solved = await pipeline.solvePaper(
        paper: _paper(),
        model: _model('m1'),
        settings: const AdvancedSettings(),
      );
      final outcome = await pipeline.gradeStudent(
        paper: _paper(),
        student: const Student(id: 's1', name: '李四', studentNo: '2024002', className: '高三(2)班'),
        taskId: 't1',
        answers: {
          'q1': const OcrAnswer(questionId: 'q1', text: '推翻了清王朝，结束了君主专制制度', confidence: 0.93),
          'q2': const OcrAnswer(questionId: 'q2', text: 'CA', confidence: 0.99),
        },
        solved: solved,
        models: {
          ModelPurpose.ocrVision: _model('m1'),
          ModelPurpose.solving: _model('m1'),
          ModelPurpose.subjectiveGrading: _model('m1'),
        },
        settings: const AdvancedSettings(),
      );
      expect(outcome.studentResult.scores['q1']!.score, 4);
      expect(outcome.studentResult.scores['q2']!.score, 2);
      expect(outcome.studentResult.totalScore, 6);
      expect(outcome.errors, isEmpty);
    });

    test('单题模型失败不影响其他题，且被标记为失败待人工处理', () async {
      final ai = FakeAi()..failingPurposes.add('grade_q1');
      final pipeline = GradingPipeline(invoke: ai.call);
      final outcome = await pipeline.gradeStudent(
        paper: _paper(),
        student: const Student(id: 's1', name: '李四', studentNo: '1'),
        taskId: 't1',
        answers: {
          'q1': const OcrAnswer(questionId: 'q1', text: '推翻了清王朝'),
          'q2': const OcrAnswer(questionId: 'q2', text: 'A,C'),
        },
        solved: const {},
        models: {
          ModelPurpose.ocrVision: _model('m1'),
          ModelPurpose.subjectiveGrading: _model('m1'),
        },
        settings: const AdvancedSettings(),
      );
      expect(outcome.studentResult.scores['q1']!.status, ScoreStatus.failed);
      expect(outcome.studentResult.scores['q2']!.score, 2);
      expect(outcome.errors.single, contains('q1'.toUpperCase().isEmpty ? '' : '第1题'));
    });

    test('相同请求命中缓存，不重复消耗模型调用', () async {
      final ai = FakeAi();
      final pipeline = GradingPipeline(invoke: ai.call);
      final model = _model('m1');
      final settings = const AdvancedSettings();
      await pipeline.solvePaper(paper: _paper(), model: model, settings: settings);
      final callsAfterFirst = ai.calls;
      await pipeline.solvePaper(paper: _paper(), model: model, settings: settings);
      expect(ai.calls, callsAfterFirst, reason: '第二次应全部命中缓存');
    });
  });

  group('任务执行器', () {
    GradingTask _task() => GradingTask(
          id: 't1',
          name: '高三历史月考',
          paperId: 'p1',
          createdAt: DateTime(2026, 1, 1),
          status: TaskStatus.queued,
          settings: const AdvancedSettings(
            modelByPurpose: {
              ModelPurpose.ocrVision: 'm1',
              ModelPurpose.solving: 'm1',
              ModelPurpose.subjectiveGrading: 'm1',
            },
          ),
          progress: const TaskProgress(totalStudents: 2, totalQuestions: 2),
        );

    List<StudentInput> _students() => [
          StudentInput(
            student: const Student(id: 's1', name: '李四', studentNo: '2024002'),
            pages: [AiImage(bytes: Uint8List(0), mimeType: 'image/png')],
          ),
          StudentInput(
            student: const Student(id: 's2', name: '王五', studentNo: '2024003'),
            pages: [AiImage(bytes: Uint8List(0), mimeType: 'image/png')],
          ),
        ];

    test('完整跑完任务：真实进度、真实 ETA 样本、逐份持久化', () async {
      final ai = FakeAi();
      final repo = InMemoryRepo();
      final eta = EtaEstimator();
      final pipeline = GradingPipeline(invoke: ai.call);
      var lastPercent = 0.0;
      final runner = TaskRunner(
        pipeline: pipeline,
        repository: repo,
        eta: eta,
        paper: _paper(),
        models: {
          ModelPurpose.ocrVision: _model('m1'),
          ModelPurpose.solving: _model('m1'),
          ModelPurpose.subjectiveGrading: _model('m1'),
        },
        onProgress: (task, estimate) {
          expect(task.progress.percent, greaterThanOrEqualTo(lastPercent));
          lastPercent = task.progress.percent;
        },
      );

      final summary = await runner.run(task: _task(), students: _students());
      expect(summary.status, TaskStatus.completed);
      expect(summary.processed, 2);
      expect(summary.failed, 0);
      expect(repo.results.length, 2);
      expect(eta.stats(EtaEstimator.stageCard).count, 2);
      expect(lastPercent, greaterThan(0.9));
      expect(repo.tasks['t1']!.status, TaskStatus.completed);
      expect(repo.logs, isNotEmpty);
    });

    test('重复运行不会重复调用模型（断点续跑）', () async {
      final ai = FakeAi();
      final repo = InMemoryRepo();
      final pipeline = GradingPipeline(invoke: ai.call);
      TaskRunner runner() => TaskRunner(
            pipeline: pipeline,
            repository: repo,
            eta: EtaEstimator(),
            paper: _paper(),
            models: {
              ModelPurpose.ocrVision: _model('m1'),
              ModelPurpose.solving: _model('m1'),
              ModelPurpose.subjectiveGrading: _model('m1'),
            },
          );

      await runner().run(task: _task(), students: _students());
      final callsAfterFirst = ai.calls;
      final second = await runner().run(task: _task(), students: _students());
      expect(second.skipped, 2);
      expect(ai.calls, callsAfterFirst);
    });

    test('取消任务：不处理剩余学生，状态为 cancelled', () async {
      final ai = FakeAi();
      final runner = TaskRunner(
        pipeline: GradingPipeline(invoke: ai.call),
        repository: InMemoryRepo(),
        eta: EtaEstimator(),
        paper: _paper(),
        models: {
          ModelPurpose.ocrVision: _model('m1'),
          ModelPurpose.solving: _model('m1'),
          ModelPurpose.subjectiveGrading: _model('m1'),
        },
      );
      runner.cancel();
      final summary = await runner.run(task: _task(), students: _students());
      expect(summary.status, TaskStatus.cancelled);
      expect(summary.processed, 0);
    });

    test('单个学生失败不中断整个任务（部分失败）', () async {
      final ai = FakeAi()..failingPurposes.add('ocr_answer_sheet');
      final repo = InMemoryRepo();
      final summary = await TaskRunner(
        pipeline: GradingPipeline(invoke: ai.call),
        repository: repo,
        eta: EtaEstimator(),
        paper: _paper(),
        models: {
          ModelPurpose.ocrVision: _model('m1'),
          ModelPurpose.solving: _model('m1'),
          ModelPurpose.subjectiveGrading: _model('m1'),
        },
      ).run(task: _task(), students: _students());
      expect(summary.status, TaskStatus.partiallyFailed);
      expect(summary.failed, 2);
      expect(summary.errors.length, 2);
    });
  });

  group('成绩统计', () {
    Paper paper = _paper();

    StudentResult result(String id, String name, double q1, double q2, {bool confirmed = false, String no = '001'}) =>
        StudentResult(
          student: Student(id: id, name: name, studentNo: no, className: '高三(2)班'),
          taskId: 't1',
          scores: {
            'q1': ScoreResult(questionId: 'q1', score: q1, maxScore: 6, status: ScoreStatus.aiScored),
            'q2': ScoreResult(questionId: 'q2', score: q2, maxScore: 2, status: ScoreStatus.aiScored),
          },
          confirmed: confirmed,
        );

    test('未确认成绩不生成排名，并说明原因', () {
      final stats = TaskStatistics.compute(
        paper: paper,
        results: [result('s1', '甲', 6, 2), result('s2', '乙', 4, 0)],
      );
      expect(stats.rankingAvailable, isFalse);
      expect(stats.rankingNote, contains('尚未由教师确认'));
      expect(stats.average, closeTo(6, 1e-9));
      expect(stats.highest, 8);
      expect(stats.lowest, 4);
      expect(stats.count, 2);
    });

    test('成绩确认后生成排名，同分同名次', () {
      final stats = TaskStatistics.compute(
        paper: paper,
        results: [
          result('s1', '甲', 6, 2, confirmed: true, no: '001'),
          result('s2', '乙', 6, 2, confirmed: true, no: '002'),
          result('s3', '丙', 2, 0, confirmed: true, no: '003'),
        ],
      );
      expect(stats.rankingAvailable, isTrue);
      expect(stats.ranked.map((e) => e.rank).toList(), [1, 1, 3]);
      expect(stats.distribution.first.count, 2);
      expect(stats.passRate, closeTo(2 / 3, 1e-9));
    });
  });
}
