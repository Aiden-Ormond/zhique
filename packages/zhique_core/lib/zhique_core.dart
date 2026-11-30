/// 智阅核心引擎（纯 Dart，无 Flutter 依赖）。
///
/// 结构：
///  models/     数据结构（试卷、评分点、学生、任务、评分结果）
///  ai/         供应商适配、能力映射、提示词、JSON 解析
///  grading/    规范化、评分细则引擎、答案比对、复核策略、阅卷流水线
///  tasks/      进度与剩余时间估算、任务执行器
///  export/     XLSX 生成、导出字段配置与模板
///  stats/      成绩统计
///  documents/  上传资料解析与格式校验
library zhique_core;

export 'src/ai/ai_client.dart';
export 'src/ai/prompts.dart';
export 'src/documents/document_reader.dart';
export 'src/export/export_builder.dart';
export 'src/export/export_config.dart';
export 'src/export/xlsx.dart';
export 'src/grading/comparison.dart';
export 'src/grading/grading_engine.dart';
export 'src/grading/normalize.dart';
export 'src/grading/pipeline.dart';
export 'src/grading/rubric_engine.dart';
export 'src/models/ai_model.dart';
export 'src/models/enums.dart';
export 'src/models/paper.dart';
export 'src/models/student.dart';
export 'src/stats/statistics.dart';
export 'src/tasks/eta.dart';
export 'src/tasks/runner.dart';
export 'src/tasks/task.dart';
