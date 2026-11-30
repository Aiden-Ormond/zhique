import 'dart:convert';

import '../models/enums.dart';
import '../models/paper.dart';
import '../models/student.dart';
import 'comparison.dart';
import 'normalize.dart';
import 'rubric_engine.dart';

/// 解析后的模型评分建议。模型只提供“评分点判定 + 依据”，分数由程序计算。
class ModelProposal {
  const ModelProposal({
    required this.points,
    this.deductions = const [],
    this.rationale = '',
    this.confidence = 0.8,
    this.suggestedScore,
    this.alternativeSolutionEquivalent = false,
    this.relation,
    this.raw = const {},
  });

  final List<PointAssessment> points;
  final List<Deduction> deductions;
  final String rationale;
  final double confidence;
  final double? suggestedScore;
  final bool alternativeSolutionEquivalent;
  final AnswerRelation? relation;
  final Map<String, dynamic> raw;

  static ModelProposal parse(Map<String, dynamic> json) {
    final points = <PointAssessment>[];
    final rawPoints = (json['points'] ?? json['pointAssessments'] ?? json['rubricHits'] ?? json['评分点']) as dynamic;
    if (rawPoints is List) {
      for (final p in rawPoints) {
        if (p is! Map) continue;
        final id = '${p['pointId'] ?? p['id'] ?? p['rubricPointId'] ?? ''}';
        if (id.isEmpty) continue;
        points.add(PointAssessment(
          pointId: id,
          level: hitLevelFrom('${p['level'] ?? p['hit'] ?? ''}'),
          evidence: '${p['evidence'] ?? p['reason'] ?? ''}',
        ));
      }
    }

    final deductions = <Deduction>[];
    final rawDeductions = (json['deductions'] ?? json['penalties']) as dynamic;
    if (rawDeductions is List) {
      for (final d in rawDeductions) {
        if (d is! Map) continue;
        deductions.add(Deduction(
          points: (d['points'] as num?)?.toDouble() ?? (d['score'] as num?)?.toDouble() ?? 0,
          reason: '${d['reason'] ?? d['detail'] ?? ''}',
          rubricPointId: '${d['pointId'] ?? ''}',
        ));
      }
    }

    final relationRaw = '${json['relation'] ?? ''}';
    AnswerRelation? relation;
    for (final r in AnswerRelation.values) {
      if (r.name == relationRaw) relation = r;
    }

    return ModelProposal(
      points: points,
      deductions: deductions,
      rationale: '${json['rationale'] ?? json['reason'] ?? json['依据'] ?? ''}',
      confidence: (json['confidence'] as num?)?.toDouble() ?? 0.8,
      suggestedScore: (json['suggestedScore'] as num?)?.toDouble() ??
          (json['score'] as num?)?.toDouble(),
      alternativeSolutionEquivalent: json['alternativeSolutionEquivalent'] as bool? ??
          json['differentMethodCorrect'] as bool? ??
          false,
      relation: relation,
      raw: json,
    );
  }
}

/// 阅卷引擎：串联本地预判、模型结构化建议、评分点计分与复核判定。
class GradingEngine {
  GradingEngine({
    GradingPolicy policy = const GradingPolicy(),
    AnswerNormalizer? normalizer,
    AnswerComparator? comparator,
    RubricPreChecker? preChecker,
  })  : policy = policy,
        _normalizer = normalizer ?? AnswerNormalizer(),
        _comparator = comparator ?? AnswerComparator(normalizer: normalizer),
        _preChecker = preChecker ?? RubricPreChecker(normalizer: normalizer),
        _rubric = RubricEngine(policy: policy),
        _review = ReviewPolicy(policy: policy, normalizer: normalizer);

  final GradingPolicy policy;
  final AnswerNormalizer _normalizer;
  final AnswerComparator _comparator;
  final RubricPreChecker _preChecker;
  final RubricEngine _rubric;
  final ReviewPolicy _review;

  GradingPolicy get effectivePolicy => policy;

  /// 客观题：纯本地确定性判分，不调用模型（保证稳定与零成本）。
  ScoreResult gradeObjective({required Question question, required OcrAnswer answer}) {
    return _rubric.gradeObjective(
      question: question,
      answer: answer,
      normalizer: _NormalizerAdapter(_normalizer),
    );
  }

  /// 主观题：结合 AI 独立答案、教师答案、学生答案与评分细则。
  ScoreResult gradeSubjective({
    required Question question,
    required OcrAnswer answer,
    required ModelProposal proposal,
    SolveResult? aiSolve,
    AnswerComparison? comparison,
    String modelId = '',
    ThinkingLevel thinking = ThinkingLevel.standard,
    bool searchUsed = false,
    List<String> citations = const [],
    double? secondModelScore,
  }) {
    // 本地交叉校验：模型给的结构化判定若与关键词/二元组覆盖度严重冲突，降置信度。
    final coverage = _preChecker.coverage(question, answer.text);
    var confidence = proposal.confidence;
    var conflictHint = '';
    final modelFull = proposal.points.where((p) => p.level == HitLevel.full).map((p) => p.pointId).toSet();
    for (final entry in coverage.entries) {
      if (modelFull.contains(entry.key) && entry.value < 0.15) {
        confidence = (confidence - 0.25).clamp(0.0, 1.0);
        conflictHint = '模型判定与文本覆盖度差异较大，已降低置信度并标记复核。';
        break;
      }
    }

    final score = _rubric.compute(
      question: question,
      answer: answer,
      assessments: proposal.points,
      rationale: [proposal.rationale, conflictHint].where((e) => e.trim().isNotEmpty).join(' '),
      modelId: modelId,
      thinking: thinking,
      searchUsed: searchUsed,
      citations: citations,
      confidence: confidence,
      deductions: proposal.deductions,
      alternativeHint: proposal.suggestedScore,
    );

    final cmp = comparison ??
        _comparator.compare(question: question, aiSolve: aiSolve, teacherAnswer: question.standardAnswer);

    final reasons = _review.evaluate(
      question: question,
      answer: answer,
      score: score,
      comparison: cmp,
      secondModelScore: secondModelScore,
      rubricMissing: question.rubric.isEmpty,
    );

    // 模型标称“不同解法等价”但未给出依据时，同样交人工确认。
    if (proposal.alternativeSolutionEquivalent && cmp.relation != AnswerRelation.equivalent) {
      reasons.add(ReviewReason.alternativeMethod);
    }
    if (question.rubricIsAiSuggested) {
      reasons.add(ReviewReason.rubricGap);
    }

    final merged = {...score.reviewReasons, ...reasons};
    return score.copyWith(
      status: merged.isEmpty ? ScoreStatus.aiScored : ScoreStatus.needsReview,
      reviewReasons: merged,
      confidence: confidence,
    );
  }

  /// 统一入口：按题目类型选择客观题规则判分或主观题评分。
  ScoreResult grade({
    required Question question,
    required OcrAnswer answer,
    required ModelProposal? proposal,
    SolveResult? aiSolve,
    AnswerComparison? comparison,
    String modelId = '',
    ThinkingLevel thinking = ThinkingLevel.standard,
    bool searchUsed = false,
    List<String> citations = const [],
    double? secondModelScore,
  }) {
    final isObjective = question.type == QuestionType.objective ||
        (question.rubric.isEmpty &&
            question.maxScore <= 2 &&
            RegExp(r'^[A-Ha-h][,，\sA-Ha-h]*$').hasMatch(question.standardAnswer.trim()));
    if (isObjective) {
      return gradeObjective(question: question, answer: answer);
    }
    if (proposal == null) {
      return ScoreResult(
        questionId: question.id,
        score: 0,
        maxScore: question.maxScore,
        rationale: '未获得模型评分建议，本题未评分。',
        status: ScoreStatus.failed,
        reviewReasons: const {ReviewReason.weakEvidence},
        updatedAt: DateTime.now(),
      );
    }
    return gradeSubjective(
      question: question,
      answer: answer,
      proposal: proposal,
      aiSolve: aiSolve,
      comparison: comparison,
      modelId: modelId,
      thinking: thinking,
      searchUsed: searchUsed,
      citations: citations,
      secondModelScore: secondModelScore,
    );
  }

  /// 教师人工改分：保留原始分、时间、原因，生成留痕记录。
  ({ScoreResult score, ReviewRecord record}) applyTeacherOverride({
    required Question question,
    required ScoreResult current,
    required String studentId,
    required double newScore,
    required String reason,
    required String reviewer,
    DateTime? at,
  }) {
    if (reason.trim().isEmpty) {
      throw ArgumentError('人工修改分数必须填写修改原因');
    }
    final clamped = newScore.clamp(0.0, question.maxScore);
    final time = at ?? DateTime.now();
    final record = ReviewRecord(
      id: 'rev-${time.microsecondsSinceEpoch}',
      studentId: studentId,
      questionId: question.id,
      originalScore: current.score,
      newScore: clamped,
      reason: reason.trim(),
      reviewer: reviewer,
      at: time,
    );
    final updated = current.copyWith(
      score: clamped,
      status: ScoreStatus.manuallyAdjusted,
      reviewReasons: const {},
      updatedAt: time,
    );
    return (score: updated, record: record);
  }

  /// 教师确认 AI 分数（正式成绩前提）。
  ScoreResult confirm(ScoreResult current) => current.copyWith(
        status: ScoreStatus.confirmed,
        reviewReasons: const {},
        updatedAt: DateTime.now(),
      );

  Map<String, dynamic> toJson() => {
        'policy': policy.toJson(),
      };
}

class _NormalizerAdapter implements AnswerNormalizerLike {
  _NormalizerAdapter(this._n);
  final AnswerNormalizer _n;

  @override
  bool choiceEquivalent(String a, String b) => _n.choiceEquivalent(a, b);

  @override
  bool isEquivalent(String a, String b) => _n.isEquivalent(a, b);
}

/// 便捷：把模型返回的 JSON 字符串转为 proposal（用于测试与容错）。
ModelProposal parseProposalText(String raw) {
  final text = raw.trim();
  final start = text.indexOf('{');
  final end = text.lastIndexOf('}');
  final candidate = start >= 0 && end > start ? text.substring(start, end + 1) : text;
  final json = jsonDecode(candidate);
  if (json is Map<String, dynamic>) return ModelProposal.parse(json);
  throw FormatException('模型未返回 JSON 对象');
}
