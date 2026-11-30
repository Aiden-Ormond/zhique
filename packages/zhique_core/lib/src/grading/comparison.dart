import '../models/enums.dart';
import '../models/paper.dart';
import '../models/student.dart';
import 'normalize.dart';
import 'rubric_engine.dart';

/// 答案比对器：AI 独立答案 vs 教师标准答案。
///
/// 只处理确定性的对比；无法确定时标记“需教师确认”，绝不自动用 AI 答案覆盖教师答案。
class AnswerComparator {
  AnswerComparator({AnswerNormalizer? normalizer}) : _n = normalizer ?? AnswerNormalizer();

  final AnswerNormalizer _n;

  AnswerComparison compare({
    required Question question,
    required SolveResult? aiSolve,
    String? teacherAnswer,
  }) {
    final teacher = (teacherAnswer ?? question.standardAnswer).trim();
    final ai = (aiSolve?.answer ?? '').trim();

    if (ai.isEmpty || teacher.isEmpty) {
      return AnswerComparison(
        questionId: question.id,
        relation: AnswerRelation.unknown,
        differences: ['缺少 AI 独立答案或教师标准答案，无法比对'],
        requiresTeacherConfirm: true,
        note: '信息不完整，需教师确认参考答案。',
      );
    }

    if (_n.isEquivalent(ai, teacher)) {
      return AnswerComparison(
        questionId: question.id,
        relation: _n.normalize(ai) == _n.normalize(teacher)
            ? AnswerRelation.identical
            : AnswerRelation.equivalent,
        note: 'AI 独立答案与教师标准答案一致。',
      );
    }

    if (question.type == QuestionType.objective && _n.choiceEquivalent(ai, teacher)) {
      return AnswerComparison(
        questionId: question.id,
        relation: AnswerRelation.equivalent,
        note: '选择题选项集合一致。',
      );
    }

    // 找差异：AI 答案覆盖不到的评分点 → 可能是不同解法，也可能 AI 解错。
    final missingPoints = <String>[];
    for (final p in question.rubric) {
      final coverage = _n.keywordCoverage(ai, [p.title, ...p.keywords]);
      if (coverage < 0.5) missingPoints.add(p.title);
    }

    final aiNumbers = _numbers(ai);
    final teacherNumbers = _numbers(teacher);
    final numericMismatch = aiNumbers.isNotEmpty &&
        teacherNumbers.isNotEmpty &&
        !aiNumbers.any((a) => teacherNumbers.any((b) => _n.numbersClose(a, b, relTol: 0.02)));

    final differences = <String>[
      if (numericMismatch) 'AI 结果数值与标准答案不一致',
      if (missingPoints.isNotEmpty) 'AI 答案未覆盖评分点：${missingPoints.join('、')}',
      if (!numericMismatch && missingPoints.isEmpty) 'AI 答案与标准答案表述不同，但未发现覆盖缺失',
    ];

    // 无法由程序判定谁对谁错：一律标记冲突并交教师确认。
    return AnswerComparison(
      questionId: question.id,
      relation: numericMismatch || missingPoints.length >= 2
          ? AnswerRelation.conflict
          : AnswerRelation.alternativeMethod,
      differences: differences,
      requiresTeacherConfirm: true,
      note: 'AI 独立答案与教师标准答案存在差异，需教师确认是否等价、是否为其他正确解法，'
          '或任一方存在错误。已保留双方原文，未自动覆盖。',
    );
  }

  List<double> _numbers(String text) {
    final out = <double>[];
    final re = RegExp(r'[+-]?\d+(?:\.\d+)?(?:/\d+(?:\.\d+)?)?');
    for (final m in re.allMatches(text)) {
      final raw = m.group(0)!;
      final f = _n.parseFraction(raw);
      if (f != null) {
        out.add(f);
        continue;
      }
      final v = double.tryParse(raw);
      if (v != null) out.add(v);
    }
    return out;
  }
}

/// 复核策略：决定哪些情况自动进入人工复核。
class ReviewPolicy {
  ReviewPolicy({GradingPolicy? policy, AnswerNormalizer? normalizer})
      : policy = policy ?? const GradingPolicy(),
        _n = normalizer ?? AnswerNormalizer();

  final GradingPolicy policy;
  final AnswerNormalizer _n;

  Set<ReviewReason> evaluate({
    required Question question,
    required OcrAnswer answer,
    required ScoreResult score,
    AnswerComparison? comparison,
    double? secondModelScore,
    bool rubricMissing = false,
  }) {
    final reasons = <ReviewReason>{...score.reviewReasons};

    if (answer.needsConfirmation || answer.confidence < policy.ocrConfidenceThreshold) {
      reasons.add(ReviewReason.ocrUncertain);
    }
    if (answer.needsConfirmation || answer.confidence < 0.5) {
      reasons.add(ReviewReason.handwritingUnclear);
    }
    if (comparison != null) {
      if (comparison.relation == AnswerRelation.conflict) reasons.add(ReviewReason.answerConflict);
      if (comparison.relation == AnswerRelation.alternativeMethod) {
        reasons.add(ReviewReason.alternativeMethod);
      }
      if (comparison.teacherAnswerSuspected) reasons.add(ReviewReason.disputed);
    }
    if (rubricMissing || (question.rubric.isEmpty && question.type == QuestionType.subjective)) {
      reasons.add(ReviewReason.rubricGap);
    }
    if (score.confidence < policy.confidenceThreshold) reasons.add(ReviewReason.lowConfidence);
    if (score.rationale.trim().length < 8) reasons.add(ReviewReason.weakEvidence);
    if (_n.isBlank(score.rationale)) reasons.add(ReviewReason.weakEvidence);
    if (secondModelScore != null && _disagree(score.score, secondModelScore, question.maxScore)) {
      reasons.add(ReviewReason.modelDisagreement);
    }
    if (question.needsConfirmation) reasons.add(ReviewReason.ocrUncertain);
    return reasons;
  }

  bool _disagree(double a, double b, double maxScore) {
    final diff = (a - b).abs();
    if (diff < policy.modelDisagreementAbsolute) return false;
    if (maxScore <= 0) return diff > 0;
    return diff / maxScore >= policy.modelDisagreementRatio;
  }
}

/// 程序内对“评分点是否被学生答案覆盖”的本地预判，用于
/// 1) 给模型提供证据、2) 发现模型判定与关键词覆盖率严重冲突时降低置信度。
class RubricPreChecker {
  RubricPreChecker({AnswerNormalizer? normalizer}) : _n = normalizer ?? AnswerNormalizer();
  final AnswerNormalizer _n;

  Map<String, double> coverage(Question question, String studentAnswer) {
    final result = <String, double>{};
    for (final p in question.rubric) {
      final terms = [p.title, ...p.keywords];
      final byKeyword = _n.keywordCoverage(studentAnswer, terms);
      // 逐字符二元组重合度，弥补关键词未命中的近义表达。
      final byBigram = _bigramSimilarity(_n.canonicalize(p.title), _n.canonicalize(studentAnswer));
      result[p.id] = byKeyword > byBigram ? byKeyword : byBigram;
    }
    return result;
  }

  double _bigramSimilarity(String a, String b) {
    if (a.isEmpty || b.isEmpty) return 0;
    final ga = <String>{};
    for (var i = 0; i + 1 < a.length; i++) {
      ga.add(a.substring(i, i + 2));
    }
    if (ga.isEmpty) return 0;
    var hit = 0;
    for (final g in ga) {
      if (b.contains(g)) hit++;
    }
    return hit / ga.length;
  }
}
