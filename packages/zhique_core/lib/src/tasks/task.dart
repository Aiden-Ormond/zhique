import 'dart:math';

import '../grading/rubric_engine.dart';
import '../models/enums.dart';
import 'eta.dart';

/// 任务级 AI 高级控制快照：创建任务时固化，之后修改全局设置不影响已开始的任务。
class AdvancedSettings {
  const AdvancedSettings({
    this.modelByPurpose = const {},
    this.searchEnabled = false,
    this.thinking = ThinkingLevel.standard,
    this.maxRetriesPerQuestion = 2,
    this.perQuestionTimeoutMs = 120000,
    this.enableReviewModel = false,
    this.multiModelCrossCheck = false,
    this.reviewModelIds = const [],
    this.policy = const GradingPolicy(),
    this.extraInstructions = '',
    this.allowAiRubricSuggestion = true,
    this.maxConcurrency = 2,
  });

  /// 用途 → 模型 ID。
  final Map<ModelPurpose, String> modelByPurpose;

  /// 联网搜索开关（仅对声明支持原生搜索的模型生效）。
  final bool searchEnabled;

  /// 思考强度。
  final ThinkingLevel thinking;

  final int maxRetriesPerQuestion;
  final int perQuestionTimeoutMs;

  /// 是否启用复核模型（第二模型复核）。
  final bool enableReviewModel;

  /// 是否使用多模型交叉验证（评分差异过大自动进入人工复核）。
  final bool multiModelCrossCheck;

  final List<String> reviewModelIds;
  final GradingPolicy policy;
  final String extraInstructions;

  /// 允许 AI 生成评分细则建议（必须教师确认后才用于正式评分）。
  final bool allowAiRubricSuggestion;

  /// 并发处理的答题卡数量。
  final int maxConcurrency;

  String modelFor(ModelPurpose purpose) => modelByPurpose[purpose] ?? '';

  AdvancedSettings copyWith({
    Map<ModelPurpose, String>? modelByPurpose,
    bool? searchEnabled,
    ThinkingLevel? thinking,
    int? maxRetriesPerQuestion,
    int? perQuestionTimeoutMs,
    bool? enableReviewModel,
    bool? multiModelCrossCheck,
    List<String>? reviewModelIds,
    GradingPolicy? policy,
    String? extraInstructions,
    bool? allowAiRubricSuggestion,
    int? maxConcurrency,
  }) =>
      AdvancedSettings(
        modelByPurpose: modelByPurpose ?? this.modelByPurpose,
        searchEnabled: searchEnabled ?? this.searchEnabled,
        thinking: thinking ?? this.thinking,
        maxRetriesPerQuestion: maxRetriesPerQuestion ?? this.maxRetriesPerQuestion,
        perQuestionTimeoutMs: perQuestionTimeoutMs ?? this.perQuestionTimeoutMs,
        enableReviewModel: enableReviewModel ?? this.enableReviewModel,
        multiModelCrossCheck: multiModelCrossCheck ?? this.multiModelCrossCheck,
        reviewModelIds: reviewModelIds ?? this.reviewModelIds,
        policy: policy ?? this.policy,
        extraInstructions: extraInstructions ?? this.extraInstructions,
        allowAiRubricSuggestion: allowAiRubricSuggestion ?? this.allowAiRubricSuggestion,
        maxConcurrency: maxConcurrency ?? this.maxConcurrency,
      );

  Map<String, dynamic> toJson() => {
        'modelByPurpose': modelByPurpose.map((k, v) => MapEntry(k.name, v)),
        'searchEnabled': searchEnabled,
        'thinking': thinking.name,
        'maxRetriesPerQuestion': maxRetriesPerQuestion,
        'perQuestionTimeoutMs': perQuestionTimeoutMs,
        'enableReviewModel': enableReviewModel,
        'multiModelCrossCheck': multiModelCrossCheck,
        'reviewModelIds': reviewModelIds,
        'policy': policy.toJson(),
        'extraInstructions': extraInstructions,
        'allowAiRubricSuggestion': allowAiRubricSuggestion,
        'maxConcurrency': maxConcurrency,
      };

  static AdvancedSettings fromJson(Map<String, dynamic>? j) {
    if (j == null) return const AdvancedSettings();
    final map = <ModelPurpose, String>{};
    final raw = (j['modelByPurpose'] as Map?) ?? const {};
    raw.forEach((k, v) => map[ModelPurpose.fromName(k.toString())] = v.toString());
    return AdvancedSettings(
      modelByPurpose: map,
      searchEnabled: j['searchEnabled'] as bool? ?? false,
      thinking: ThinkingLevel.fromName(j['thinking'] as String?),
      maxRetriesPerQuestion: (j['maxRetriesPerQuestion'] as num?)?.toInt() ?? 2,
      perQuestionTimeoutMs: (j['perQuestionTimeoutMs'] as num?)?.toInt() ?? 120000,
      enableReviewModel: j['enableReviewModel'] as bool? ?? false,
      multiModelCrossCheck: j['multiModelCrossCheck'] as bool? ?? false,
      reviewModelIds: ((j['reviewModelIds'] as List?) ?? const []).map((e) => '$e').toList(),
      policy: GradingPolicy.fromJson((j['policy'] as Map?)?.cast<String, dynamic>()),
      extraInstructions: '${j['extraInstructions'] ?? ''}',
      allowAiRubricSuggestion: j['allowAiRubricSuggestion'] as bool? ?? true,
      maxConcurrency: (j['maxConcurrency'] as num?)?.toInt() ?? 2,
    );
  }
}

/// 任务实时进度（全部来自真实计数，不伪造）。
class TaskProgress {
  const TaskProgress({
    this.totalStudents = 0,
    this.processedCards = 0,
    this.failedCards = 0,
    this.totalQuestions = 0,
    this.gradedQuestions = 0,
    this.solvedQuestions = 0,
    this.reviewPending = 0,
    this.failedQuestions = 0,
    this.currentStage = WorkStage.ocrRecognition,
    this.startedAt,
    this.finishedAt,
    this.stageMessage = '',
  });

  final int totalStudents;
  final int processedCards;
  final int failedCards;
  final int totalQuestions;
  final int gradedQuestions;
  final int solvedQuestions;
  final int reviewPending;
  final int failedQuestions;
  final WorkStage currentStage;
  final DateTime? startedAt;
  final DateTime? finishedAt;
  final String stageMessage;

  int get pendingStudents => max(0, totalStudents - processedCards - failedCards);

  /// 总体进度 = 已完成工作单元 / 总工作单元（卡片识别 1 单元 + 每题评分 1 单元）。
  int get totalUnits => totalStudents * (1 + totalQuestions);

  int get completedUnits => processedCards + failedCards + gradedQuestions;

  double get percent {
    if (totalUnits <= 0) return 0;
    return (completedUnits / totalUnits).clamp(0.0, 1.0);
  }

  int get percentInt => (percent * 100).round();

  Duration get elapsed => startedAt == null
      ? Duration.zero
      : (finishedAt ?? DateTime.now()).difference(startedAt!);

  RemainingWork get remaining => RemainingWork(
        cards: pendingStudents,
        questions: max(0, totalQuestions * (totalStudents - processedCards) - (gradedQuestions - processedCards * totalQuestions)).clamp(0, 1 << 30),
        reviewQuestions: reviewPending,
        retryQuestions: failedQuestions,
      );

  TaskProgress copyWith({
    int? totalStudents,
    int? processedCards,
    int? failedCards,
    int? totalQuestions,
    int? gradedQuestions,
    int? solvedQuestions,
    int? reviewPending,
    int? failedQuestions,
    WorkStage? currentStage,
    DateTime? startedAt,
    DateTime? finishedAt,
    String? stageMessage,
  }) =>
      TaskProgress(
        totalStudents: totalStudents ?? this.totalStudents,
        processedCards: processedCards ?? this.processedCards,
        failedCards: failedCards ?? this.failedCards,
        totalQuestions: totalQuestions ?? this.totalQuestions,
        gradedQuestions: gradedQuestions ?? this.gradedQuestions,
        solvedQuestions: solvedQuestions ?? this.solvedQuestions,
        reviewPending: reviewPending ?? this.reviewPending,
        failedQuestions: failedQuestions ?? this.failedQuestions,
        currentStage: currentStage ?? this.currentStage,
        startedAt: startedAt ?? this.startedAt,
        finishedAt: finishedAt ?? this.finishedAt,
        stageMessage: stageMessage ?? this.stageMessage,
      );

  Map<String, dynamic> toJson() => {
        'totalStudents': totalStudents,
        'processedCards': processedCards,
        'failedCards': failedCards,
        'totalQuestions': totalQuestions,
        'gradedQuestions': gradedQuestions,
        'solvedQuestions': solvedQuestions,
        'reviewPending': reviewPending,
        'failedQuestions': failedQuestions,
        'currentStage': currentStage.name,
        'startedAt': startedAt?.toIso8601String(),
        'finishedAt': finishedAt?.toIso8601String(),
        'stageMessage': stageMessage,
      };

  static TaskProgress fromJson(Map<String, dynamic>? j) {
    if (j == null) return const TaskProgress();
    return TaskProgress(
      totalStudents: (j['totalStudents'] as num?)?.toInt() ?? 0,
      processedCards: (j['processedCards'] as num?)?.toInt() ?? 0,
      failedCards: (j['failedCards'] as num?)?.toInt() ?? 0,
      totalQuestions: (j['totalQuestions'] as num?)?.toInt() ?? 0,
      gradedQuestions: (j['gradedQuestions'] as num?)?.toInt() ?? 0,
      solvedQuestions: (j['solvedQuestions'] as num?)?.toInt() ?? 0,
      reviewPending: (j['reviewPending'] as num?)?.toInt() ?? 0,
      failedQuestions: (j['failedQuestions'] as num?)?.toInt() ?? 0,
      currentStage: WorkStage.values.firstWhere(
        (e) => e.name == j['currentStage'],
        orElse: () => WorkStage.ocrRecognition,
      ),
      startedAt: DateTime.tryParse('${j['startedAt'] ?? ''}'),
      finishedAt: DateTime.tryParse('${j['finishedAt'] ?? ''}'),
      stageMessage: '${j['stageMessage'] ?? ''}',
    );
  }
}

/// 阅卷任务。
class GradingTask {
  const GradingTask({
    required this.id,
    required this.name,
    required this.paperId,
    required this.createdAt,
    this.paperTitle = '',
    this.className = '',
    this.subject = '',
    this.status = TaskStatus.queued,
    this.settings = const AdvancedSettings(),
    this.progress = const TaskProgress(),
    this.etaJson,
    this.lastError = '',
    this.note = '',
    this.updatedAt,
  });

  final String id;
  final String name;
  final String paperId;
  final String paperTitle;
  final String className;
  final String subject;
  final DateTime createdAt;
  final TaskStatus status;
  final AdvancedSettings settings;
  final TaskProgress progress;
  final Map<String, dynamic>? etaJson;
  final String lastError;
  final String note;
  final DateTime? updatedAt;

  bool get isReviewNeeded => progress.reviewPending > 0;

  GradingTask copyWith({
    String? name,
    String? paperId,
    String? paperTitle,
    String? className,
    String? subject,
    TaskStatus? status,
    AdvancedSettings? settings,
    TaskProgress? progress,
    Map<String, dynamic>? etaJson,
    String? lastError,
    String? note,
    DateTime? updatedAt,
  }) =>
      GradingTask(
        id: id,
        name: name ?? this.name,
        paperId: paperId ?? this.paperId,
        paperTitle: paperTitle ?? this.paperTitle,
        className: className ?? this.className,
        subject: subject ?? this.subject,
        createdAt: createdAt,
        status: status ?? this.status,
        settings: settings ?? this.settings,
        progress: progress ?? this.progress,
        etaJson: etaJson ?? this.etaJson,
        lastError: lastError ?? this.lastError,
        note: note ?? this.note,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'paperId': paperId,
        'paperTitle': paperTitle,
        'className': className,
        'subject': subject,
        'createdAt': createdAt.toIso8601String(),
        'status': status.name,
        'settings': settings.toJson(),
        'progress': progress.toJson(),
        'etaJson': etaJson,
        'lastError': lastError,
        'note': note,
        'updatedAt': updatedAt?.toIso8601String(),
      };

  static GradingTask fromJson(Map<String, dynamic> j) => GradingTask(
        id: '${j['id']}',
        name: '${j['name'] ?? ''}',
        paperId: '${j['paperId'] ?? ''}',
        paperTitle: '${j['paperTitle'] ?? ''}',
        className: '${j['className'] ?? ''}',
        subject: '${j['subject'] ?? ''}',
        createdAt: DateTime.tryParse('${j['createdAt'] ?? ''}') ?? DateTime.now(),
        status: TaskStatus.fromName(j['status'] as String?),
        settings: AdvancedSettings.fromJson((j['settings'] as Map?)?.cast<String, dynamic>()),
        progress: TaskProgress.fromJson((j['progress'] as Map?)?.cast<String, dynamic>()),
        etaJson: (j['etaJson'] as Map?)?.cast<String, dynamic>(),
        lastError: '${j['lastError'] ?? ''}',
        note: '${j['note'] ?? ''}',
        updatedAt: DateTime.tryParse('${j['updatedAt'] ?? ''}'),
      );
}
