import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:zhique_core/zhique_core.dart';

import '../data/database.dart';

/// API Key 存储在系统安全存储（Android Keystore / Windows DPAPI + flutter_secure_storage），
/// 不写入 SQLite、不写入日志、不进备份文件。
class SecureKeyStore {
  SecureKeyStore([FlutterSecureStorage? storage])
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
            );

  final FlutterSecureStorage _storage;

  Future<void> write(String ref, String key) => _storage.write(key: 'zhique.key.$ref', value: key);

  Future<String> read(String ref) async => (await _storage.read(key: 'zhique.key.$ref')) ?? '';

  Future<void> delete(String ref) => _storage.delete(key: 'zhique.key.$ref');
}

/// 应用级设置（持久化在 kv 表）。
class AppSettings {
  const AppSettings({
    this.themeMode = 'system',
    this.locale = 'zh',
    this.exportDir = '',
    this.confirmBeforeSend = true,
    this.concurrency = 2,
    this.searchEnabled = false,
    this.thinking = ThinkingLevel.standard,
    this.enableReviewModel = true,
    this.multiModelCrossCheck = false,
  });

  final String themeMode;
  final String locale;
  final String exportDir;

  /// 上传前明确告知学生数据会发送到第三方模型服务的确认开关。
  final bool confirmBeforeSend;
  final int concurrency;
  final bool searchEnabled;
  final ThinkingLevel thinking;
  final bool enableReviewModel;
  final bool multiModelCrossCheck;

  AppSettings copyWith({
    String? themeMode,
    String? locale,
    String? exportDir,
    bool? confirmBeforeSend,
    int? concurrency,
    bool? searchEnabled,
    ThinkingLevel? thinking,
    bool? enableReviewModel,
    bool? multiModelCrossCheck,
  }) =>
      AppSettings(
        themeMode: themeMode ?? this.themeMode,
        locale: locale ?? this.locale,
        exportDir: exportDir ?? this.exportDir,
        confirmBeforeSend: confirmBeforeSend ?? this.confirmBeforeSend,
        concurrency: concurrency ?? this.concurrency,
        searchEnabled: searchEnabled ?? this.searchEnabled,
        thinking: thinking ?? this.thinking,
        enableReviewModel: enableReviewModel ?? this.enableReviewModel,
        multiModelCrossCheck: multiModelCrossCheck ?? this.multiModelCrossCheck,
      );

  Map<String, dynamic> toJson() => {
        'themeMode': themeMode,
        'locale': locale,
        'exportDir': exportDir,
        'confirmBeforeSend': confirmBeforeSend,
        'concurrency': concurrency,
        'searchEnabled': searchEnabled,
        'thinking': thinking.name,
        'enableReviewModel': enableReviewModel,
        'multiModelCrossCheck': multiModelCrossCheck,
      };

  factory AppSettings.fromJson(Map<String, dynamic> j) => AppSettings(
        themeMode: '${j['themeMode'] ?? 'system'}',
        locale: '${j['locale'] ?? 'zh'}',
        exportDir: '${j['exportDir'] ?? ''}',
        confirmBeforeSend: j['confirmBeforeSend'] as bool? ?? true,
        concurrency: (j['concurrency'] as num?)?.toInt() ?? 2,
        searchEnabled: j['searchEnabled'] as bool? ?? false,
        thinking: ThinkingLevel.fromName(j['thinking'] as String?),
        enableReviewModel: j['enableReviewModel'] as bool? ?? true,
        multiModelCrossCheck: j['multiModelCrossCheck'] as bool? ?? false,
      );
}

class SettingsRepository {
  SettingsRepository(this.db);
  final AppDatabase db;

  Future<AppSettings> load() async {
    final raw = await db.getValue('app.settings');
    if (raw == null || raw.isEmpty) return const AppSettings();
    try {
      return AppSettings.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return const AppSettings();
    }
  }

  Future<void> save(AppSettings settings) => db.setValue('app.settings', jsonEncode(settings.toJson()));

  Future<String> loadExportTemplates() async => (await db.getValue('export.templates')) ?? '';

  Future<void> saveExportTemplates(String json) => db.setValue('export.templates', json);
}

/// 试卷导入：把上传文件转换为结构化试卷。
///
/// 文本型文件（DOCX/XLSX/TXT、含文字的 PDF）直接抽取文本交给模型；
/// 图片（PNG/JPG）交给视觉模型逐页识别。扫描版 PDF 无法在本机光栅化时会明确提示。
class ImportService {
  ImportService({required this.aiClient, required this.keyStore});

  final AiClient aiClient;
  final SecureKeyStore keyStore;

  static const Set<String> imageExt = {'.png', '.jpg', '.jpeg'};

  Future<PaperDraft> analyze({
    required List<PlatformFile> files,
    required AiModelConfig model,
    required AdvancedSettings settings,
    required String modelApiKeyRef,
  }) async {
    final reader = DocumentReader();
    final prompts = Prompts(extraInstructions: settings.extraInstructions);
    final questions = <Question>[];
    final warnings = <String>[];
    String title = '';
    String subject = '';
    String grade = '';

    for (final file in files) {
      final path = file.path;
      if (path == null) {
        warnings.add('文件 ${file.name} 无法读取（缺少路径）');
        continue;
      }
      final reason = reader.unsupportedReason(file.name);
      if (reason != null) {
        warnings.add(reason);
        continue;
      }
      final bytes = await File(path).readAsBytes();
      final inspection = await reader.inspect(file.name, bytes);

      if (imageExt.contains(p.extension(file.name).toLowerCase())) {
        final resp = await aiClient.complete(
          model,
          AiRequest(
            systemPrompt: prompts.ocrSystem(searchEnabled: settings.searchEnabled),
            userPrompt: prompts.ocrUser(
              documentKind: DocumentKind.paper.label,
              paperTitle: p.basenameWithoutExtension(file.name),
            ),
            images: [AiImage(bytes: bytes, mimeType: inspection.format.mime)],
            jsonMode: true,
            thinking: settings.thinking,
            webSearch: settings.searchEnabled,
            maxTokens: 8192,
            purpose: 'paper_ocr',
          ),
        );
        final json = tryParseJsonObject(resp.text);
        if (json == null) {
          warnings.add('${file.name}：模型未返回可解析的题目结构');
          continue;
        }
        title = title.isEmpty ? '${json['title'] ?? ''}' : title;
        subject = subject.isEmpty ? '${json['subject'] ?? ''}' : subject;
        grade = grade.isEmpty ? '${json['grade'] ?? ''}' : grade;
        questions.addAll(_parseQuestions(json));
        if (json['pageIssues'] is List) {
          warnings.addAll((json['pageIssues'] as List).map((e) => '${file.name}：$e'));
        }
      } else {
        if (!inspection.hasText) {
          warnings.add('${file.name}：${inspection.warning}（扫描版 PDF 请导出为图片后上传）');
          continue;
        }
        final resp = await aiClient.complete(
          model,
          AiRequest(
            systemPrompt: prompts.ocrSystem(searchEnabled: settings.searchEnabled),
            userPrompt:
                '文件类型：${inspection.format.name}\n文件名称：${file.name}\n以下是文件抽取的文本，请解析为结构化试卷：\n\n${inspection.textSample}',
            jsonMode: true,
            thinking: settings.thinking,
            webSearch: settings.searchEnabled,
            maxTokens: 8192,
            purpose: 'paper_text_parse',
          ),
        );
        final json = tryParseJsonObject(resp.text);
        if (json == null) {
          warnings.add('${file.name}：文本解析失败（模型未返回 JSON）');
          continue;
        }
        title = title.isEmpty ? '${json['title'] ?? p.basenameWithoutExtension(file.name)}' : title;
        subject = subject.isEmpty ? '${json['subject'] ?? ''}' : subject;
        grade = grade.isEmpty ? '${json['grade'] ?? ''}' : grade;
        questions.addAll(_parseQuestions(json));
      }
    }

    // 题号去重：相同题号视为同一题的补充信息，保留第一个非空字段。
    final merged = <String, Question>{};
    for (final q in questions) {
      final existing = merged[q.number];
      if (existing == null) {
        merged[q.number] = q;
      } else {
        merged[q.number] = existing.copyWith(
          stem: existing.stem.isEmpty ? q.stem : existing.stem,
          standardAnswer: existing.standardAnswer.isEmpty ? q.standardAnswer : existing.standardAnswer,
          rubric: existing.rubric.isEmpty ? q.rubric : existing.rubric,
          maxScore: existing.maxScore == 0 ? q.maxScore : existing.maxScore,
        );
      }
    }

    return PaperDraft(
      title: title.isEmpty ? '未命名试卷' : title,
      subject: subject,
      grade: grade,
      questions: merged.values.toList(),
      warnings: warnings,
    );
  }

  List<Question> _parseQuestions(Map<String, dynamic> json) {
    final list = json['questions'];
    if (list is! List) return const [];
    final out = <Question>[];
    for (var i = 0; i < list.length; i++) {
      final item = list[i];
      if (item is! Map) continue;
      final number = '${item['number'] ?? '${i + 1}'}';
      final rubric = <RubricPoint>[];
      final rawRubric = item['rubric'];
      if (rawRubric is List) {
        for (var j = 0; j < rawRubric.length; j++) {
          final r = rawRubric[j];
          if (r is! Map) continue;
          rubric.add(RubricPoint(
            id: '${r['id'] ?? 'p${j + 1}'}',
            title: '${r['title'] ?? ''}',
            score: (r['score'] as num?)?.toDouble() ?? 0,
            keywords: ((r['keywords'] as List?) ?? const []).map((e) => '$e').toList(),
            necessary: r['necessary'] as bool? ?? false,
          ));
        }
      }
      out.add(Question(
        id: 'q-${number.replaceAll(RegExp(r'[^0-9A-Za-z]'), '_')}',
        number: number,
        section: '${item['section'] ?? ''}',
        subIndex: (item['subIndex'] as num?)?.toInt() ?? 0,
        stem: '${item['stem'] ?? ''}',
        maxScore: (item['maxScore'] as num?)?.toDouble() ?? 0,
        type: QuestionType.fromName(item['type'] as String?),
        standardAnswer: '${item['standardAnswer'] ?? ''}',
        rubric: rubric,
        knowledgePoints: ((item['knowledgePoints'] as List?) ?? const []).map((e) => '$e').toList(),
        needsConfirmation: item['needsConfirmation'] as bool? ?? false,
      ));
    }
    return out;
  }
}

class PaperDraft {
  const PaperDraft({
    required this.title,
    required this.subject,
    required this.grade,
    required this.questions,
    required this.warnings,
  });

  final String title;
  final String subject;
  final String grade;
  final List<Question> questions;
  final List<String> warnings;

  Paper toPaper() => Paper(
        id: 'paper-${DateTime.now().microsecondsSinceEpoch}',
        title: title,
        subject: subject,
        grade: grade,
        questions: questions,
        createdAt: DateTime.now(),
      );
}

/// 把答题卡图片按文件名前缀分组（同一学生的多页）并生成临时学生记录。
List<StudentInput> buildStudentInputs(List<String> imagePaths) {
  final groups = <String, List<String>>{};
  for (final path in imagePaths) {
    final base = p.basenameWithoutExtension(path);
    final match = RegExp(r'^(.+?)[-_ ]?\d+$').firstMatch(base);
    final key = match?.group(1) ?? base;
    groups.putIfAbsent(key, () => []).add(path);
  }
  final inputs = <StudentInput>[];
  var index = 0;
  groups.forEach((name, paths) {
    index++;
    inputs.add(StudentInput(
      student: Student(
        id: 'tmp-${DateTime.now().microsecondsSinceEpoch}-$index',
        tempCode: '临时-$index',
        name: '',
        identityConfirmed: false,
      ),
      pages: paths
          .map((path) => AiImage(
                bytes: File(path).readAsBytesSync(),
                mimeType: p.extension(path).toLowerCase() == '.png' ? 'image/png' : 'image/jpeg',
              ))
          .toList(),
    ));
  });
  return inputs;
}

/// Android 进度通知（符合系统通知规范；任务是否继续取决于系统是否回收进程，
/// 详见“已知问题”）。
class ProgressNotifier {
  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  Future<void> init() async {
    if (_ready) return;
    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    const windows = WindowsInitializationSettings(
      appName: '智阅',
      appUserModelId: 'com.zhique.grader',
      guid: 'd6b1c1f8-6f2c-4b5e-8a7a-1d3d5c3f0a11',
    );
    try {
      await _plugin.initialize(const InitializationSettings(android: android, windows: windows));
      _ready = true;
    } catch (_) {
      _ready = false;
    }
  }

  Future<void> update({required String title, required String body, int progress = 0}) async {
    if (!_ready) return;
    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        'zhique_grading',
        '阅卷进度',
        channelDescription: '显示智阅阅卷任务进度',
        importance: Importance.low,
        priority: Priority.low,
        showProgress: true,
        maxProgress: 100,
        progress: progress,
        ongoing: true,
        onlyAlertOnce: true,
      ),
    );
    try {
      await _plugin.show(1, title, body, details);
    } catch (_) {
      // 通知权限被拒绝时静默降级，不影响阅卷。
    }
  }

  Future<void> done({required String body}) async {
    if (!_ready) return;
    try {
      await _plugin.cancel(1);
      await _plugin.show(
        2,
        '智阅阅卷完成',
        body,
        const NotificationDetails(
          android: AndroidNotificationDetails('zhique_done', '阅卷结果', importance: Importance.defaultImportance),
        ),
      );
    } catch (_) {}
  }
}

/// 导出服务：生成真实 XLSX 字节，并写入用户选择的位置。
class ExportService {
  const ExportService();

  Uint8List buildBytes({
    required Paper paper,
    required TaskStatistics statistics,
    required ExportConfig config,
    required String taskName,
  }) {
    final workbook = const ExportBuilder().buildWorkbook(
      paper: paper,
      statistics: statistics,
      config: config,
      taskName: taskName,
    );
    return XlsxWriter().build(workbook);
  }

  Future<String?> saveToUserLocation({
    required Uint8List bytes,
    required String suggestedName,
    String? preferredDir,
  }) async {
    final name = suggestedName.toLowerCase().endsWith('.xlsx') ? suggestedName : '$suggestedName.xlsx';
    if (Platform.isAndroid) {
      final output = await FilePicker.platform.saveFile(
        dialogTitle: '保存成绩表',
        fileName: name,
        type: FileType.custom,
        allowedExtensions: ['xlsx'],
        bytes: bytes,
      );
      return output;
    }
    final dir = preferredDir?.isNotEmpty == true
        ? preferredDir!
        : await FilePicker.platform.getDirectoryPath(dialogTitle: '选择导出目录');
    if (dir == null) return null;
    final file = File(p.join(dir, name));
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }
}
