import 'enums.dart';
import 'paper.dart';

/// 学生档案。无法识别身份时使用临时编号，等待教师确认。
class Student {
  const Student({
    required this.id,
    this.name = '',
    this.studentNo = '',
    this.className = '',
    this.gradeName = '',
    this.school = '',
    this.tempCode = '',
    this.identityConfirmed = true,
    this.extra = const {},
  });

  final String id;
  final String name;
  final String studentNo;
  final String className;
  final String gradeName;
  final String school;

  /// 无法识别学生身份时的临时编号（如“临时-03”）。
  final String tempCode;
  final bool identityConfirmed;
  final Map<String, String> extra;

  String get displayName {
    if (name.trim().isNotEmpty) return name.trim();
    return tempCode.isEmpty ? '未识别学生' : tempCode;
  }

  bool get isTemporary => !identityConfirmed || name.trim().isEmpty;

  Student copyWith({
    String? name,
    String? studentNo,
    String? className,
    String? gradeName,
    String? school,
    String? tempCode,
    bool? identityConfirmed,
    Map<String, String>? extra,
  }) =>
      Student(
        id: id,
        name: name ?? this.name,
        studentNo: studentNo ?? this.studentNo,
        className: className ?? this.className,
        gradeName: gradeName ?? this.gradeName,
        school: school ?? this.school,
        tempCode: tempCode ?? this.tempCode,
        identityConfirmed: identityConfirmed ?? this.identityConfirmed,
        extra: extra ?? this.extra,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'studentNo': studentNo,
        'className': className,
        'gradeName': gradeName,
        'school': school,
        'tempCode': tempCode,
        'identityConfirmed': identityConfirmed,
        'extra': extra,
      };

  static Student fromJson(Map<String, dynamic> j) => Student(
        id: '${j['id']}',
        name: '${j['name'] ?? ''}',
        studentNo: '${j['studentNo'] ?? ''}',
        className: '${j['className'] ?? ''}',
        gradeName: '${j['gradeName'] ?? ''}',
        school: '${j['school'] ?? ''}',
        tempCode: '${j['tempCode'] ?? ''}',
        identityConfirmed: j['identityConfirmed'] as bool? ?? true,
        extra: ((j['extra'] as Map?) ?? const {})
            .map((k, v) => MapEntry(k.toString(), v.toString())),
      );
}

/// OCR 识别出的学生答案（与题目关联）。
class OcrAnswer {
  const OcrAnswer({
    required this.questionId,
    required this.text,
    this.confidence = 1.0,
    this.needsConfirmation = false,
    this.blank = false,
    this.imageRef = '',
    this.note = '',
  });

  final String questionId;
  final String text;

  /// 0..1，识别置信度。手写内容模糊时由模型给出低置信度，不猜测内容。
  final double confidence;
  final bool needsConfirmation;
  final bool blank;
  final String imageRef;
  final String note;

  Map<String, dynamic> toJson() => {
        'questionId': questionId,
        'text': text,
        'confidence': confidence,
        'needsConfirmation': needsConfirmation,
        'blank': blank,
        'imageRef': imageRef,
        'note': note,
      };

  static OcrAnswer fromJson(Map<String, dynamic> j) => OcrAnswer(
        questionId: '${j['questionId']}',
        text: '${j['text'] ?? ''}',
        confidence: (j['confidence'] as num?)?.toDouble() ?? 1.0,
        needsConfirmation: j['needsConfirmation'] as bool? ?? false,
        blank: j['blank'] as bool? ?? false,
        imageRef: '${j['imageRef'] ?? ''}',
        note: '${j['note'] ?? ''}',
      );
}

/// AI 独立解题结果。必须先于读取教师标准答案生成并落库。
class SolveResult {
  const SolveResult({
    required this.questionId,
    required this.answer,
    this.steps = const [],
    this.formulas = const [],
    this.knowledgePoints = const [],
    this.confidence = 0.8,
    this.modelId = '',
    this.thinking = ThinkingLevel.standard,
    this.searchUsed = false,
    this.citations = const [],
    this.createdAt,
    this.note = '',
  });

  final String questionId;
  final String answer;
  final List<String> steps;
  final List<String> formulas;
  final List<String> knowledgePoints;
  final double confidence;
  final String modelId;
  final ThinkingLevel thinking;
  final bool searchUsed;
  final List<String> citations;
  final DateTime? createdAt;
  final String note;

  Map<String, dynamic> toJson() => {
        'questionId': questionId,
        'answer': answer,
        'steps': steps,
        'formulas': formulas,
        'knowledgePoints': knowledgePoints,
        'confidence': confidence,
        'modelId': modelId,
        'thinking': thinking.name,
        'searchUsed': searchUsed,
        'citations': citations,
        'createdAt': createdAt?.toIso8601String(),
        'note': note,
      };

  static SolveResult fromJson(Map<String, dynamic> j) => SolveResult(
        questionId: '${j['questionId']}',
        answer: '${j['answer'] ?? ''}',
        steps: ((j['steps'] as List?) ?? const []).map((e) => '$e').toList(),
        formulas: ((j['formulas'] as List?) ?? const []).map((e) => '$e').toList(),
        knowledgePoints:
            ((j['knowledgePoints'] as List?) ?? const []).map((e) => '$e').toList(),
        confidence: (j['confidence'] as num?)?.toDouble() ?? 0.8,
        modelId: '${j['modelId'] ?? ''}',
        thinking: ThinkingLevel.fromName(j['thinking'] as String?),
        searchUsed: j['searchUsed'] as bool? ?? false,
        citations: ((j['citations'] as List?) ?? const []).map((e) => '$e').toList(),
        createdAt: DateTime.tryParse('${j['createdAt'] ?? ''}'),
        note: '${j['note'] ?? ''}',
      );
}

/// AI 独立答案与教师标准答案的关系判定。
enum AnswerRelation {
  identical('与标准答案一致'),
  equivalent('等价表达'),
  alternativeMethod('不同但正确的解法'),
  partial('部分覆盖'),
  conflict('存在冲突'),
  unknown('未判定');

  const AnswerRelation(this.label);
  final String label;
}

/// 独立答案 vs 标准答案的比对结果。
class AnswerComparison {
  const AnswerComparison({
    required this.questionId,
    required this.relation,
    this.differences = const [],
    this.aiLikelyWrong = false,
    this.teacherAnswerSuspected = false,
    this.note = '',
    this.requiresTeacherConfirm = false,
  });

  final String questionId;
  final AnswerRelation relation;
  final List<String> differences;

  /// 判断依据：AI 是否可能解错（不得默认 AI 正确）。
  final bool aiLikelyWrong;

  /// 教师标准答案是否疑似有误（需要教师确认，不自动改写）。
  final bool teacherAnswerSuspected;
  final String note;
  final bool requiresTeacherConfirm;

  Map<String, dynamic> toJson() => {
        'questionId': questionId,
        'relation': relation.name,
        'differences': differences,
        'aiLikelyWrong': aiLikelyWrong,
        'teacherAnswerSuspected': teacherAnswerSuspected,
        'note': note,
        'requiresTeacherConfirm': requiresTeacherConfirm,
      };

  static AnswerComparison fromJson(Map<String, dynamic> j) => AnswerComparison(
        questionId: '${j['questionId']}',
        relation: AnswerRelation.values.firstWhere(
          (e) => e.name == j['relation'],
          orElse: () => AnswerRelation.unknown,
        ),
        differences: ((j['differences'] as List?) ?? const []).map((e) => '$e').toList(),
        aiLikelyWrong: j['aiLikelyWrong'] as bool? ?? false,
        teacherAnswerSuspected: j['teacherAnswerSuspected'] as bool? ?? false,
        note: '${j['note'] ?? ''}',
        requiresTeacherConfirm: j['requiresTeacherConfirm'] as bool? ?? false,
      );
}

/// 单个评分点的判定结果。
class PointAssessment {
  const PointAssessment({
    required this.pointId,
    required this.level,
    this.evidence = '',
  });

  final String pointId;
  final HitLevel level;
  final String evidence;

  double ratio() {
    switch (level) {
      case HitLevel.none:
        return 0;
      case HitLevel.partial:
        return 0.5;
      case HitLevel.full:
        return 1;
    }
  }
}

enum HitLevel { none, partial, full }

HitLevel hitLevelFrom(String? raw) {
  switch ((raw ?? '').toLowerCase()) {
    case 'full':
    case 'hit':
    case 'complete':
      return HitLevel.full;
    case 'partial':
    case 'part':
    case 'half':
      return HitLevel.partial;
    default:
      return HitLevel.none;
  }
}

/// 一次评分结果（可被教师修改，修改必须留痕）。
class ScoreResult {
  const ScoreResult({
    required this.questionId,
    required this.score,
    required this.maxScore,
    this.pointHits = const [],
    this.rationale = '',
    this.status = ScoreStatus.pending,
    this.reviewReasons = const {},
    this.aiHintScore,
    this.modelId = '',
    this.thinking = ThinkingLevel.standard,
    this.searchUsed = false,
    this.citations = const [],
    this.confidence = 0.8,
    this.updatedAt,
    this.penaltyApplied = 0,
    this.cappedByNecessary = false,
  });

  final String questionId;
  final double score;
  final double maxScore;
  final List<PointAssessment> pointHits;
  final String rationale;
  final ScoreStatus status;
  final Set<ReviewReason> reviewReasons;

  /// AI 建议分（人工修改前的参考值，不参与正式成绩）。
  final double? aiHintScore;
  final String modelId;
  final ThinkingLevel thinking;
  final bool searchUsed;
  final List<String> citations;
  final double confidence;
  final DateTime? updatedAt;
  final double penaltyApplied;
  final bool cappedByNecessary;

  double get ratio => maxScore <= 0 ? 0 : score / maxScore;

  bool get needsReview => status == ScoreStatus.needsReview || reviewReasons.isNotEmpty;

  ScoreResult copyWith({
    double? score,
    List<PointAssessment>? pointHits,
    String? rationale,
    ScoreStatus? status,
    Set<ReviewReason>? reviewReasons,
    List<String>? citations,
    double? confidence,
    DateTime? updatedAt,
  }) =>
      ScoreResult(
        questionId: questionId,
        score: score ?? this.score,
        maxScore: maxScore,
        pointHits: pointHits ?? this.pointHits,
        rationale: rationale ?? this.rationale,
        status: status ?? this.status,
        reviewReasons: reviewReasons ?? this.reviewReasons,
        aiHintScore: aiHintScore ?? this.aiHintScore,
        modelId: modelId,
        thinking: thinking,
        searchUsed: searchUsed,
        citations: citations ?? this.citations,
        confidence: confidence ?? this.confidence,
        updatedAt: updatedAt ?? this.updatedAt,
        penaltyApplied: penaltyApplied,
        cappedByNecessary: cappedByNecessary,
      );

  Map<String, dynamic> toJson() => {
        'questionId': questionId,
        'score': score,
        'maxScore': maxScore,
        'pointHits': [
          for (final p in pointHits) {'pointId': p.pointId, 'level': p.level.name, 'evidence': p.evidence}
        ],
        'rationale': rationale,
        'status': status.name,
        'reviewReasons': reviewReasons.map((e) => e.name).toList(),
        'aiHintScore': aiHintScore,
        'modelId': modelId,
        'thinking': thinking.name,
        'searchUsed': searchUsed,
        'citations': citations,
        'confidence': confidence,
        'updatedAt': updatedAt?.toIso8601String(),
        'penaltyApplied': penaltyApplied,
        'cappedByNecessary': cappedByNecessary,
      };

  static ScoreResult fromJson(Map<String, dynamic> j) => ScoreResult(
        questionId: '${j['questionId']}',
        score: (j['score'] as num?)?.toDouble() ?? 0,
        maxScore: (j['maxScore'] as num?)?.toDouble() ?? 0,
        pointHits: ((j['pointHits'] as List?) ?? const [])
            .map((e) => e as Map)
            .map((e) => PointAssessment(
                  pointId: '${e['pointId']}',
                  level: HitLevel.values.firstWhere((v) => v.name == '${e['level']}',
                      orElse: () => HitLevel.none),
                  evidence: '${e['evidence'] ?? ''}',
                ))
            .toList(),
        rationale: '${j['rationale'] ?? ''}',
        status: ScoreStatus.fromName(j['status'] as String?),
        reviewReasons: ((j['reviewReasons'] as List?) ?? const [])
            .map((e) => ReviewReason.fromName(e as String?))
            .toSet(),
        aiHintScore: (j['aiHintScore'] as num?)?.toDouble(),
        modelId: '${j['modelId'] ?? ''}',
        thinking: ThinkingLevel.fromName(j['thinking'] as String?),
        searchUsed: j['searchUsed'] as bool? ?? false,
        citations: ((j['citations'] as List?) ?? const []).map((e) => '$e').toList(),
        confidence: (j['confidence'] as num?)?.toDouble() ?? 0.8,
        updatedAt: DateTime.tryParse('${j['updatedAt'] ?? ''}'),
        penaltyApplied: (j['penaltyApplied'] as num?)?.toDouble() ?? 0,
        cappedByNecessary: j['cappedByNecessary'] as bool? ?? false,
      );
}

/// 人工修改留痕。
class ReviewRecord {
  const ReviewRecord({
    required this.id,
    required this.studentId,
    required this.questionId,
    required this.originalScore,
    required this.newScore,
    required this.reason,
    required this.reviewer,
    required this.at,
  });

  final String id;
  final String studentId;
  final String questionId;
  final double originalScore;
  final double newScore;
  final String reason;
  final String reviewer;
  final DateTime at;

  Map<String, dynamic> toJson() => {
        'id': id,
        'studentId': studentId,
        'questionId': questionId,
        'originalScore': originalScore,
        'newScore': newScore,
        'reason': reason,
        'reviewer': reviewer,
        'at': at.toIso8601String(),
      };

  static ReviewRecord fromJson(Map<String, dynamic> j) => ReviewRecord(
        id: '${j['id']}',
        studentId: '${j['studentId']}',
        questionId: '${j['questionId']}',
        originalScore: (j['originalScore'] as num?)?.toDouble() ?? 0,
        newScore: (j['newScore'] as num?)?.toDouble() ?? 0,
        reason: '${j['reason'] ?? ''}',
        reviewer: '${j['reviewer'] ?? ''}',
        at: DateTime.tryParse('${j['at'] ?? ''}') ?? DateTime.fromMillisecondsSinceEpoch(0),
      );
}

/// 一份答题卡的完整阅卷结果。
class StudentResult {
  const StudentResult({
    required this.student,
    required this.taskId,
    this.answers = const {},
    this.scores = const {},
    this.reviewRecords = const [],
    this.ocrIssues = const [],
    this.faceChecked = false,
    this.confirmed = false,
    this.updatedAt,
  });

  final Student student;
  final String taskId;
  final Map<String, OcrAnswer> answers;
  final Map<String, ScoreResult> scores;
  final List<ReviewRecord> reviewRecords;
  final List<String> ocrIssues;

  /// 成绩是否已由教师确认（正式成绩前提）。
  final bool confirmed;
  final bool faceChecked;
  final DateTime? updatedAt;

  double get totalScore => scores.values.fold(0.0, (s, r) => s + r.score);

  int get reviewCount => scores.values.where((s) => s.needsReview).length;

  List<Question> pendingReviewQuestions(List<Question> questions) => questions
      .where((q) => scores[q.id]?.needsReview ?? false)
      .toList();

  StudentResult copyWith({
    Student? student,
    Map<String, OcrAnswer>? answers,
    Map<String, ScoreResult>? scores,
    List<ReviewRecord>? reviewRecords,
    List<String>? ocrIssues,
    bool? confirmed,
    DateTime? updatedAt,
  }) =>
      StudentResult(
        student: student ?? this.student,
        taskId: taskId,
        answers: answers ?? this.answers,
        scores: scores ?? this.scores,
        reviewRecords: reviewRecords ?? this.reviewRecords,
        ocrIssues: ocrIssues ?? this.ocrIssues,
        faceChecked: faceChecked,
        confirmed: confirmed ?? this.confirmed,
        updatedAt: updatedAt ?? this.updatedAt,
      );
}
