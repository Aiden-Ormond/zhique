import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:zhique_core/zhique_core.dart';

/// 本地 SQLite 数据库：任务、学生、试卷、成绩、模型、日志、键值配置、原始文件索引。
///
/// 所有写成绩的操作都使用事务，避免崩溃导致半份成绩落库。
class AppDatabase implements TaskRepository {
  AppDatabase._(this._db, this.rootDir);

  final Database _db;
  final Directory rootDir;

  static Future<AppDatabase> open() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory(p.join(base.path, 'zhique'));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    if (Platform.isWindows) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }
    final db = await openDatabase(
      p.join(dir.path, 'zhique.db'),
      version: 1,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: _createSchema,
    );
    return AppDatabase._(db, dir);
  }

  static Future<void> _createSchema(Database db, int version) async {
    await db.execute('''
      CREATE TABLE papers (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        subject TEXT DEFAULT '',
        grade TEXT DEFAULT '',
        full_score REAL,
        created_at TEXT,
        json TEXT NOT NULL
      )''');
    await db.execute('''
      CREATE TABLE students (
        id TEXT PRIMARY KEY,
        name TEXT DEFAULT '',
        student_no TEXT DEFAULT '',
        class_name TEXT DEFAULT '',
        grade_name TEXT DEFAULT '',
        school TEXT DEFAULT '',
        temp_code TEXT DEFAULT '',
        identity_confirmed INTEGER DEFAULT 1,
        extra TEXT DEFAULT '{}'
      )''');
    await db.execute('''
      CREATE TABLE tasks (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        paper_id TEXT,
        class_name TEXT DEFAULT '',
        subject TEXT DEFAULT '',
        status TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT,
        settings TEXT NOT NULL,
        progress TEXT NOT NULL,
        eta TEXT,
        last_error TEXT DEFAULT ''
      )''');
    await db.execute('''
      CREATE TABLE student_results (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        task_id TEXT NOT NULL,
        student_id TEXT NOT NULL,
        total REAL DEFAULT 0,
        review_count INTEGER DEFAULT 0,
        confirmed INTEGER DEFAULT 0,
        updated_at TEXT,
        json TEXT NOT NULL,
        UNIQUE(task_id, student_id)
      )''');
    await db.execute('CREATE INDEX idx_results_task ON student_results(task_id)');
    await db.execute('''
      CREATE TABLE models (
        id TEXT PRIMARY KEY,
        sort INTEGER DEFAULT 0,
        json TEXT NOT NULL
      )''');
    await db.execute('''
      CREATE TABLE review_records (
        id TEXT PRIMARY KEY,
        task_id TEXT NOT NULL,
        student_id TEXT NOT NULL,
        question_id TEXT NOT NULL,
        original_score REAL,
        new_score REAL,
        reason TEXT,
        reviewer TEXT,
        at TEXT
      )''');
    await db.execute('''
      CREATE TABLE logs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        task_id TEXT,
        student_id TEXT,
        level TEXT DEFAULT 'info',
        message TEXT,
        duration_ms INTEGER DEFAULT 0,
        at TEXT
      )''');
    await db.execute('''
      CREATE TABLE attachments (
        id TEXT PRIMARY KEY,
        task_id TEXT,
        kind TEXT,
        path TEXT,
        mime TEXT,
        pages INTEGER DEFAULT 1,
        created_at TEXT
      )''');
    await db.execute('CREATE TABLE kv (key TEXT PRIMARY KEY, value TEXT)');
  }

  Future<void> close() => _db.close();

  // ------------------------------------------------------------------ 试卷

  Future<void> savePaper(Paper paper) async {
    await _db.insert(
      'papers',
      {
        'id': paper.id,
        'title': paper.title,
        'subject': paper.subject,
        'grade': paper.grade,
        'full_score': paper.fullScore,
        'created_at': (paper.createdAt ?? DateTime.now()).toIso8601String(),
        'json': jsonEncode(paper.toJson()),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<Paper>> loadPapers() async {
    final rows = await _db.query('papers', orderBy: 'created_at DESC');
    return rows.map((r) => Paper.fromJson(jsonDecode(r['json'] as String) as Map<String, dynamic>)).toList();
  }

  Future<Paper?> loadPaper(String id) async {
    final rows = await _db.query('papers', where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) return null;
    return Paper.fromJson(jsonDecode(rows.first['json'] as String) as Map<String, dynamic>);
  }

  Future<void> deletePaper(String id) async => _db.delete('papers', where: 'id = ?', whereArgs: [id]);

  // ------------------------------------------------------------------ 学生

  Future<void> upsertStudent(Student s) async {
    await _db.insert(
      'students',
      {
        'id': s.id,
        'name': s.name,
        'student_no': s.studentNo,
        'class_name': s.className,
        'grade_name': s.gradeName,
        'school': s.school,
        'temp_code': s.tempCode,
        'identity_confirmed': s.identityConfirmed ? 1 : 0,
        'extra': jsonEncode(s.extra),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<Student>> loadStudents() async {
    final rows = await _db.query('students', orderBy: 'class_name, student_no');
    return rows.map((r) {
      final extra = (jsonDecode((r['extra'] as String?) ?? '{}') as Map).cast<String, dynamic>();
      return Student(
        id: r['id'] as String,
        name: (r['name'] as String?) ?? '',
        studentNo: (r['student_no'] as String?) ?? '',
        className: (r['class_name'] as String?) ?? '',
        gradeName: (r['grade_name'] as String?) ?? '',
        school: (r['school'] as String?) ?? '',
        tempCode: (r['temp_code'] as String?) ?? '',
        identityConfirmed: (r['identity_confirmed'] as int? ?? 1) == 1,
        extra: extra.map((k, v) => MapEntry(k, '$v')),
      );
    }).toList();
  }

  // ------------------------------------------------------------------ 任务

  @override
  Future<void> saveTask(GradingTask task) async {
    await _db.insert(
      'tasks',
      {
        'id': task.id,
        'name': task.name,
        'paper_id': task.paperId,
        'class_name': task.className,
        'subject': task.subject,
        'status': task.status.name,
        'created_at': task.createdAt.toIso8601String(),
        'updated_at': DateTime.now().toIso8601String(),
        'settings': jsonEncode(task.settings.toJson()),
        'progress': jsonEncode(task.progress.toJson()),
        'eta': jsonEncode(task.etaJson ?? const {}),
        'last_error': task.lastError,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<GradingTask>> loadTasks() async {
    final rows = await _db.query('tasks', orderBy: 'created_at DESC');
    return rows.map(_taskFromRow).toList();
  }

  Future<GradingTask?> loadTask(String id) async {
    final rows = await _db.query('tasks', where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) return null;
    return _taskFromRow(rows.first);
  }

  GradingTask _taskFromRow(Map<String, Object?> r) {
    final settings = jsonDecode(r['settings'] as String) as Map<String, dynamic>;
    final progress = jsonDecode(r['progress'] as String) as Map<String, dynamic>;
    final etaRaw = r['eta'] as String?;
    Map<String, dynamic>? eta;
    if (etaRaw != null && etaRaw.isNotEmpty) {
      final decoded = jsonDecode(etaRaw);
      if (decoded is Map && decoded.isNotEmpty) eta = decoded.cast<String, dynamic>();
    }
    return GradingTask(
      id: r['id'] as String,
      name: r['name'] as String,
      paperId: (r['paper_id'] as String?) ?? '',
      className: (r['class_name'] as String?) ?? '',
      subject: (r['subject'] as String?) ?? '',
      createdAt: DateTime.tryParse(r['created_at'] as String) ?? DateTime.now(),
      status: TaskStatus.fromName(r['status'] as String?),
      settings: AdvancedSettings.fromJson(settings),
      progress: TaskProgress.fromJson(progress),
      etaJson: eta,
      lastError: (r['last_error'] as String?) ?? '',
      updatedAt: DateTime.tryParse((r['updated_at'] as String?) ?? ''),
    );
  }

  Future<void> deleteTask(String taskId) async {
    await _db.transaction((txn) async {
      await txn.delete('student_results', where: 'task_id = ?', whereArgs: [taskId]);
      await txn.delete('review_records', where: 'task_id = ?', whereArgs: [taskId]);
      await txn.delete('logs', where: 'task_id = ?', whereArgs: [taskId]);
      await txn.delete('attachments', where: 'task_id = ?', whereArgs: [taskId]);
      await txn.delete('tasks', where: 'id = ?', whereArgs: [taskId]);
    });
  }

  // ------------------------------------------------------------- 学生成绩

  @override
  Future<void> saveStudentResult(StudentResult result) async {
    await _db.insert(
      'student_results',
      {
        'task_id': result.taskId,
        'student_id': result.student.id,
        'total': result.totalScore,
        'review_count': result.reviewCount,
        'confirmed': result.confirmed ? 1 : 0,
        'updated_at': (result.updatedAt ?? DateTime.now()).toIso8601String(),
        'json': jsonEncode({
          'student': result.student.toJson(),
          'answers': result.answers.map((k, v) => MapEntry(k, v.toJson())),
          'scores': result.scores.map((k, v) => MapEntry(k, v.toJson())),
          'reviewRecords': result.reviewRecords.map((e) => e.toJson()).toList(),
          'ocrIssues': result.ocrIssues,
          'confirmed': result.confirmed,
          'updatedAt': result.updatedAt?.toIso8601String(),
        }),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<StudentResult?> loadStudentResult(String taskId, String studentId) async {
    final rows = await _db.query(
      'student_results',
      where: 'task_id = ? AND student_id = ?',
      whereArgs: [taskId, studentId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return _resultFromRow(rows.first, taskId);
  }

  Future<List<StudentResult>> loadResults(String taskId) async {
    final rows = await _db.query('student_results', where: 'task_id = ?', whereArgs: [taskId]);
    return rows.map((r) => _resultFromRow(r, taskId)).toList();
  }

  StudentResult _resultFromRow(Map<String, Object?> row, String taskId) {
    final j = jsonDecode(row['json'] as String) as Map<String, dynamic>;
    return StudentResult(
      student: Student.fromJson((j['student'] as Map).cast<String, dynamic>()),
      taskId: taskId,
      answers: ((j['answers'] as Map?) ?? const {}).map((k, v) => MapEntry(
            '$k',
            OcrAnswer.fromJson((v as Map).cast<String, dynamic>()),
          )),
      scores: ((j['scores'] as Map?) ?? const {}).map((k, v) => MapEntry(
            '$k',
            ScoreResult.fromJson((v as Map).cast<String, dynamic>()),
          )),
      reviewRecords: ((j['reviewRecords'] as List?) ?? const [])
          .map((e) => ReviewRecord.fromJson((e as Map).cast<String, dynamic>()))
          .toList(),
      ocrIssues: ((j['ocrIssues'] as List?) ?? const []).map((e) => '$e').toList(),
      confirmed: j['confirmed'] as bool? ?? false,
      updatedAt: DateTime.tryParse('${j['updatedAt'] ?? ''}'),
    );
  }

  /// 保存一次人工复核：成绩 + 留痕在同一个事务里。
  Future<void> saveReview({
    required String taskId,
    required StudentResult result,
    required ReviewRecord record,
  }) async {
    await _db.transaction((txn) async {
      await txn.insert(
        'review_records',
        {
          'id': record.id,
          'task_id': taskId,
          'student_id': record.studentId,
          'question_id': record.questionId,
          'original_score': record.originalScore,
          'new_score': record.newScore,
          'reason': record.reason,
          'reviewer': record.reviewer,
          'at': record.at.toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.insert(
        'student_results',
        {
          'task_id': taskId,
          'student_id': result.student.id,
          'total': result.totalScore,
          'review_count': result.reviewCount,
          'confirmed': result.confirmed ? 1 : 0,
          'updated_at': DateTime.now().toIso8601String(),
          'json': jsonEncode({
            'student': result.student.toJson(),
            'answers': result.answers.map((k, v) => MapEntry(k, v.toJson())),
            'scores': result.scores.map((k, v) => MapEntry(k, v.toJson())),
            'reviewRecords': result.reviewRecords.map((e) => e.toJson()).toList(),
            'ocrIssues': result.ocrIssues,
            'confirmed': result.confirmed,
            'updatedAt': DateTime.now().toIso8601String(),
          }),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  // ------------------------------------------------------------------ 模型

  Future<void> saveModel(AiModelConfig model, {int sort = 0}) async {
    await _db.insert(
      'models',
      {'id': model.id, 'sort': sort, 'json': jsonEncode(model.toJson())},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<AiModelConfig>> loadModels() async {
    final rows = await _db.query('models', orderBy: 'sort');
    return rows
        .map((r) => AiModelConfig.fromJson(jsonDecode(r['json'] as String) as Map<String, dynamic>))
        .toList();
  }

  Future<void> deleteModel(String id) async => _db.delete('models', where: 'id = ?', whereArgs: [id]);

  // ------------------------------------------------------------------ 其他

  @override
  Future<void> appendLog(TaskLogEntry entry) async {
    await _db.insert('logs', {
      'task_id': entry.taskId,
      'student_id': entry.studentId,
      'level': entry.level,
      'message': LogRedactor.redact(entry.message),
      'duration_ms': entry.durationMs,
      'at': entry.at.toIso8601String(),
    });
  }

  Future<List<TaskLogEntry>> loadLogs(String taskId, {int limit = 200}) async {
    final rows = await _db.query('logs',
        where: 'task_id = ?', whereArgs: [taskId], orderBy: 'id DESC', limit: limit);
    return rows
        .map((r) => TaskLogEntry(
              at: DateTime.tryParse('${r['at']}') ?? DateTime.now(),
              taskId: taskId,
              studentId: r['student_id'] as String?,
              level: (r['level'] as String?) ?? 'info',
              message: (r['message'] as String?) ?? '',
              durationMs: (r['duration_ms'] as int?) ?? 0,
            ))
        .toList();
  }

  Future<String?> getValue(String key) async {
    final rows = await _db.query('kv', where: 'key = ?', whereArgs: [key], limit: 1);
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  Future<void> setValue(String key, String value) async {
    await _db.insert('kv', {'key': key, 'value': value}, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> saveAttachment({
    required String id,
    required String taskId,
    required String kind,
    required String path,
    required String mime,
    required int pages,
  }) async {
    await _db.insert('attachments', {
      'id': id,
      'task_id': taskId,
      'kind': kind,
      'path': path,
      'mime': mime,
      'pages': pages,
      'created_at': DateTime.now().toIso8601String(),
    });
  }

  /// 某个任务的答题卡原图路径（按导入顺序）。
  Future<List<String>> answerSheetsOf(String taskId) async {
    final rows = await _db.query(
      'attachments',
      columns: ['path'],
      where: 'task_id = ? AND kind = ?',
      whereArgs: [taskId, DocumentKind.answerSheet.name],
      orderBy: 'created_at',
    );
    return rows.map((r) => (r['path'] as String?) ?? '').where((e) => e.isNotEmpty).toList();
  }

  /// 数据备份：导出为 JSON 文本（用于设置页“数据备份”）。
  Future<String> exportBackup() async {
    final data = <String, dynamic>{
      'version': 1,
      'exportedAt': DateTime.now().toIso8601String(),
      'papers': await _db.query('papers'),
      'students': await _db.query('students'),
      'tasks': await _db.query('tasks'),
      'results': await _db.query('student_results'),
      'reviews': await _db.query('review_records'),
      'models': await _db.query('models'),
      'kv': await _db.query('kv'),
    };
    return jsonEncode(data);
  }

  Future<int> importBackup(String raw) async {
    final data = jsonDecode(raw) as Map<String, dynamic>;
    var count = 0;
    await _db.transaction((txn) async {
      for (final table in ['papers', 'students', 'tasks', 'models', 'kv', 'review_records']) {
        final rows = data[table];
        if (rows is! List) continue;
        for (final row in rows) {
          if (row is! Map) continue;
          await txn.insert(table, row.cast<String, dynamic>(),
              conflictAlgorithm: ConflictAlgorithm.replace);
          count++;
        }
      }
      final results = data['results'];
      if (results is List) {
        for (final row in results) {
          if (row is! Map) continue;
          await txn.insert('student_results', row.cast<String, dynamic>(),
              conflictAlgorithm: ConflictAlgorithm.replace);
          count++;
        }
      }
    });
    return count;
  }

  Future<void> clearCache() async {
    await _db.delete('logs');
  }

  Directory get attachmentsDir {
    final dir = Directory(p.join(rootDir.path, 'attachments'));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }
}
