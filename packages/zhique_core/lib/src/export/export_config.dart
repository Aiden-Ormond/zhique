import 'dart:convert';

import '../models/enums.dart';
import 'xlsx.dart' show CellKind;

/// Excel 导出字段目录。key 决定取值逻辑，header 可被教师改名。
class ExportFieldCatalog {
  static const List<ExportColumn> studentFields = [
    ExportColumn(key: 'name', header: '姓名', width: 12, kind: CellKind.text, group: ExportFieldGroup.student),
    ExportColumn(key: 'studentNo', header: '学号', width: 16, kind: CellKind.text, group: ExportFieldGroup.student),
    ExportColumn(key: 'className', header: '班级', width: 14, kind: CellKind.text, group: ExportFieldGroup.student),
    ExportColumn(key: 'gradeName', header: '年级', width: 12, kind: CellKind.text, group: ExportFieldGroup.student),
    ExportColumn(key: 'school', header: '学校', width: 18, kind: CellKind.text, group: ExportFieldGroup.student),
    ExportColumn(key: 'studentCode', header: '学生编号', width: 14, kind: CellKind.text, group: ExportFieldGroup.student),
  ];

  static const List<ExportColumn> scoreFields = [
    ExportColumn(key: 'total', header: '总成绩', width: 10, kind: CellKind.decimal, group: ExportFieldGroup.score),
    ExportColumn(key: 'fullScore', header: '试卷满分', width: 10, kind: CellKind.decimal, group: ExportFieldGroup.score),
    ExportColumn(key: 'rate', header: '得分率', width: 10, kind: CellKind.percent, group: ExportFieldGroup.score),
    ExportColumn(key: 'rank', header: '班级排名', width: 10, kind: CellKind.integer, group: ExportFieldGroup.score),
    ExportColumn(key: 'classAverage', header: '平均分', width: 10, kind: CellKind.decimal, group: ExportFieldGroup.score),
    ExportColumn(key: 'classMax', header: '最高分', width: 10, kind: CellKind.decimal, group: ExportFieldGroup.score),
    ExportColumn(key: 'classMin', header: '最低分', width: 10, kind: CellKind.decimal, group: ExportFieldGroup.score),
  ];
}

class ExportColumn {
  const ExportColumn({
    required this.key,
    required this.header,
    this.width = 12,
    this.kind = CellKind.text,
    this.group = ExportFieldGroup.score,
    this.decimals = 1,
  });

  final String key;
  final String header;
  final double width;
  final CellKind kind;
  final ExportFieldGroup group;
  final int decimals;

  ExportColumn copyWith({String? header, double? width, int? decimals}) => ExportColumn(
        key: key,
        header: header ?? this.header,
        width: width ?? this.width,
        kind: kind,
        group: group,
        decimals: decimals ?? this.decimals,
      );

  Map<String, dynamic> toJson() => {
        'key': key,
        'header': header,
        'width': width,
        'kind': kind.name,
        'group': group.name,
        'decimals': decimals,
      };

  static ExportColumn fromJson(Map<String, dynamic> j) => ExportColumn(
        key: '${j['key']}',
        header: '${j['header'] ?? ''}',
        width: (j['width'] as num?)?.toDouble() ?? 12,
        kind: CellKind.values.firstWhere((e) => e.name == j['kind'], orElse: () => CellKind.text),
        group: ExportFieldGroup.values.firstWhere(
          (e) => e.name == j['group'],
          orElse: () => ExportFieldGroup.score,
        ),
        decimals: (j['decimals'] as num?)?.toInt() ?? 1,
      );
}

/// 导出配置：完全由教师勾选/排序/改名，导出前可预览。
class ExportConfig {
  const ExportConfig({
    required this.columns,
    this.fileName = '智阅成绩',
    this.sheetName = '成绩表',
    this.title = '',
    this.includeStats = true,
    this.includeQuestionDetails = false,
    this.includeReviewInfo = false,
    this.selectedQuestionIds = const {},
    this.footerNote = '',
  });

  final List<ExportColumn> columns;
  final String fileName;
  final String sheetName;
  final String title;
  final bool includeStats;
  final bool includeQuestionDetails;
  final bool includeReviewInfo;

  /// 需要逐题导出的题目 ID；为空且 includeQuestionDetails=true 表示全部题目。
  final Set<String> selectedQuestionIds;
  final String footerNote;

  static ExportConfig defaultConfig() => ExportConfig(
        columns: [...ExportFieldCatalog.studentFields.take(2), ...ExportFieldCatalog.scoreFields.take(3)],
      );

  ExportConfig copyWith({
    List<ExportColumn>? columns,
    String? fileName,
    String? sheetName,
    String? title,
    bool? includeStats,
    bool? includeQuestionDetails,
    bool? includeReviewInfo,
    Set<String>? selectedQuestionIds,
    String? footerNote,
  }) =>
      ExportConfig(
        columns: columns ?? this.columns,
        fileName: fileName ?? this.fileName,
        sheetName: sheetName ?? this.sheetName,
        title: title ?? this.title,
        includeStats: includeStats ?? this.includeStats,
        includeQuestionDetails: includeQuestionDetails ?? this.includeQuestionDetails,
        includeReviewInfo: includeReviewInfo ?? this.includeReviewInfo,
        selectedQuestionIds: selectedQuestionIds ?? this.selectedQuestionIds,
        footerNote: footerNote ?? this.footerNote,
      );

  Map<String, dynamic> toJson() => {
        'columns': columns.map((e) => e.toJson()).toList(),
        'fileName': fileName,
        'sheetName': sheetName,
        'title': title,
        'includeStats': includeStats,
        'includeQuestionDetails': includeQuestionDetails,
        'includeReviewInfo': includeReviewInfo,
        'selectedQuestionIds': selectedQuestionIds.toList(),
        'footerNote': footerNote,
      };

  static ExportConfig fromJson(Map<String, dynamic> j) => ExportConfig(
        columns: ((j['columns'] as List?) ?? const [])
            .map((e) => ExportColumn.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
        fileName: '${j['fileName'] ?? '智阅成绩'}',
        sheetName: '${j['sheetName'] ?? '成绩表'}',
        title: '${j['title'] ?? ''}',
        includeStats: j['includeStats'] as bool? ?? true,
        includeQuestionDetails: j['includeQuestionDetails'] as bool? ?? false,
        includeReviewInfo: j['includeReviewInfo'] as bool? ?? false,
        selectedQuestionIds:
            ((j['selectedQuestionIds'] as List?) ?? const []).map((e) => '$e').toSet(),
        footerNote: '${j['footerNote'] ?? ''}',
      );
}

/// 可复用的导出模板。
class ExportTemplate {
  const ExportTemplate({required this.name, required this.config, required this.createdAt});
  final String name;
  final ExportConfig config;
  final DateTime createdAt;

  Map<String, dynamic> toJson() => {
        'name': name,
        'config': config.toJson(),
        'createdAt': createdAt.toIso8601String(),
      };

  static ExportTemplate fromJson(Map<String, dynamic> j) => ExportTemplate(
        name: '${j['name']}',
        config: ExportConfig.fromJson((j['config'] as Map?)?.cast<String, dynamic>() ?? const {}),
        createdAt: DateTime.tryParse('${j['createdAt'] ?? ''}') ?? DateTime.now(),
      );
}

/// 模板集合（持久化到本地数据库，这里只做序列化与增删改）。
class ExportTemplateStore {
  ExportTemplateStore({List<ExportTemplate>? templates})
      : _templates = List<ExportTemplate>.from(templates ?? const []);

  final List<ExportTemplate> _templates;

  List<ExportTemplate> get templates => List.unmodifiable(_templates);

  void save(ExportTemplate template) {
    final i = _templates.indexWhere((t) => t.name == template.name);
    if (i >= 0) {
      _templates[i] = template;
    } else {
      _templates.add(template);
    }
  }

  bool remove(String name) {
    final before = _templates.length;
    _templates.removeWhere((t) => t.name == name);
    return _templates.length != before;
  }

  ExportConfig? configOf(String name) {
    for (final t in _templates) {
      if (t.name == name) return t.config;
    }
    return null;
  }

  String toJson() => jsonEncode(_templates.map((e) => e.toJson()).toList());

  static ExportTemplateStore fromJson(String? raw) {
    if (raw == null || raw.trim().isEmpty) return ExportTemplateStore();
    try {
      final list = jsonDecode(raw);
      if (list is! List) return ExportTemplateStore();
      return ExportTemplateStore(
        templates: list
            .whereType<Map>()
            .map((e) => ExportTemplate.fromJson(e.cast<String, dynamic>()))
            .toList(),
      );
    } catch (_) {
      return ExportTemplateStore();
    }
  }
}

/// 校验配置，返回人可读的问题列表（空表示可用）。
List<String> validateExportConfig(ExportConfig config) {
  final issues = <String>[];
  if (config.fileName.trim().isEmpty) issues.add('文件名不能为空');
  if (config.sheetName.trim().isEmpty) issues.add('工作表名称不能为空');
  if (config.sheetName.length > 31) issues.add('工作表名称不能超过 31 个字符');
  if (config.sheetName.contains(RegExp(r'[\\/\*\?\:\[\]]'))) {
    issues.add(r'工作表名称不能包含 \ / * ? : [ ]');
  }
  if (config.columns.isEmpty) issues.add('至少需要选择一列');
  final keys = config.columns.map((e) => e.key).toList();
  if (keys.toSet().length != keys.length) issues.add('存在重复字段列');
  if (config.includeQuestionDetails && config.selectedQuestionIds.isEmpty) {
    // 允许：空表示全部题目
  }
  return issues;
}
