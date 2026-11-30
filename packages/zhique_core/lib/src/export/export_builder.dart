import '../models/paper.dart';
import '../stats/statistics.dart';
import 'export_config.dart';
import 'xlsx.dart';

/// 根据教师配置生成真实的表格数据（不生成任何虚构字段值）。
class ExportBuilder {
  const ExportBuilder();

  SheetData buildScoreSheet({
    required Paper paper,
    required TaskStatistics statistics,
    required ExportConfig config,
    required String taskName,
  }) {
    final columns = <ColumnSpec>[];
    final resolvers = <SheetCell Function(StudentStat)>[];

    for (final col in config.columns) {
      columns.add(ColumnSpec(
        header: col.header,
        width: col.width,
        kind: _toXlsxKind(col.kind),
        decimals: col.decimals,
      ));
      resolvers.add((stat) => _resolve(col, stat, paper, statistics));
    }

    final rows = <List<SheetCell>>[];
    final ordered = config.includeStats
        ? (statistics.rankingAvailable
            ? ([...statistics.students]..sort((a, b) => (a.rank ?? 1 << 30).compareTo(b.rank ?? 1 << 30)))
            : ([...statistics.students]..sort((a, b) => a.student.displayName.compareTo(b.student.displayName))))
        : statistics.students;

    for (final stat in ordered) {
      rows.add([for (final r in resolvers) r(stat)]);
    }

    final title = config.title.trim().isEmpty ? null : config.title.trim();
    return SheetData(
      name: _safeSheetName(config.sheetName),
      columns: columns,
      rows: rows,
      title: title,
      titleRows: 1,
      footerNote: config.footerNote.trim().isEmpty ? null : config.footerNote.trim(),
    );
  }

  SheetData buildStatisticsSheet({
    required Paper paper,
    required TaskStatistics statistics,
    required String taskName,
  }) {
    final rows = <List<SheetCell>>[
      [
        const SheetCell.text('学生人数'),
        SheetCell.number(statistics.count, kind: CellKind.integer),
      ],
      [
        const SheetCell.text('试卷满分'),
        SheetCell.number(statistics.fullScore),
      ],
      [
        const SheetCell.text('班级平均分'),
        SheetCell.number(double.parse(statistics.average.toStringAsFixed(2)), decimals: 2),
      ],
      [
        const SheetCell.text('最高分'),
        SheetCell.number(statistics.highest),
      ],
      [
        const SheetCell.text('最低分'),
        SheetCell.number(statistics.lowest),
      ],
      [
        const SheetCell.text('平均得分率'),
        SheetCell.number(double.parse((statistics.averageRate * 100).toStringAsFixed(2)),
            kind: CellKind.percent),
      ],
      [
        const SheetCell.text('及格率'),
        SheetCell.number(double.parse((statistics.passRate * 100).toStringAsFixed(2)),
            kind: CellKind.percent),
      ],
      [
        const SheetCell.text('待复核题目数'),
        SheetCell.number(statistics.reviewPending, kind: CellKind.integer),
      ],
      [
        const SheetCell.text('成绩已确认人数'),
        SheetCell.number(statistics.confirmedCount, kind: CellKind.integer),
      ],
      [
        const SheetCell.text('排名状态'),
        SheetCell.text(statistics.rankingNote),
      ],
      [const SheetCell.blank()],
      [const SheetCell.text('成绩分布'), const SheetCell.text('人数')],
      for (final b in statistics.distribution)
        [SheetCell.text(b.label), SheetCell.number(b.count, kind: CellKind.integer)],
      [const SheetCell.blank()],
      [const SheetCell.text('任务名称'), SheetCell.text(taskName)],
      [const SheetCell.text('试卷名称'), SheetCell.text(paper.title)],
      if (paper.subject.isNotEmpty) [const SheetCell.text('学科'), SheetCell.text(paper.subject)],
    ];

    return SheetData(
      name: '统计',
      columns: const [
        ColumnSpec(header: '指标', width: 18),
        ColumnSpec(header: '数值', width: 26),
      ],
      rows: rows,
      freezeHeader: false,
      autoFilter: false,
    );
  }

  WorkbookData buildWorkbook({
    required Paper paper,
    required TaskStatistics statistics,
    required ExportConfig config,
    required String taskName,
  }) {
    final sheets = <SheetData>[
      buildScoreSheet(
        paper: paper,
        statistics: statistics,
        config: config,
        taskName: taskName,
      ),
    ];
    if (config.includeStats) {
      sheets.add(buildStatisticsSheet(paper: paper, statistics: statistics, taskName: taskName));
    }
    return WorkbookData(sheets: sheets, title: config.fileName);
  }

  SheetCell _resolve(ExportColumn col, StudentStat stat, Paper paper, TaskStatistics stats) {
    final s = stat.student;
    switch (col.key) {
      case 'name':
        return SheetCell.text(s.displayName);
      case 'studentNo':
        return SheetCell.text(s.studentNo);
      case 'className':
        return SheetCell.text(s.className);
      case 'gradeName':
        return SheetCell.text(s.gradeName);
      case 'school':
        return SheetCell.text(s.school);
      case 'studentCode':
        return SheetCell.text(s.tempCode.isEmpty ? s.id : s.tempCode);
      case 'total':
        return SheetCell.number(double.parse(stat.total.toStringAsFixed(2)));
      case 'fullScore':
        return SheetCell.number(stat.fullScore);
      case 'rate':
        return SheetCell.number(double.parse((stat.rate * 100).toStringAsFixed(2)),
            kind: CellKind.percent);
      case 'rank':
        return stat.rank == null
            ? const SheetCell.text('—')
            : SheetCell.number(stat.rank!, kind: CellKind.integer);
      case 'classAverage':
        return SheetCell.number(double.parse(stats.average.toStringAsFixed(2)));
      case 'classMax':
        return SheetCell.number(stats.highest);
      case 'classMin':
        return SheetCell.number(stats.lowest);
    }

    if (col.key.startsWith('extra.')) {
      final k = col.key.substring('extra.'.length);
      return SheetCell.text(s.extra[k] ?? '');
    }

    if (col.key.startsWith('q.')) {
      final parts = col.key.split('.');
      if (parts.length >= 3) {
        final questionId = parts[1];
        final field = parts[2];
        return _resolveQuestion(questionId, field, stat, paper);
      }
    }
    return const SheetCell.blank();
  }

  SheetCell _resolveQuestion(String questionId, String field, StudentStat stat, Paper paper) {
    Question? question;
    for (final q in paper.questions) {
      if (q.id == questionId) {
        question = q;
        break;
      }
    }
    if (question == null) return const SheetCell.blank();
    final score = stat.questionScores[questionId];
    switch (field) {
      case 'score':
        if (score == null) return const SheetCell.blank();
        return SheetCell.number(double.parse(score.toStringAsFixed(2)));
      default:
        return const SheetCell.blank();
    }
  }

  CellKind _toXlsxKind(CellKind kind) => kind;

  String _safeSheetName(String raw) {
    var name = raw.trim().isEmpty ? '成绩表' : raw.trim();
    name = name.replaceAll(RegExp(r'[\\/\*\?\:\[\]]'), '_');
    if (name.length > 31) name = name.substring(0, 31);
    return name;
  }
}

