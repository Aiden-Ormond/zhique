/// 全局枚举：任务状态、题目类型、评分状态、阅卷阶段、思考强度、联网搜索策略等。
library;

/// 阅卷任务状态机。
///
/// queued → recognizing → solving → comparing → grading → reviewing → completed
/// 任意进行态可进入 paused；失败可进入 partiallyFailed / failed。
enum TaskStatus {
  queued('等待中'),
  recognizing('正在识别'),
  solving('正在独立解题'),
  comparing('正在比对答案'),
  grading('正在智能评分'),
  reviewing('正在复核'),
  paused('已暂停'),
  completed('已完成'),
  partiallyFailed('部分失败'),
  failed('任务失败'),
  cancelled('已取消');

  const TaskStatus(this.label);
  final String label;

  bool get isTerminal =>
      this == TaskStatus.completed ||
      this == TaskStatus.partiallyFailed ||
      this == TaskStatus.failed ||
      this == TaskStatus.cancelled;

  bool get isRunning =>
      this == TaskStatus.recognizing ||
      this == TaskStatus.solving ||
      this == TaskStatus.comparing ||
      this == TaskStatus.grading ||
      this == TaskStatus.reviewing;

  static TaskStatus fromName(String? name) => TaskStatus.values.firstWhere(
        (e) => e.name == name,
        orElse: () => TaskStatus.queued,
      );
}

/// 题目类型。
enum QuestionType {
  objective('客观题'),
  subjective('主观题'),
  unknown('未判定');

  const QuestionType(this.label);
  final String label;

  static QuestionType fromName(String? name) => QuestionType.values.firstWhere(
        (e) => e.name == name,
        orElse: () => QuestionType.unknown,
      );
}

/// 单题评分状态。
enum ScoreStatus {
  pending('待评分'),
  aiScored('AI 已评分'),
  needsReview('待人工复核'),
  confirmed('教师已确认'),
  manuallyAdjusted('教师已修改'),
  failed('评分失败');

  const ScoreStatus(this.label);
  final String label;

  bool get isFinal => this == ScoreStatus.confirmed || this == ScoreStatus.manuallyAdjusted;

  static ScoreStatus fromName(String? name) => ScoreStatus.values.firstWhere(
        (e) => e.name == name,
        orElse: () => ScoreStatus.pending,
      );
}

/// 思考强度。是否真正可用由模型能力声明决定，不做伪映射。
enum ThinkingLevel {
  standard('标准模式'),
  deep('深度思考'),
  maximum('最高可用强度');

  const ThinkingLevel(this.label);
  final String label;

  static ThinkingLevel fromName(String? name) => ThinkingLevel.values.firstWhere(
        (e) => e.name == name,
        orElse: () => ThinkingLevel.standard,
      );
}

/// 复核触发原因（可多条并存）。
enum ReviewReason {
  ocrUncertain('OCR 无法确定'),
  handwritingUnclear('手写内容模糊'),
  alternativeMethod('使用不同解题方法'),
  answerConflict('AI 与标准答案冲突'),
  rubricGap('评分细则未覆盖'),
  modelDisagreement('多模型评分不一致'),
  disputed('答案存在争议'),
  weakEvidence('评分依据不足'),
  lowConfidence('模型置信度不足'),
  manualRequested('教师主动要求复核');

  const ReviewReason(this.label);
  final String label;

  static ReviewReason fromName(String? name) => ReviewReason.values.firstWhere(
        (e) => e.name == name,
        orElse: () => ReviewReason.weakEvidence,
      );
}

/// 文档类型（上传资料）。
enum DocumentKind {
  paper('原始试卷'),
  standardAnswer('教师标准答案'),
  rubric('评分细则'),
  answerSheet('学生答题卡'),
  supplement('教师补充说明');

  const DocumentKind(this.label);
  final String label;
}

/// 支持的导入格式。
enum FileFormat {
  pdf('application/pdf'),
  png('image/png'),
  jpg('image/jpeg'),
  jpeg('image/jpeg'),
  docx('application/vnd.openxmlformats-officedocument.wordprocessingml.document'),
  xlsx('application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'),
  txt('text/plain');

  const FileFormat(this.mime);
  final String mime;

  bool get isImage => this == FileFormat.png || this == FileFormat.jpg || this == FileFormat.jpeg;

  static FileFormat? fromExtension(String path) {
    final lower = path.toLowerCase();
    final dot = lower.lastIndexOf('.');
    if (dot < 0 || dot == lower.length - 1) return null;
    final ext = lower.substring(dot + 1);
    for (final f in FileFormat.values) {
      if (f.name == ext) return f;
    }
    return null;
  }
}

/// 模型用途。一个模型可承担多个用途。
enum ModelPurpose {
  ocrVision('OCR 与图片理解'),
  solving('独立解题'),
  comparison('答案比对'),
  subjectiveGrading('主观题评分'),
  review('复核');

  const ModelPurpose(this.label);
  final String label;

  static ModelPurpose fromName(String? name) => ModelPurpose.values.firstWhere(
        (e) => e.name == name,
        orElse: () => ModelPurpose.subjectiveGrading,
      );
}

/// 导出字段分类，用于 Excel 导出中心分组展示。
enum ExportFieldGroup {
  student('学生信息'),
  score('成绩'),
  perQuestion('每小题得分'),
  review('阅卷信息');

  const ExportFieldGroup(this.label);
  final String label;
}

/// 阅卷阶段，用于进度与耗时统计。
enum WorkStage {
  ocrRecognition('试卷识别'),
  independentSolve('AI 独立解题'),
  answerComparison('答案比对'),
  grading('智能评分'),
  modelReview('模型复核'),
  humanReview('人工复核');

  const WorkStage(this.label);
  final String label;
}
