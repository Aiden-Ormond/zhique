import 'dart:math';

import '../models/enums.dart';
import '../models/paper.dart';
import '../models/student.dart';

/// 评分配置。教师可调，任务创建时快照保存。
class GradingPolicy {
  const GradingPolicy({
    this.necessaryCapRatio = 0.6,
    this.applyPenalties = true,
    this.maxPenaltyRatio = 0.3,
    this.roundingStep = 0.5,
    this.confidenceThreshold = 0.75,
    this.modelDisagreementRatio = 0.2,
    this.modelDisagreementAbsolute = 2,
    this.ocrConfidenceThreshold = 0.6,
    this.requireRubricForSubjective = true,
  });

  /// 必要条件未满足时，本题得分上限 = 满分 × 该比例。
  final double necessaryCapRatio;

  final bool applyPenalties;

  /// 错误扣分总和上限 = 满分 × 该比例。
  final double maxPenaltyRatio;

  /// 分数取整步长（0.5 表示保留半分）。
  final double roundingStep;

  /// 低于该置信度进入复核。
  final double confidenceThreshold;

  /// 多模型评分差异阈值（相对 + 绝对同时满足才视为不一致）。
  final double modelDisagreementRatio;
  final double modelDisagreementAbsolute;

  /// OCR 置信度低于该值即视为不可靠，必须人工确认。
  final double ocrConfidenceThreshold;

  /// 主观题缺少评分细则时，AI 只能给建议，不能形成正式分。
  final bool requireRubricForSubjective;

  GradingPolicy copyWith({
    double? necessaryCapRatio,
    bool? applyPenalties,
    double? maxPenaltyRatio,
    double? roundingStep,
    double? confidenceThreshold,
    double? modelDisagreementRatio,
    double? modelDisagreementAbsolute,
    double? ocrConfidenceThreshold,
    bool? requireRubricForSubjective,
  }) =>
      GradingPolicy(
        necessaryCapRatio: necessaryCapRatio ?? this.necessaryCapRatio,
        applyPenalties: applyPenalties ?? this.applyPenalties,
        maxPenaltyRatio: maxPenaltyRatio ?? this.maxPenaltyRatio,
        roundingStep: roundingStep ?? this.roundingStep,
        confidenceThreshold: confidenceThreshold ?? this.confidenceThreshold,
        modelDisagreementRatio: modelDisagreementRatio ?? this.modelDisagreementRatio,
        modelDisagreementAbsolute: modelDisagreementAbsolute ?? this.modelDisagreementAbsolute,
        ocrConfidenceThreshold: ocrConfidenceThreshold ?? this.ocrConfidenceThreshold,
        requireRubricForSubjective: requireRubricForSubjective ?? this.requireRubricForSubjective,
      );

  Map<String, dynamic> toJson() => {
        'necessaryCapRatio': necessaryCapRatio,
        'applyPenalties': applyPenalties,
        'maxPenaltyRatio': maxPenaltyRatio,
        'roundingStep': roundingStep,
        'confidenceThreshold': confidenceThreshold,
        'modelDisagreementRatio': modelDisagreementRatio,
        'modelDisagreementAbsolute': modelDisagreementAbsolute,
        'ocrConfidenceThreshold': ocrConfidenceThreshold,
        'requireRubricForSubjective': requireRubricForSubjective,
      };

  static GradingPolicy fromJson(Map<String, dynamic>? j) {
    if (j == null) return const GradingPolicy();
    return GradingPolicy(
      necessaryCapRatio: (j['necessaryCapRatio'] as num?)?.toDouble() ?? 0.6,
      applyPenalties: j['applyPenalties'] as bool? ?? true,
      maxPenaltyRatio: (j['maxPenaltyRatio'] as num?)?.toDouble() ?? 0.3,
      roundingStep: (j['roundingStep'] as num?)?.toDouble() ?? 0.5,
      confidenceThreshold: (j['confidenceThreshold'] as num?)?.toDouble() ?? 0.75,
      modelDisagreementRatio: (j['modelDisagreementRatio'] as num?)?.toDouble() ?? 0.2,
      modelDisagreementAbsolute: (j['modelDisagreementAbsolute'] as num?)?.toDouble() ?? 2,
      ocrConfidenceThreshold: (j['ocrConfidenceThreshold'] as num?)?.toDouble() ?? 0.6,
      requireRubricForSubjective: j['requireRubricForSubjective'] as bool? ?? true,
    );
  }
}

/// 模型给出的扣分项（命中错误知识点、关键结论错误等）。
class Deduction {
  const Deduction({required this.points, required this.reason, this.rubricPointId = ''});
  final double points;
  final String reason;
  final String rubricPointId;
}

/// 评分细则引擎：把模型的结构化判定换算为分数。
///
/// 设计原则
///  * 最终分数由程序按评分点计算，不接受模型直接给出的“总分”；
///  * 评分点来自教师（最高优先级），模型不得新增/删除评分点；
///  * 必要条件、扣分上限、取整步长由程序统一处理，结果可复算；
///  * 缺少细则时只产生“建议分 + 待复核”，不作为正式成绩。
class RubricEngine {
  RubricEngine({GradingPolicy policy = const GradingPolicy()}) : policy = policy;

  final GradingPolicy policy;

  ScoreResult compute({
    required Question question,
    required OcrAnswer answer,
    required List<PointAssessment> assessments,
    required String rationale,
    String modelId = '',
    ThinkingLevel thinking = ThinkingLevel.standard,
    bool searchUsed = false,
    List<String> citations = const [],
    double confidence = 0.8,
    List<Deduction> deductions = const [],
    double? alternativeHint,
  }) {
    final maxScore = question.maxScore;
    final rubric = question.rubric;
    final reasons = <ReviewReason>{};
    final hits = <PointAssessment>[];
    final validIds = rubric.map((e) => e.id).toSet();

    for (final a in assessments) {
      if (!validIds.contains(a.pointId)) continue; // 模型不得虚构评分点
      hits.add(a);
    }

    // 空答案：无分，且不需要模型判定的部分。
    if (answer.blank || answer.text.trim().isEmpty) {
      return ScoreResult(
        questionId: question.id,
        score: 0,
        maxScore: maxScore,
        rationale: '学生未作答（空白或未识别到答题内容）。',
        status: ScoreStatus.aiScored,
        reviewReasons: const {},
        modelId: modelId,
        thinking: thinking,
        searchUsed: searchUsed,
        citations: citations,
        confidence: 1.0,
        updatedAt: DateTime.now(),
      );
    }

    if (rubric.isEmpty) {
      // 没有评分细则：不冒充正式标准，只给建议分并强制复核。
      reasons.add(ReviewReason.rubricGap);
      final suggested = _clamp(alternativeHint ?? 0, 0, maxScore);
      final scored = _round(suggested);
      return ScoreResult(
        questionId: question.id,
        score: scored,
        maxScore: maxScore,
        rationale: rationale.isEmpty
            ? '本题缺少教师评分细则，AI 建议得分 ${_fmt(scored)}/$_fmt(maxScore)，需教师确认评分标准后生效。'
            : '$rationale（缺少教师评分细则，建议分需教师确认）',
        status: ScoreStatus.needsReview,
        reviewReasons: reasons,
        aiHintScore: scored,
        modelId: modelId,
        thinking: thinking,
        searchUsed: searchUsed,
        citations: citations,
        confidence: confidence,
        updatedAt: DateTime.now(),
      );
    }

    var total = 0.0;
    for (final p in rubric) {
      final hit = hits.where((h) => h.pointId == p.id).toList();
      if (hit.isEmpty) continue;
      final level = hit.first.level;
      if (level == HitLevel.full) {
        total += p.score;
      } else if (level == HitLevel.partial && p.allowPartial) {
        total += p.score * 0.5;
      }
      // 命中但 allowPartial=false 的部分命中按 0 计，避免“踩点给满分”。
    }

    // 必要条件未满足 → 得分受上限约束（例如结果错但过程对的题）。
    var capped = false;
    final necessaryUnmet = rubric.where((p) => p.necessary).where((p) {
      final hit = hits.where((h) => h.pointId == p.id);
      return hit.isEmpty || hit.first.level != HitLevel.full;
    }).isNotEmpty;
    if (necessaryUnmet) {
      final cap = maxScore * policy.necessaryCapRatio;
      if (total > cap) {
        total = cap;
        capped = true;
        reasons.add(ReviewReason.weakEvidence);
      }
    }

    // 错误知识点扣分，有上限，且不允许出现负分。
    var penaltyApplied = 0.0;
    if (policy.applyPenalties && deductions.isNotEmpty) {
      final sum = deductions.fold(0.0, (s, d) => s + d.points.abs());
      penaltyApplied = min(sum, maxScore * policy.maxPenaltyRatio);
      total -= penaltyApplied;
    }

    total = _round(_clamp(total, 0, maxScore));

    if (confidence < policy.confidenceThreshold) reasons.add(ReviewReason.lowConfidence);
    if (rationale.trim().length < 8) reasons.add(ReviewReason.weakEvidence);

    final status = reasons.isEmpty ? ScoreStatus.aiScored : ScoreStatus.needsReview;
    return ScoreResult(
      questionId: question.id,
      score: total,
      maxScore: maxScore,
      pointHits: hits,
      rationale: _buildRationale(
        rubric: rubric,
        hits: hits,
        total: total,
        maxScore: maxScore,
        raw: rationale,
        penalty: penaltyApplied,
        capped: capped,
        deductions: deductions,
      ),
      status: status,
      reviewReasons: reasons,
      aiHintScore: total,
      modelId: modelId,
      thinking: thinking,
      searchUsed: searchUsed,
      citations: citations,
      confidence: confidence,
      updatedAt: DateTime.now(),
      penaltyApplied: penaltyApplied,
      cappedByNecessary: capped,
    );
  }

  /// 客观题：确定性的比对（选择题字母集合 / 数值容差 / 规范化文本）。
  ScoreResult gradeObjective({
    required Question question,
    required OcrAnswer answer,
    required AnswerNormalizerLike normalizer,
    String modelId = 'local-rule',
  }) {
    final maxScore = question.maxScore;
    final student = answer.text;
    final standard = question.standardAnswer;
    final reasons = <ReviewReason>{};

    if (answer.blank || student.trim().isEmpty) {
      return ScoreResult(
        questionId: question.id,
        score: 0,
        maxScore: maxScore,
        rationale: '未作答。',
        status: ScoreStatus.aiScored,
        modelId: modelId,
        confidence: 1,
        updatedAt: DateTime.now(),
      );
    }
    if (answer.needsConfirmation || answer.confidence < policy.ocrConfidenceThreshold) {
      reasons.add(ReviewReason.ocrUncertain);
    }
    if (standard.trim().isEmpty) {
      reasons.add(ReviewReason.rubricGap);
    }

    bool ok;
    if (question.type == QuestionType.objective && question.standardAnswer.trim().isNotEmpty) {
      final s = standard.trim();
      final stu = student.trim();
      if (RegExp(r'^[A-Ha-h][,，\s]*[A-Ha-h,，\s]*$').hasMatch(s)) {
        ok = normalizer.choiceEquivalent(stu, s);
      } else {
        ok = normalizer.isEquivalent(stu, s);
      }
    } else {
      ok = normalizer.isEquivalent(student, standard);
    }

    final score = ok ? maxScore : 0.0;
    final status = reasons.isEmpty ? ScoreStatus.aiScored : ScoreStatus.needsReview;
    return ScoreResult(
      questionId: question.id,
      score: score,
      maxScore: maxScore,
      rationale: standard.trim().isEmpty
          ? '标准答案缺失，已按学生作答内容记录，需教师确认。'
          : (ok ? '客观题比对一致，得满分。' : '客观题比对不一致，得 0 分。'),
      status: status,
      reviewReasons: reasons,
      aiHintScore: score,
      modelId: modelId,
      confidence: answer.needsConfirmation ? 0.5 : 1.0,
      updatedAt: DateTime.now(),
    );
  }

  String _buildRationale({
    required List<RubricPoint> rubric,
    required List<PointAssessment> hits,
    required double total,
    required double maxScore,
    required String raw,
    required double penalty,
    required bool capped,
    required List<Deduction> deductions,
  }) {
    final buf = StringBuffer();
    for (final p in rubric) {
      final hit = hits.where((h) => h.pointId == p.id).toList();
      final level = hit.isEmpty ? HitLevel.none : hit.first.level;
      final label = switch (level) {
        HitLevel.full => '命中 +${_fmt(p.score)}',
        HitLevel.partial => p.allowPartial ? '部分命中 +${_fmt(p.score * 0.5)}' : '部分命中 +0（该点需完整）',
        HitLevel.none => '未命中 +0',
      };
      buf.writeln('· ${p.title}（${_fmt(p.score)}分）：$label');
    }
    if (penalty > 0) buf.writeln('· 错误知识点扣分 -${_fmt(penalty)}');
    if (capped) buf.writeln('· 必要条件未满足，已按上限 ${_fmt(maxScore * policy.necessaryCapRatio)} 封顶');
    buf.writeln('合计：${_fmt(total)} / ${_fmt(maxScore)}');
    if (raw.trim().isNotEmpty) buf.writeln('依据：${raw.trim()}');
    return buf.toString().trim();
  }

  double _clamp(double v, double lo, double hi) => v < lo ? lo : (v > hi ? hi : v);

  double _round(double v) {
    final step = policy.roundingStep <= 0 ? 0.5 : policy.roundingStep;
    return (v / step).round() * step;
  }

  String _fmt(double v) {
    if ((v - v.roundToDouble()).abs() < 1e-9) return v.toStringAsFixed(0);
    return v.toStringAsFixed(1);
  }
}

/// 便于在核心层解耦具体规范化实现（测试可注入 stub）。
abstract class AnswerNormalizerLike {
  bool isEquivalent(String a, String b);
  bool choiceEquivalent(String a, String b);
}
