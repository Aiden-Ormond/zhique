import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:test/test.dart';
import 'package:zhique_core/zhique_core.dart';

Paper _paper() => const Paper(
      id: 'p1',
      title: '高三历史月考试卷',
      subject: '历史',
      grade: '高三',
      questions: [
        Question(
          id: 'q1',
          number: '1',
          stem: '辛亥革命的历史意义',
          maxScore: 6,
          standardAnswer: '推翻清王朝',
          rubric: [
            RubricPoint(id: 'p1', title: '推翻清王朝', score: 2),
            RubricPoint(id: 'p2', title: '结束君主专制', score: 2),
            RubricPoint(id: 'p3', title: '传播民主共和', score: 2),
          ],
        ),
        Question(
          id: 'q2',
          number: '2',
          stem: '选择题',
          maxScore: 4,
          type: QuestionType.objective,
          standardAnswer: 'A,C',
        ),
      ],
    );

List<StudentResult> _results() => [
      StudentResult(
        student: const Student(
          id: 's1',
          name: '李四',
          studentNo: '2024002',
          className: '高三(2)班',
          gradeName: '高三',
        ),
        taskId: 't1',
        scores: {
          'q1': ScoreResult(
            questionId: 'q1',
            score: 4,
            maxScore: 6,
            status: ScoreStatus.confirmed,
            pointHits: const [PointAssessment(pointId: 'p1', level: HitLevel.full)],
          ),
          'q2': ScoreResult(questionId: 'q2', score: 4, maxScore: 4, status: ScoreStatus.confirmed),
        },
        confirmed: true,
      ),
      StudentResult(
        student: const Student(
          id: 's2',
          name: '王五',
          studentNo: '2024003',
          className: '高三(2)班',
          gradeName: '高三',
        ),
        taskId: 't1',
        scores: {
          'q1': ScoreResult(questionId: 'q1', score: 6, maxScore: 6, status: ScoreStatus.confirmed),
          'q2': ScoreResult(questionId: 'q2', score: 2, maxScore: 4, status: ScoreStatus.confirmed),
        },
        confirmed: true,
      ),
    ];

void main() {
  final paper = _paper();
  final stats = TaskStatistics.compute(paper: paper, results: _results());
  final builder = const ExportBuilder();

  Map<String, String> unzip(List<int> bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    final files = <String, String>{};
    for (final f in archive.files) {
      if (!f.isFile) continue;
      files[f.name] = utf8.decode(f.content as List<int>, allowMalformed: true);
    }
    return files;
  }

  test('生成合法 XLSX 结构（必需部件齐全）', () {
    final config = ExportConfig(
      columns: const [
        ExportColumn(key: 'name', header: '姓名'),
        ExportColumn(key: 'total', header: '总成绩', kind: CellKind.decimal),
        ExportColumn(key: 'rate', header: '得分率', kind: CellKind.percent),
      ],
      fileName: '高三2班历史月考',
      sheetName: '成绩表',
      title: '高三(2)班 历史月考成绩表',
    );
    final workbook = builder.buildWorkbook(paper: paper, statistics: stats, config: config, taskName: '历史月考');
    final bytes = XlsxWriter().build(workbook);
    final files = unzip(bytes);

    expect(
      files.keys,
      containsAll([
        '[Content_Types].xml',
        '_rels/.rels',
        'xl/workbook.xml',
        'xl/_rels/workbook.xml.rels',
        'xl/styles.xml',
        'xl/worksheets/sheet1.xml',
        'xl/worksheets/sheet2.xml',
      ]),
    );
    expect(files['xl/workbook.xml'], contains('成绩表'));
    expect(files['xl/workbook.xml'], contains('统计'));

    final sheet1 = files['xl/worksheets/sheet1.xml']!;
    // 有标题行时：标题 + 表头一起冻结（ySplit=2）
    expect(sheet1, contains('<pane ySplit="2"'));
    expect(sheet1, contains('state="frozen"'));
    expect(sheet1, contains('customWidth="1"'));
    expect(sheet1, contains('高三(2)班 历史月考成绩表'));
    expect(sheet1, contains('t="inlineStr"'));
    expect(sheet1, contains('李四'));
    expect(sheet1, contains('<v>8</v>')); // 李四总分 4+4
    expect(sheet1, contains('s="5"')); // 百分比样式
    expect(sheet1, contains('<autoFilter'));

    // 表头顺序与配置一致（教师可调整列顺序）
    final headers = RegExp(r'<is><t[^>]*>([^<]*)</t></is>')
        .allMatches(sheet1)
        .map((m) => m.group(1)!)
        .where((e) => const ['姓名', '总成绩', '得分率'].contains(e))
        .toList();
    expect(headers, ['姓名', '总成绩', '得分率']);
  });

  test('无标题时只冻结表头一行', () {
    final config = ExportConfig(
      columns: const [ExportColumn(key: 'name', header: '姓名')],
      sheetName: '无标题',
      includeStats: false,
    );
    final files = unzip(XlsxWriter().build(
      builder.buildWorkbook(paper: paper, statistics: stats, config: config, taskName: 't'),
    ));
    expect(files['xl/worksheets/sheet1.xml'], contains('<pane ySplit="1"'));
  });

  test('自定义列名与列顺序生效，统计表可关闭', () {
    final config = ExportConfig(
      columns: const [
        ExportColumn(key: 'total', header: '总分（自定义）', kind: CellKind.decimal),
        ExportColumn(key: 'name', header: '学生'),
      ],
      sheetName: '成绩',
      includeStats: false,
      fileName: '自定义',
    );
    final workbook = builder.buildWorkbook(paper: paper, statistics: stats, config: config, taskName: 't');
    expect(workbook.sheets.length, 1);
    final files = unzip(XlsxWriter().build(workbook));
    final sheet1 = files['xl/worksheets/sheet1.xml']!;
    final firstHeaderIndex = sheet1.indexOf('总分（自定义）');
    final secondHeaderIndex = sheet1.indexOf('>学生<');
    expect(firstHeaderIndex, greaterThan(0));
    expect(secondHeaderIndex, greaterThan(firstHeaderIndex));
  });

  test('逐题得分导出与题号一致（含小题）', () {
    final config = ExportConfig(
      columns: const [
        ExportColumn(key: 'name', header: '姓名'),
        ExportColumn(key: 'q.q1.score', header: '第1题'),
        ExportColumn(key: 'q.q2.score', header: '第2题'),
      ],
      sheetName: '逐题',
      includeQuestionDetails: true,
    );
    final files = unzip(XlsxWriter().build(
      builder.buildWorkbook(paper: paper, statistics: stats, config: config, taskName: 't'),
    ));
    final sheet1 = files['xl/worksheets/sheet1.xml']!;
    expect(sheet1, contains('第1题'));
    expect(sheet1, contains('第2题'));
    // 王五第1题 6 分
    expect(sheet1, contains('<v>6</v>'));
  });

  test('中文表头/内容为 UTF-8，无乱码且不依赖共享字符串', () {
    final config = ExportConfig.defaultConfig();
    final files = unzip(XlsxWriter().build(
      builder.buildWorkbook(paper: paper, statistics: stats, config: config, taskName: 't'),
    ));
    expect(files['xl/worksheets/sheet1.xml'], contains('姓名'));
    expect(files.containsKey('xl/sharedStrings.xml'), isFalse);
  });

  test('导出模板可保存、读取、删除（JSON 往返）', () {
    final store = ExportTemplateStore();
    final config = ExportConfig(
      columns: const [ExportColumn(key: 'name', header: '姓名')],
      fileName: '模板A',
      sheetName: 'A',
    );
    store.save(ExportTemplate(name: '只导出姓名', config: config, createdAt: DateTime(2026, 1, 1)));
    final restored = ExportTemplateStore.fromJson(store.toJson());
    expect(restored.templates.single.name, '只导出姓名');
    expect(restored.configOf('只导出姓名')!.columns.single.key, 'name');
    expect(restored.remove('只导出姓名'), isTrue);
    expect(restored.templates, isEmpty);
  });

  test('配置校验给出可操作提示', () {
    expect(validateExportConfig(const ExportConfig(columns: [])), contains('至少需要选择一列'));
    expect(
      validateExportConfig(const ExportConfig(
        columns: [ExportColumn(key: 'name', header: '姓名')],
        sheetName: '非法/名称',
      )),
      isNotEmpty,
    );
    expect(
      validateExportConfig(const ExportConfig(
        columns: [
          ExportColumn(key: 'name', header: 'A'),
          ExportColumn(key: 'name', header: 'B'),
        ],
      )),
      contains('存在重复字段列'),
    );
  });

  test('工作表名称超过 31 字符被安全截断', () {
    final config = ExportConfig(
      columns: const [ExportColumn(key: 'name', header: '姓名')],
      sheetName: '这是一个非常非常非常非常非常非常长的成绩表名称用于测试截断逻辑',
    );
    final workbook = builder.buildWorkbook(paper: paper, statistics: stats, config: config, taskName: 't');
    expect(workbook.sheets.first.name.length, lessThanOrEqualTo(31));
  });

  test('成绩数值为真实数字而非文本', () {
    final config = ExportConfig(
      columns: const [ExportColumn(key: 'total', header: '总成绩', kind: CellKind.decimal)],
    );
    final files = unzip(XlsxWriter().build(
      builder.buildWorkbook(paper: paper, statistics: stats, config: config, taskName: 't'),
    ));
    final sheet1 = files['xl/worksheets/sheet1.xml']!;
    // 数字单元格不应带 t="inlineStr"
    final numericCells = RegExp(r'<c r="A\d+" s="\d+"><v>[\d.]+</v></c>').allMatches(sheet1);
    expect(numericCells.length, 2);
  });
}
