// 生成真实示例成绩表（用于验证 XLSX 生成器与 Excel/WPS 兼容性）。
// 运行：dart run tools/gen_sample_xlsx.dart <输出路径>
import 'dart:io';

import 'package:zhique_core/zhique_core.dart';

Paper buildPaper() => const Paper(
      id: 'p-demo',
      title: '高三历史月考试卷',
      subject: '历史',
      grade: '高三',
      questions: [
        Question(
          id: 'q1',
          number: '1',
          section: '一、材料分析题',
          stem: '简述辛亥革命的历史意义。',
          maxScore: 6,
          type: QuestionType.subjective,
          standardAnswer: '辛亥革命推翻了清王朝的统治，结束了君主专制制度，推动了民主共和观念的传播。',
          rubric: [
            RubricPoint(id: 'p1', title: '推翻清王朝统治', score: 2),
            RubricPoint(id: 'p2', title: '结束君主专制制度', score: 2),
            RubricPoint(id: 'p3', title: '推动民主共和观念传播', score: 2),
          ],
        ),
        Question(
          id: 'q2',
          number: '2',
          stem: '下列属于辛亥革命成果的是（ ）',
          maxScore: 4,
          type: QuestionType.objective,
          standardAnswer: 'A,C',
        ),
      ],
    );

List<StudentResult> buildResults() => [
      StudentResult(
        student: const Student(
          id: 's1',
          name: '李思远',
          studentNo: '2024001',
          className: '高三(2)班',
          gradeName: '高三',
          school: '示例中学',
        ),
        taskId: 't-demo',
        scores: {
          'q1': const ScoreResult(questionId: 'q1', score: 6, maxScore: 6, status: ScoreStatus.confirmed),
          'q2': const ScoreResult(questionId: 'q2', score: 4, maxScore: 4, status: ScoreStatus.confirmed),
        },
        confirmed: true,
        updatedAt: DateTime(2026, 5, 20, 10, 30),
      ),
      StudentResult(
        student: const Student(
          id: 's2',
          name: '王雨桐',
          studentNo: '2024002',
          className: '高三(2)班',
          gradeName: '高三',
          school: '示例中学',
        ),
        taskId: 't-demo',
        scores: {
          'q1': const ScoreResult(questionId: 'q1', score: 4, maxScore: 6, status: ScoreStatus.confirmed),
          'q2': const ScoreResult(questionId: 'q2', score: 4, maxScore: 4, status: ScoreStatus.confirmed),
        },
        confirmed: true,
        updatedAt: DateTime(2026, 5, 20, 10, 31),
      ),
      StudentResult(
        student: const Student(
          id: 's3',
          name: '陈子涵',
          studentNo: '2024003',
          className: '高三(2)班',
          gradeName: '高三',
          school: '示例中学',
        ),
        taskId: 't-demo',
        scores: {
          'q1': const ScoreResult(questionId: 'q1', score: 2, maxScore: 6, status: ScoreStatus.confirmed),
          'q2': const ScoreResult(questionId: 'q2', score: 0, maxScore: 4, status: ScoreStatus.confirmed),
        },
        confirmed: true,
        updatedAt: DateTime(2026, 5, 20, 10, 32),
      ),
    ];

void main(List<String> args) {
  final out = args.isNotEmpty ? args.first : 'sample-export.xlsx';
  final paper = buildPaper();
  final stats = TaskStatistics.compute(paper: paper, results: buildResults());
  final config = ExportConfig(
    columns: [
      const ExportColumn(key: 'name', header: '姓名', width: 12),
      const ExportColumn(key: 'studentNo', header: '学号', width: 16),
      const ExportColumn(key: 'className', header: '班级', width: 14),
      const ExportColumn(key: 'total', header: '总成绩', width: 10, kind: CellKind.decimal),
      const ExportColumn(key: 'fullScore', header: '试卷满分', width: 10, kind: CellKind.decimal),
      const ExportColumn(key: 'rate', header: '得分率', width: 10, kind: CellKind.percent),
      const ExportColumn(key: 'rank', header: '班级排名', width: 10, kind: CellKind.integer),
      const ExportColumn(key: 'q.q1.score', header: '第1题(6分)', width: 12, kind: CellKind.decimal),
      const ExportColumn(key: 'q.q2.score', header: '第2题(4分)', width: 12, kind: CellKind.decimal),
    ],
    fileName: '智阅示例成绩表',
    sheetName: '高三2班成绩',
    title: '高三(2)班 历史月考成绩表',
    includeStats: true,
    includeQuestionDetails: true,
    footerNote: '由智阅生成 · 示例数据，仅用于验证导出功能',
  );
  final workbook = const ExportBuilder().buildWorkbook(
    paper: paper,
    statistics: stats,
    config: config,
    taskName: '高三历史月考',
  );
  final bytes = XlsxWriter().build(workbook);
  final file = File(out);
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(bytes);
  stdout.writeln('written ${file.path} (${bytes.length} bytes)');
  stdout.writeln('统计：${stats.count} 人，平均 ${stats.average.toStringAsFixed(2)}，最高 ${stats.highest}，最低 ${stats.lowest}');
  stdout.writeln('排名：${stats.ranked.map((e) => '${e.student.name}=${e.rank}').join(', ')}');
}
