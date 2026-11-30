import 'dart:math';

import '../models/paper.dart';
import '../models/student.dart';

/// 单个学生的成绩统计。
class StudentStat {
  const StudentStat({
    required this.student,
    required this.total,
    required this.fullScore,
    required this.questionScores,
    required this.reviewCount,
    required this.confirmed,
    this.rank,
  });

  final Student student;
  final double total;
  final double fullScore;
  final Map<String, double> questionScores;
  final int reviewCount;
  final bool confirmed;
  final int? rank;

  double get rate => fullScore <= 0 ? 0 : total / fullScore;

  int get wrongCount => questionScores.entries.where((e) => e.value <= 0).length;

  int get fullCount =>
      questionScores.entries.where((e) => e.key.isNotEmpty && e.value > 0).length;

  StudentStat copyWith({int? rank, double? total}) => StudentStat(
        student: student,
        total: total ?? this.total,
        fullScore: fullScore,
        questionScores: questionScores,
        reviewCount: reviewCount,
        confirmed: confirmed,
        rank: rank ?? this.rank,
      );
}

class DistributionBucket {
  const DistributionBucket({
    required this.label,
    required this.minRate,
    required this.maxRate,
    required this.count,
  });

  final String label;
  final double minRate;
  final double maxRate;
  final int count;

  /// 生成简单文本条形图（用于报告/预览，不造假数据）。
  String bar(int maxCount) {
    if (maxCount <= 0) return '';
    final n = ((count / maxCount) * 20).round();
    return '█' * n;
  }
}

/// 任务成绩统计。排名只在教师提供完整有效班级数据后生成。
class TaskStatistics {
  const TaskStatistics({
    required this.students,
    required this.fullScore,
    required this.average,
    required this.highest,
    required this.lowest,
    required this.distribution,
    required this.rankingAvailable,
    required this.rankingNote,
    required this.reviewPending,
    required this.confirmedCount,
    this.byClass = const {},
  });

  final List<StudentStat> students;
  final double fullScore;
  final double average;
  final double highest;
  final double lowest;
  final List<DistributionBucket> distribution;
  final bool rankingAvailable;
  final String rankingNote;
  final int reviewPending;
  final int confirmedCount;
  final Map<String, List<StudentStat>> byClass;

  int get count => students.length;

  double get averageRate => fullScore <= 0 ? 0 : average / fullScore;

  double get passRate {
    if (students.isEmpty) return 0;
    final passed = students.where((s) => s.rate >= 0.6).length;
    return passed / students.length;
  }

  List<StudentStat> get ranked =>
      students.where((s) => s.rank != null).toList()..sort((a, b) => a.rank!.compareTo(b.rank!));

  StudentStat? statOf(String studentId) {
    for (final s in students) {
      if (s.student.id == studentId) return s;
    }
    return null;
  }

  /// 计算统计。默认要求全部学生成绩已确认且班级信息完整才生成排名。
  factory TaskStatistics.compute({
    required Paper paper,
    required List<StudentResult> results,
    bool requireConfirmedForRanking = true,
    bool requireStudentNoForRanking = true,
  }) {
    final fullScore = paper.effectiveFullScore;
    final stats = <StudentStat>[];
    for (final r in results) {
      final perQuestion = <String, double>{};
      for (final q in paper.questions) {
        final s = r.scores[q.id];
        perQuestion[q.id] = s?.score ?? 0;
      }
      stats.add(StudentStat(
        student: r.student,
        total: r.totalScore,
        fullScore: fullScore,
        questionScores: perQuestion,
        reviewCount: r.reviewCount,
        confirmed: r.confirmed,
      ));
    }

    final totals = stats.map((s) => s.total).toList();
    final average = totals.isEmpty ? 0.0 : totals.reduce((a, b) => a + b) / totals.length;
    final highest = totals.isEmpty ? 0.0 : totals.reduce(max);
    final lowest = totals.isEmpty ? 0.0 : totals.reduce(min);

    final classes = <String, List<StudentStat>>{};
    for (final s in stats) {
      final key = s.student.className.trim().isEmpty ? '未填写班级' : s.student.className.trim();
      classes.putIfAbsent(key, () => []).add(s);
    }

    // 排名条件：成绩已确认、身份已确认、学号/姓名完整、班级一致。
    final unconfirmed = stats.where((s) => !s.confirmed).length;
    final noIdentity = stats.where((s) => s.student.isTemporary).length;
    final noStudentNo = stats.where((s) => s.student.studentNo.trim().isEmpty).length;
    final classKeys = classes.keys.where((k) => k != '未填写班级').toSet();

    final reasons = <String>[];
    if (stats.isEmpty) reasons.add('没有学生数据');
    if (requireConfirmedForRanking && unconfirmed > 0) reasons.add('$unconfirmed 名学生成绩尚未由教师确认');
    if (noIdentity > 0) reasons.add('$noIdentity 名学生身份未确认（临时编号）');
    if (requireStudentNoForRanking && noStudentNo > 0) reasons.add('$noStudentNo 名学生缺少学号');
    if (classKeys.length > 1) reasons.add('数据包含多个班级（${classKeys.join('、')}），未生成跨班排名');

    final available = reasons.isEmpty;
    if (available) {
      final sorted = List<StudentStat>.from(stats)..sort((a, b) => b.total.compareTo(a.total));
      var lastRank = 0;
      for (var i = 0; i < sorted.length; i++) {
        final s = sorted[i];
        final rank = (i > 0 && (s.total - sorted[i - 1].total).abs() < 1e-9) ? lastRank : i + 1;
        lastRank = rank;
        final idx = stats.indexWhere((e) => e.student.id == s.student.id);
        if (idx >= 0) stats[idx] = stats[idx].copyWith(rank: rank);
      }
    }

    final distribution = <DistributionBucket>[
      _bucket('90%~100%', 0.9, 1.0001, stats, fullScore),
      _bucket('80%~89%', 0.8, 0.9, stats, fullScore),
      _bucket('70%~79%', 0.7, 0.8, stats, fullScore),
      _bucket('60%~69%', 0.6, 0.7, stats, fullScore),
      _bucket('60% 以下', 0, 0.6, stats, fullScore),
    ];

    return TaskStatistics(
      students: stats,
      fullScore: fullScore,
      average: average,
      highest: highest,
      lowest: lowest,
      distribution: distribution,
      rankingAvailable: available,
      rankingNote: available ? '排名已生成（依据总分，同分同名次）' : '未生成排名：${reasons.join('；')}',
      reviewPending: stats.fold(0, (s, e) => s + e.reviewCount),
      confirmedCount: stats.where((s) => s.confirmed).length,
      byClass: classes,
    );
  }

  static DistributionBucket _bucket(
    String label,
    double minRate,
    double maxRate,
    List<StudentStat> stats,
    double fullScore,
  ) {
    final count = stats.where((s) {
      final rate = fullScore <= 0 ? 0.0 : s.total / fullScore;
      return rate >= minRate && rate < maxRate;
    }).length;
    return DistributionBucket(label: label, minRate: minRate, maxRate: maxRate, count: count);
  }
}
