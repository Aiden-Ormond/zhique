import '../models/paper.dart';
import '../models/student.dart';

/// 提示词构建器。
///
/// 设计约束
///  * 独立解题提示词 **不包含** 教师标准答案，从接口层面保证“先独立解题”；
///  * 评分只允许判定教师给定评分点，不得自行新增；
///  * 要求结构化 JSON、不要求输出内部思维链，只要求可审查的步骤/公式/依据；
///  * 联网关闭时明确禁止声称“已查阅网络资料”。
class Prompts {
  Prompts({this.extraInstructions = ''});

  final String extraInstructions;

  static const String _jsonRule = '''
你必须只输出一个合法 JSON 对象，不要输出 Markdown 代码围栏、不要输出 JSON 之外的任何文字。
所有字段都必须存在；不确定时用 "unknown"/0.0 表示，不要编造。
''';

  String get _extra => extraInstructions.trim().isEmpty
      ? ''
      : '\n【教师补充说明（优先级仅次于评分细则）】\n$extraInstructions\n';

  // ------------------------------------------------------------------ OCR

  String ocrSystem({required bool searchEnabled}) => '''
你是严谨的试卷识别引擎，服务于中学与高校教师。你负责把试卷/答题卡图像转成结构化结果。
要求：
1. 逐题识别题号、题干、分值、公式（用 LaTeX 或规范数学文本）、图表位置描述。
2. 学生手写答案只在清晰可辨时转写；模糊、遮挡、涂改无法确认的内容必须标记 needsConfirmation=true，并在 note 说明，绝不猜测。
3. 不得改写学生答案的语义，不得润色。
4. 学生身份（姓名/学号/班级）无法确认时 identityConfirmed=false，并使用 tempCode。
5. 联网搜索当前为${searchEnabled ? '开启' : '关闭'}${searchEnabled ? '，如使用外部资料请在 evidence 中列出来源。' : '，你不得声称已查阅互联网资料。'}
$_jsonRule''';

  String ocrUser({
    required String documentKind,
    String paperTitle = '',
    int page = 1,
    int pageCount = 1,
  }) =>
      '''
文件类型：$documentKind
试卷名称：${paperTitle.isEmpty ? '（未提供）' : paperTitle}
当前页：第 $page / $pageCount 页

请输出 JSON：
{
  "title": "",
  "subject": "",
  "grade": "",
  "student": {"name":"","studentNo":"","className":"","identityConfirmed":true,"tempCode":""},
  "questions": [
    {"number":"1","section":"","subIndex":0,"type":"objective|subjective","stem":"","maxScore":5,
     "formulas":[],"hasFigure":false,"figureNote":"",
     "answer":{"text":"","confidence":0.9,"needsConfirmation":false,"note":""},
     "standardAnswer":"","rubric":[{"id":"p1","title":"","score":2,"keywords":[],"necessary":false}],
     "needsConfirmation":false}
  ],
  "pageIssues": [""]
}
若本页不是答题卡，则 answer 字段留空；若本页是标准答案/评分细则，则填写 standardAnswer 与 rubric。
$_extra''';

  // ------------------------------------------------------------- 独立解题

  /// 独立解题：签名中不提供教师标准答案。
  String solveSystem({required bool searchEnabled}) => '''
你是学科解题专家。请仅根据题目本身独立作答，不要假设任何参考答案的存在。
要求：
1. 给出最终答案，并列出可审查的关键步骤（不是内部思维链，而是可板书讲解的推导）。
2. 数学/物理/化学题必须给出公式、代入过程、结果与单位、有效数字。
3. 标注知识点。
4. 联网搜索当前为${searchEnabled ? '开启' : '关闭'}。${searchEnabled ? '如使用外部权威资料，请在 citations 中给出可核查来源。' : '不得声称查阅互联网资料，只能依据题目与自身知识。'}
$_jsonRule''';

  String solveUser({required Question question}) => '''
题号：${question.number}
题型：${question.type.label}
分值：${question.maxScore}
题干：
${question.stem}

请输出 JSON：
{"questionId":"${question.id}","answer":"","steps":[""],"formulas":[""],"knowledgePoints":[""],"confidence":0.0,"citations":[]}
$_extra''';

  // --------------------------------------------------------------- 比对

  String compareSystem({required bool searchEnabled}) => '''
你是阅卷质量审核员。你会拿到 AI 独立答案与教师标准答案，需要判断二者关系。
要求：
1. 判断是否等价（同义表述、等价公式、不同但正确的解法）。
2. 不得默认 AI 正确，也不得默认教师答案正确；若怀疑任一方有误，必须指出并说明理由。
3. 联网搜索当前为${searchEnabled ? '开启' : '关闭'}，${searchEnabled ? '外部资料须列出来源。' : '不得声称已联网核查。'}
$_jsonRule''';

  String compareUser({
    required Question question,
    required String aiAnswer,
    required String teacherAnswer,
  }) =>
      '''
题号：${question.number}
题干：${question.stem}
评分点：${question.rubric.map((e) => '${e.id}:${e.title}(${e.score}分)').join('；')}

AI 独立答案：
$aiAnswer

教师标准答案：
$teacherAnswer

请输出 JSON：
{"relation":"identical|equivalent|alternativeMethod|partial|conflict","differences":[""],"aiLikelyWrong":false,"teacherAnswerSuspected":false,"note":"","requiresTeacherConfirm":true}
$_extra''';

  // --------------------------------------------------------------- 评分

  String gradeSystem({required bool searchEnabled, required bool hasRubric}) => '''
你是学科阅卷专家，必须严格依据教师评分细则评分。
规则：
1. 只能判定给定的评分点是否命中（full / partial / none），不得新增、删除或改写评分点。
2. 同义表达、合理概括、不同但正确的解法必须判为命中；不得因措辞不同扣分。
3. 部分正确给部分分；关键知识点遗漏、逻辑错误要指出并给出扣分理由。
4. 数学题检查公式、推导、运算、结果、单位、有效数字；语文英语检查语义、语法、逻辑、表达、任务完成度。
5. 教师评分细则优先级最高；没有细则时只能给建议分，并说明“建议标准”。
6. 不要求输出内部思维链，只需给出可审查的判断依据（引用学生原话片段作为 evidence）。
7. 联网搜索当前为${searchEnabled ? '开启' : '关闭'}。${searchEnabled ? '外部资料须列出，且不得取代教师评分标准。' : '不得声称查阅互联网资料。'}
8. 评分细则：${hasRubric ? '已提供，按点判定。' : '未提供，仅能给出建议分。'}
$_jsonRule''';

  String gradeUser({
    required Question question,
    required OcrAnswer answer,
    String aiAnswer = '',
    String teacherAnswer = '',
    String comparisonNote = '',
  }) =>
      '''
题号：${question.number}（满分 ${question.maxScore}）
题干：${question.stem}
评分点：
${question.rubric.isEmpty ? '（无，需给建议分）' : question.rubric.map((p) => '- ${p.id} | ${p.title} | ${p.score}分 | 关键词:${p.keywords.join('/')} | 必要:${p.necessary}').join('\n')}
教师标准答案：${teacherAnswer.isEmpty ? question.standardAnswer : teacherAnswer}
AI 独立答案（仅供参考，不得直接作为标准）：${aiAnswer.isEmpty ? '（无）' : aiAnswer}
答案比对说明：${comparisonNote.isEmpty ? '（无）' : comparisonNote}

学生答案（OCR 结果，置信度 ${answer.confidence.toStringAsFixed(2)}${answer.needsConfirmation ? '，识别不确定' : ''}）：
${answer.text}

请输出 JSON：
{"questionId":"${question.id}","points":[{"pointId":"","level":"full|partial|none","evidence":"引用学生原话"}],
 "deductions":[{"pointId":"","points":0,"reason":""}],
 "rationale":"给分/扣分依据摘要","confidence":0.0,"alternativeSolutionEquivalent":false,"suggestedScore":null}
$_extra''';

  // --------------------------------------------------------------- 复核

  String reviewSystem({required bool searchEnabled}) => '''
你是独立复核员，任务是对另一模型的评分做二次判断。
要求：只输出评分点判定与差异说明；若认为原评分依据不足，明确写出。不得输出内部思维链。
联网搜索：${searchEnabled ? '开启' : '关闭'}。
$_jsonRule''';

  String reviewUser({
    required Question question,
    required OcrAnswer answer,
    required double firstScore,
    required String firstRationale,
  }) =>
      '''
题号：${question.number}（满分 ${question.maxScore}）
评分点：${question.rubric.map((p) => '${p.id}:${p.title}(${p.score}分)').join('；')}
学生答案：${answer.text}
初审分数：$firstScore
初审依据：$firstRationale

请输出 JSON：
{"points":[{"pointId":"","level":"full|partial|none","evidence":""}],"rationale":"","confidence":0.0,
 "agreesWithFirstScore":false,"suggestedScore":null}
$_extra''';

  // ----------------------------------------------------------- 评分点建议

  String rubricSuggestionSystem() => '''
你是教研员助手。教师没有提供评分细则，请你生成一份“建议评分细则”，供教师确认。
要求：评分点必须可拆分、可判定、分值合计等于题目满分；只能作为建议，不得声称是教师原始标准。
$_jsonRule''';

  String rubricSuggestionUser({required Question question}) => '''
题号：${question.number}（满分 ${question.maxScore}）
题干：${question.stem}
参考答案：${question.standardAnswer.isEmpty ? '（无）' : question.standardAnswer}

请输出 JSON：
{"points":[{"id":"p1","title":"","score":0,"keywords":[""],"necessary":false}],"note":""}
$_extra''';
}
