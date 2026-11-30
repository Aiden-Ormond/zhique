import 'enums.dart';

/// 结构化评分点。教师评分细则具有最高优先级，最终分数由程序按评分点计算。
class RubricPoint {
  const RubricPoint({
    required this.id,
    required this.title,
    required this.score,
    this.keywords = const [],
    this.necessary = false,
    this.allowPartial = true,
    this.penalty = 0,
    this.note = '',
  });

  final String id;

  /// 评分点描述，例如“推翻清王朝统治”。
  final String title;

  /// 该评分点分值（正数）。
  final double score;

  /// 关键术语 / 同义表达，用于本地快速判定与提示模型。
  final List<String> keywords;

  /// 必要条件：未命中则整题得分受上限约束（见 [GradingPolicy.necessaryCapRatio]）。
  final bool necessary;

  /// 是否允许部分得分。
  final bool allowPartial;

  /// 命中错误知识点时的扣分（正数表示扣多少分）。
  final double penalty;

  final String note;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'score': score,
        'keywords': keywords,
        'necessary': necessary,
        'allowPartial': allowPartial,
        'penalty': penalty,
        'note': note,
      };

  static RubricPoint fromJson(Map<String, dynamic> j) => RubricPoint(
        id: '${j['id']}',
        title: '${j['title'] ?? ''}',
        score: (j['score'] as num?)?.toDouble() ?? 0,
        keywords: ((j['keywords'] as List?) ?? const []).map((e) => '$e').toList(),
        necessary: j['necessary'] as bool? ?? false,
        allowPartial: j['allowPartial'] as bool? ?? true,
        penalty: (j['penalty'] as num?)?.toDouble() ?? 0,
        note: '${j['note'] ?? ''}',
      );
}

/// 一道题（含小题）。题号必须与原始试卷保持一致。
class Question {
  const Question({
    required this.id,
    required this.number,
    required this.stem,
    required this.maxScore,
    this.type = QuestionType.unknown,
    this.section = '',
    this.subIndex = 0,
    this.standardAnswer = '',
    this.answerExplanation = '',
    this.rubric = const [],
    this.knowledgePoints = const [],
    this.rubricIsAiSuggested = false,
    this.needsConfirmation = false,
    this.sourcePage,
  });

  final String id;

  /// 原始题号，如 "1"、"12"、"1(1)"、"二、3"。导出时原样使用。
  final String number;
  final String stem;
  final double maxScore;
  final QuestionType type;

  /// 大题标题，例如“一、单项选择题”。
  final String section;

  /// 小题序号（无小题为 0）。
  final int subIndex;

  final String standardAnswer;
  final String answerExplanation;
  final List<RubricPoint> rubric;
  final List<String> knowledgePoints;

  /// 评分细则是否由 AI 生成建议（未获教师确认时不得作为正式标准）。
  final bool rubricIsAiSuggested;

  /// OCR / 识别阶段是否标记为待教师确认。
  final bool needsConfirmation;
  final int? sourcePage;

  bool get isObjective => type == QuestionType.objective;

  double get rubricTotal => rubric.fold(0.0, (s, p) => s + p.score);

  /// 评分点分值之和与题目分值不一致（提示教师核对，不静默改写）。
  bool get rubricMismatch => rubric.isNotEmpty && (rubricTotal - maxScore).abs() > 0.001;

  String get displayNumber {
    if (section.isEmpty) return '第$number题';
    return '$section 第$number题';
  }

  Question copyWith({
    String? number,
    String? stem,
    double? maxScore,
    QuestionType? type,
    String? section,
    int? subIndex,
    String? standardAnswer,
    String? answerExplanation,
    List<RubricPoint>? rubric,
    List<String>? knowledgePoints,
    bool? rubricIsAiSuggested,
    bool? needsConfirmation,
    int? sourcePage,
  }) {
    return Question(
      id: id,
      number: number ?? this.number,
      stem: stem ?? this.stem,
      maxScore: maxScore ?? this.maxScore,
      type: type ?? this.type,
      section: section ?? this.section,
      subIndex: subIndex ?? this.subIndex,
      standardAnswer: standardAnswer ?? this.standardAnswer,
      answerExplanation: answerExplanation ?? this.answerExplanation,
      rubric: rubric ?? this.rubric,
      knowledgePoints: knowledgePoints ?? this.knowledgePoints,
      rubricIsAiSuggested: rubricIsAiSuggested ?? this.rubricIsAiSuggested,
      needsConfirmation: needsConfirmation ?? this.needsConfirmation,
      sourcePage: sourcePage ?? this.sourcePage,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'number': number,
        'stem': stem,
        'maxScore': maxScore,
        'type': type.name,
        'section': section,
        'subIndex': subIndex,
        'standardAnswer': standardAnswer,
        'answerExplanation': answerExplanation,
        'rubric': rubric.map((e) => e.toJson()).toList(),
        'knowledgePoints': knowledgePoints,
        'rubricIsAiSuggested': rubricIsAiSuggested,
        'needsConfirmation': needsConfirmation,
        'sourcePage': sourcePage,
      };

  static Question fromJson(Map<String, dynamic> j) => Question(
        id: '${j['id']}',
        number: '${j['number'] ?? ''}',
        stem: '${j['stem'] ?? ''}',
        maxScore: (j['maxScore'] as num?)?.toDouble() ?? 0,
        type: QuestionType.fromName(j['type'] as String?),
        section: '${j['section'] ?? ''}',
        subIndex: (j['subIndex'] as num?)?.toInt() ?? 0,
        standardAnswer: '${j['standardAnswer'] ?? ''}',
        answerExplanation: '${j['answerExplanation'] ?? ''}',
        rubric: ((j['rubric'] as List?) ?? const [])
            .map((e) => RubricPoint.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
        knowledgePoints: ((j['knowledgePoints'] as List?) ?? const []).map((e) => '$e').toList(),
        rubricIsAiSuggested: j['rubricIsAiSuggested'] as bool? ?? false,
        needsConfirmation: j['needsConfirmation'] as bool? ?? false,
        sourcePage: (j['sourcePage'] as num?)?.toInt(),
      );
}

/// 一份试卷（原始试卷 + 标准答案 + 评分细则的结构化结果）。
class Paper {
  const Paper({
    required this.id,
    required this.title,
    required this.questions,
    this.subject = '',
    this.grade = '',
    this.fullScore,
    this.createdAt,
    this.sourceFiles = const [],
    this.note = '',
  });

  final String id;
  final String title;
  final List<Question> questions;
  final String subject;
  final String grade;
  final double? fullScore;
  final DateTime? createdAt;
  final List<String> sourceFiles;
  final String note;

  double get computedFullScore => questions.fold(0.0, (s, q) => s + q.maxScore);

  double get effectiveFullScore => fullScore ?? computedFullScore;

  /// 检查试卷结构完整性：题号唯一、分值合法、评分点合计不超过题目分值。
  List<String> validate() {
    final issues = <String>[];
    final seen = <String>{};
    for (final q in questions) {
      if (!seen.add(q.number)) issues.add('题号重复：${q.number}');
      if (q.maxScore <= 0) issues.add('第${q.number}题分值异常（${q.maxScore}）');
      if (q.rubric.isNotEmpty && q.rubricTotal - q.maxScore > 0.001) {
        issues.add('第${q.number}题评分点合计 ${q.rubricTotal} 超过题目分值 ${q.maxScore}');
      }
      if (q.stem.trim().isEmpty) issues.add('第${q.number}题题干为空');
    }
    return issues;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'subject': subject,
        'grade': grade,
        'fullScore': fullScore,
        'createdAt': createdAt?.toIso8601String(),
        'sourceFiles': sourceFiles,
        'note': note,
        'questions': questions.map((e) => e.toJson()).toList(),
      };

  static Paper fromJson(Map<String, dynamic> j) => Paper(
        id: '${j['id']}',
        title: '${j['title'] ?? ''}',
        subject: '${j['subject'] ?? ''}',
        grade: '${j['grade'] ?? ''}',
        fullScore: (j['fullScore'] as num?)?.toDouble(),
        createdAt: DateTime.tryParse('${j['createdAt'] ?? ''}'),
        sourceFiles: ((j['sourceFiles'] as List?) ?? const []).map((e) => '$e').toList(),
        note: '${j['note'] ?? ''}',
        questions: ((j['questions'] as List?) ?? const [])
            .map((e) => Question.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
      );
}
