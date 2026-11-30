import 'dart:convert';

import '../tasks/task.dart';

import '../ai/ai_client.dart';
import '../ai/prompts.dart';
import '../models/ai_model.dart';
import '../models/enums.dart';
import '../models/paper.dart';
import '../models/student.dart';
import 'comparison.dart';
import 'grading_engine.dart';
import 'rubric_engine.dart';

/// 统一 AI 调用入口（可注入 mock，便于离线测试与错误注入）。
typedef AiInvoker = Future<AiResponse> Function(AiModelConfig model, AiRequest request);

/// 一道题的独立解题结果 + 元数据。
class SolvedQuestion {
  const SolvedQuestion({required this.result, required this.aiCalls, this.error = ''});
  final SolveResult? result;
  final int aiCalls;
  final String error;
}

/// 一个学生的阅卷结果。
class StudentOutcome {
  const StudentOutcome({
    required this.studentResult,
    required this.aiCalls,
    required this.errors,
    required this.seconds,
  });

  final StudentResult studentResult;
  final int aiCalls;
  final List<String> errors;
  final double seconds;
}

/// 阅卷流水线：识别 → 独立解题 → 比对 → 评分 → 复核判定。
///
/// 关键约束：
///  * 独立解题仅接收题干，构造请求时不包含教师标准答案；
///  * 已完成的题目不会重复调用模型（进程内缓存 + 上层持久化缓存）；
///  * 单题失败只影响该题，不中断整份答题卡/整个班级。
class GradingPipeline {
  GradingPipeline({
    required this.invoke,
    Prompts? prompts,
    GradingEngine? engine,
    AnswerComparator? comparator,
    this.maxConcurrency = 1,
  })  : _prompts = prompts ?? Prompts(),
        _engine = engine ?? GradingEngine(),
        _comparator = comparator ?? AnswerComparator();

  final AiInvoker invoke;
  final GradingEngine _engine;
  final AnswerComparator _comparator;
  final Prompts _prompts;
  final int maxConcurrency;

  final Map<String, AiResponse> _cache = {};
  int _aiCalls = 0;

  int get aiCalls => _aiCalls;
  void resetCounters() => _aiCalls = 0;

  String cacheKey(AiModelConfig model, AiRequest req, {List<int> imageHash = const []}) {
    final payload = [
      model.id,
      model.modelIdFor(req.thinking),
      req.thinking.name,
      req.webSearch ? 'search' : 'nosearch',
      req.purpose,
      req.userPrompt,
      base64Encode(imageHash),
    ].join('|');
    return base64Encode(utf8.encode(payload)).substring(0, 64);
  }

  Future<AiResponse> _call(
    AiModelConfig model,
    AiRequest req, {
    List<int> imageHash = const [],
    bool useCache = true,
  }) async {
    final key = cacheKey(model, req, imageHash: imageHash);
    if (useCache && _cache.containsKey(key)) return _cache[key]!;
    _aiCalls++;
    final resp = await invoke(model, req);
    _cache[key] = resp;
    return resp;
  }

  // ------------------------------------------------------------ 独立解题

  /// 逐题独立解题。此方法**不接收**标准答案参数，从接口上保证“先解题后看答案”。
  Future<Map<String, SolvedQuestion>> solvePaper({
    required Paper paper,
    required AiModelConfig model,
    required AdvancedSettings settings,
    List<Question>? only,
  }) async {
    final out = <String, SolvedQuestion>{};
    for (final q in only ?? paper.questions) {
      try {
        final resp = await _call(
          model,
          AiRequest(
            systemPrompt: _prompts.solveSystem(searchEnabled: settings.searchEnabled),
            userPrompt: _prompts.solveUser(question: q),
            purpose: 'independent_solve',
            jsonMode: true,
            thinking: settings.thinking,
            webSearch: settings.searchEnabled,
            maxTokens: 4096,
          ),
        );
        final json = tryParseJsonObject(resp.text) ?? const <String, dynamic>{};
        final result = SolveResult(
          questionId: q.id,
          answer: '${json['answer'] ?? resp.text}',
          steps: ((json['steps'] as List?) ?? const []).map((e) => '$e').toList(),
          formulas: ((json['formulas'] as List?) ?? const []).map((e) => '$e').toList(),
          knowledgePoints:
              ((json['knowledgePoints'] as List?) ?? const []).map((e) => '$e').toList(),
          confidence: (json['confidence'] as num?)?.toDouble() ?? 0.7,
          modelId: model.modelIdFor(settings.thinking),
          thinking: settings.thinking,
          searchUsed: settings.searchEnabled,
          citations: resp.citations.map((e) => e.url).toList(),
          createdAt: DateTime.now(),
        );
        out[q.id] = SolvedQuestion(result: result, aiCalls: 1);
      } on AiException catch (e) {
        out[q.id] = SolvedQuestion(result: null, aiCalls: 1, error: e.message);
      }
    }
    return out;
  }

  // --------------------------------------------------------------- 识别

  /// OCR：多页识别并合并为题目答案映射。
  Future<({
    Map<String, OcrAnswer> answers,
    Student? student,
    List<String> issues,
    int calls,
    bool failed,
  })> recognize({
    required Paper paper,
    required List<AiImage> pages,
    required AiModelConfig model,
    required AdvancedSettings settings,
  }) async {
    final answers = <String, OcrAnswer>{};
    final issues = <String>[];
    Student? student;
    var calls = 0;
    var failedPages = 0;

    if (pages.isEmpty) {
      return (
        answers: answers,
        student: student,
        issues: ['未提供答题卡页面'],
        calls: 0,
        failed: true,
      );
    }

    for (var i = 0; i < pages.length; i++) {
      final page = pages[i];
      try {
        final resp = await _call(
          model,
          AiRequest(
            systemPrompt: _prompts.ocrSystem(searchEnabled: settings.searchEnabled),
            userPrompt: _prompts.ocrUser(
              documentKind: DocumentKind.answerSheet.label,
              paperTitle: paper.title,
              page: i + 1,
              pageCount: pages.length,
            ),
            purpose: 'ocr_answer_sheet',
            images: [page],
            jsonMode: true,
            thinking: settings.thinking,
            webSearch: settings.searchEnabled,
            maxTokens: 8192,
          ),
          imageHash: page.bytes.take(256).toList(),
        );
        calls++;
        final json = tryParseJsonObject(resp.text);
        if (json == null) {
          failedPages++;
          issues.add('第 ${i + 1} 页识别结果不是合法 JSON，已标记待确认');
          continue;
        }
        final stu = json['student'];
        if (stu is Map) {
          final name = '${stu['name'] ?? ''}'.trim();
          student ??= Student(
            id: '',
            name: name,
            studentNo: '${stu['studentNo'] ?? ''}'.trim(),
            className: '${stu['className'] ?? ''}'.trim(),
            identityConfirmed: stu['identityConfirmed'] as bool? ?? name.isNotEmpty,
            tempCode: '${stu['tempCode'] ?? ''}',
          );
        }
        final list = json['questions'];
        if (list is List) {
          for (final item in list) {
            if (item is! Map) continue;
            final number = '${item['number'] ?? ''}'.trim();
            final q = _matchQuestion(paper, number);
            if (q == null) {
              issues.add('第 ${i + 1} 页识别到未知题号“$number”，未计入评分');
              continue;
            }
            final ans = item['answer'];
            String text = '';
            var confidence = 1.0;
            var needs = false;
            var note = '';
            if (ans is Map) {
              text = '${ans['text'] ?? ''}';
              confidence = (ans['confidence'] as num?)?.toDouble() ??
                  ((ans['needsConfirmation'] as bool? ?? false) ? 0.5 : 1.0);
              needs = ans['needsConfirmation'] as bool? ?? false;
              note = '${ans['note'] ?? ''}';
            } else if (ans is String) {
              text = ans;
            }
            if (item['needsConfirmation'] as bool? ?? false) needs = true;
            answers[q.id] = OcrAnswer(
              questionId: q.id,
              text: text,
              confidence: confidence,
              needsConfirmation: needs,
              blank: text.trim().isEmpty,
              imageRef: 'page-${i + 1}',
              note: note,
            );
          }
        }
        final pageIssues = json['pageIssues'];
        if (pageIssues is List) {
          issues.addAll(pageIssues.map((e) => '第 ${i + 1} 页：$e'));
        }
      } on AiException catch (e) {
        calls++;
        failedPages++;
        issues.add('第 ${i + 1} 页识别失败：${e.message}');
      }
    }
    return (
      answers: answers,
      student: student,
      issues: issues,
      calls: calls,
      // 全部页面都失败时，整张答题卡判定为失败，绝不用 0 分冒充“已阅卷”。
      failed: answers.isEmpty && failedPages > 0,
    );
  }

  Question? _matchQuestion(Paper paper, String number) {
    if (number.isEmpty) return null;
    for (final q in paper.questions) {
      if (q.number == number) return q;
    }
    final digits = RegExp(r'\d+').stringMatch(number);
    if (digits != null) {
      for (final q in paper.questions) {
        if (q.number == digits) return q;
      }
    }
    return null;
  }

  // --------------------------------------------------------------- 评分

  /// 评分整份答题卡。
  Future<StudentOutcome> gradeStudent({
    required Paper paper,
    required Student student,
    required String taskId,
    required Map<String, OcrAnswer> answers,
    required Map<String, SolvedQuestion> solved,
    required Map<ModelPurpose, AiModelConfig> models,
    required AdvancedSettings settings,
    int ocrCalls = 0,
  }) async {
    final sw = Stopwatch()..start();
    final scores = <String, ScoreResult>{};
    final errors = <String>[];
    var calls = ocrCalls;

    final gradingModel = models[ModelPurpose.subjectiveGrading] ??
        models[ModelPurpose.solving] ??
        models[ModelPurpose.ocrVision];
    final reviewModel = models[ModelPurpose.review];

    for (final q in paper.questions) {
      final answer = answers[q.id] ??
          OcrAnswer(questionId: q.id, text: '', blank: true, confidence: 0.0);
      try {
        final isObjective = q.type == QuestionType.objective ||
            (q.rubric.isEmpty && RegExp(r'^[A-Ha-h][A-Ha-h,，\s]*$').hasMatch(q.standardAnswer.trim()));
        if (isObjective) {
          scores[q.id] = _engine.gradeObjective(question: q, answer: answer);
          continue;
        }
        if (gradingModel == null) {
          scores[q.id] = ScoreResult(
            questionId: q.id,
            score: 0,
            maxScore: q.maxScore,
            rationale: '未配置可用于主观题评分的模型',
            status: ScoreStatus.failed,
            reviewReasons: const {ReviewReason.weakEvidence},
            updatedAt: DateTime.now(),
          );
          errors.add('第${q.number}题：未配置评分模型');
          continue;
        }
        final solve = solved[q.id]?.result;
        final cmp = _comparator.compare(
          question: q,
          aiSolve: solve,
          teacherAnswer: q.standardAnswer,
        );
        final resp = await _call(
          gradingModel,
          AiRequest(
            systemPrompt: _prompts.gradeSystem(
              searchEnabled: settings.searchEnabled,
              hasRubric: q.rubric.isNotEmpty,
            ),
            userPrompt: _prompts.gradeUser(
              question: q,
              answer: answer,
              aiAnswer: solve?.answer ?? '',
              comparisonNote: cmp.note,
            ),
            purpose: 'grade_${q.id}',
            jsonMode: true,
            thinking: settings.thinking,
            webSearch: settings.searchEnabled,
            maxTokens: 4096,
          ),
        );
        calls++;
        final json = tryParseJsonObject(resp.text);
        if (json == null) {
          errors.add('第${q.number}题：评分结果不是合法 JSON');
          scores[q.id] = _fallbackFailure(q, '模型返回内容无法解析');
          continue;
        }
        final proposal = ModelProposal.parse(json);

        double? secondScore;
        if (settings.multiModelCrossCheck && reviewModel != null && reviewModel.id != gradingModel.id) {
          try {
            final rev = await _call(
              reviewModel,
              AiRequest(
                systemPrompt: _prompts.reviewSystem(searchEnabled: settings.searchEnabled),
                userPrompt: _prompts.reviewUser(
                  question: q,
                  answer: answer,
                  firstScore: 0,
                  firstRationale: proposal.rationale,
                ),
                purpose: 'review_${q.id}',
                jsonMode: true,
                thinking: settings.thinking,
                webSearch: settings.searchEnabled,
                maxTokens: 3072,
              ),
            );
            calls++;
            final rj = tryParseJsonObject(rev.text);
            if (rj != null) {
              final p2 = ModelProposal.parse(rj);
              final s2 = RubricEngine(policy: settings.policy).compute(
                question: q,
                answer: answer,
                assessments: p2.points,
                rationale: p2.rationale,
                confidence: p2.confidence,
                deductions: p2.deductions,
              );
              secondScore = s2.score;
            }
          } on AiException catch (e) {
            errors.add('第${q.number}题复核模型调用失败：${e.message}');
          }
        }

        scores[q.id] = _engine.gradeSubjective(
          question: q,
          answer: answer,
          proposal: proposal,
          aiSolve: solve,
          comparison: cmp,
          modelId: gradingModel.modelIdFor(settings.thinking),
          thinking: settings.thinking,
          searchUsed: settings.searchEnabled,
          citations: resp.citations.map((e) => e.url).toList(),
          secondModelScore: secondScore,
        );
      } on AiException catch (e) {
        errors.add('第${q.number}题评分失败：${e.message}');
        scores[q.id] = _fallbackFailure(q, e.message);
      } catch (e) {
        errors.add('第${q.number}题处理异常：$e');
        scores[q.id] = _fallbackFailure(q, '$e');
      }
    }

    sw.stop();
    final result = StudentResult(
      student: student,
      taskId: taskId,
      answers: answers,
      scores: scores,
      ocrIssues: const [],
      confirmed: false,
      updatedAt: DateTime.now(),
    );
    return StudentOutcome(
      studentResult: result,
      aiCalls: calls,
      errors: errors,
      seconds: sw.elapsedMilliseconds / 1000,
    );
  }

  ScoreResult _fallbackFailure(Question q, String message) => ScoreResult(
        questionId: q.id,
        score: 0,
        maxScore: q.maxScore,
        rationale: '自动评分失败：$message。本题需教师人工评分。',
        status: ScoreStatus.failed,
        reviewReasons: const {ReviewReason.weakEvidence},
        updatedAt: DateTime.now(),
      );

  /// 复核模型给出的评分（教师点击“AI 复核”时使用）。
  Future<ScoreResult?> secondOpinion({
    required Question question,
    required OcrAnswer answer,
    required AiModelConfig model,
    required AdvancedSettings settings,
    required double firstScore,
    required String firstRationale,
  }) async {
    try {
      final resp = await _call(
        model,
        AiRequest(
          systemPrompt: _prompts.reviewSystem(searchEnabled: settings.searchEnabled),
          userPrompt: _prompts.reviewUser(
            question: question,
            answer: answer,
            firstScore: firstScore,
            firstRationale: firstRationale,
          ),
          purpose: 'second_opinion_${question.id}',
          jsonMode: true,
          thinking: settings.thinking,
          webSearch: settings.searchEnabled,
          maxTokens: 3072,
        ),
      );
      final json = tryParseJsonObject(resp.text);
      if (json == null) return null;
      final p = ModelProposal.parse(json);
      return _engine.gradeSubjective(
        question: question,
        answer: answer,
        proposal: p,
        modelId: model.modelIdFor(settings.thinking),
        thinking: settings.thinking,
        searchUsed: settings.searchEnabled,
        citations: resp.citations.map((e) => e.url).toList(),
      );
    } on AiException {
      return null;
    }
  }

  /// AI 建议评分细则（教师未提供细则时）。返回的细则必须标记为“建议”，
  /// 需教师确认后才参与正式评分。
  Future<List<RubricPoint>?> suggestRubric({
    required Question question,
    required AiModelConfig model,
    required AdvancedSettings settings,
  }) async {
    try {
      final resp = await _call(
        model,
        AiRequest(
          systemPrompt: _prompts.rubricSuggestionSystem(),
          userPrompt: _prompts.rubricSuggestionUser(question: question),
          purpose: 'rubric_suggestion_${question.id}',
          jsonMode: true,
          thinking: settings.thinking,
          webSearch: false,
          maxTokens: 2048,
        ),
      );
      final json = tryParseJsonObject(resp.text);
      if (json == null) return null;
      final list = json['points'];
      if (list is! List) return null;
      final points = <RubricPoint>[];
      for (var i = 0; i < list.length; i++) {
        final p = list[i];
        if (p is! Map) continue;
        points.add(RubricPoint(
          id: '${p['id'] ?? 'p${i + 1}'}',
          title: '${p['title'] ?? ''}',
          score: (p['score'] as num?)?.toDouble() ?? 0,
          keywords: ((p['keywords'] as List?) ?? const []).map((e) => '$e').toList(),
          necessary: p['necessary'] as bool? ?? false,
        ));
      }
      return points.isEmpty ? null : points;
    } on AiException {
      return null;
    }
  }
}
