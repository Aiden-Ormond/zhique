import 'dart:math';

/// 一个已完成工作单元的真实耗时样本。
class WorkSample {
  const WorkSample({
    required this.stage,
    required this.seconds,
    required this.units,
    required this.at,
    this.studentId,
    this.questionCount = 0,
    this.retries = 0,
  });

  final String stage;
  final double seconds;
  final int units;
  final DateTime at;
  final String? studentId;
  final int questionCount;
  final int retries;

  double get secondsPerUnit => units <= 0 ? seconds : seconds / units;
}

/// 剩余工作量（按阶段拆分：卡片 OCR 数 + 待评分题目数）。
class RemainingWork {
  const RemainingWork({
    this.cards = 0,
    this.questions = 0,
    this.reviewQuestions = 0,
    this.retryQuestions = 0,
  });

  final int cards;
  final int questions;
  final int reviewQuestions;
  final int retryQuestions;

  int get totalUnits => cards + questions + reviewQuestions + retryQuestions;

  bool get isEmpty => totalUnits == 0;
}

/// 剩余时间估算结果（可审查，不伪装成精确倒计时）。
class EtaEstimate {
  const EtaEstimate({
    required this.insufficient,
    this.remainingLow,
    this.remainingHigh,
    this.remainingMedian,
    this.etaTime,
    this.speedPerMinute = 0,
    this.lastAverageSeconds = 0,
    this.spreadRatio = 0,
    this.note = '',
  });

  /// 样本不足（界面显示“正在估算剩余时间……”）。
  final bool insufficient;
  final Duration? remainingLow;
  final Duration? remainingHigh;
  final Duration? remainingMedian;
  final DateTime? etaTime;

  /// 处理速度：每分钟完成的工作单元数。
  final double speedPerMinute;
  final double lastAverageSeconds;

  /// 波动系数（变异系数），>0.35 时展示区间。
  final double spreadRatio;
  final String note;

  bool get showRange =>
      remainingLow != null && remainingHigh != null && (remainingHigh! - remainingLow!).inSeconds >= 60;

  String describe() {
    if (insufficient || remainingMedian == null) return '正在估算剩余时间……';
    if (showRange) {
      return '预计还需 ${_fmt(remainingLow!)}～${_fmt(remainingHigh!)}';
    }
    return '预计剩余 ${_fmt(remainingMedian!)}';
  }

  static String _fmt(Duration d) {
    if (d.inSeconds < 60) return '不足 1 分钟';
    final m = d.inMinutes;
    if (m < 60) return '约 $m 分钟';
    final h = m ~/ 60;
    final mm = m % 60;
    return mm == 0 ? '约 $h 小时' : '约 $h 小时 $mm 分钟';
  }

  Map<String, dynamic> toJson() => {
        'insufficient': insufficient,
        'remainingLowSeconds': remainingLow?.inSeconds,
        'remainingHighSeconds': remainingHigh?.inSeconds,
        'remainingMedianSeconds': remainingMedian?.inSeconds,
        'etaTime': etaTime?.toIso8601String(),
        'speedPerMinute': speedPerMinute,
        'lastAverageSeconds': lastAverageSeconds,
        'spreadRatio': spreadRatio,
        'note': note,
      };
}

/// 剩余时间估算器。
///
/// 依据真实完成样本（按阶段：识别 / 解题 / 评分 / 复核），使用加权滑动平均
/// 估算剩余工作耗时；样本不足给“估算中”，波动大给区间，绝不给出虚假精确值。
class EtaEstimator {
  EtaEstimator({
    this.decay = 0.72,
    this.minSamples = 3,
    this.workingUnitsPerCard = 1,
    this.workingUnitsPerQuestion = 1,
  });

  /// 指数衰减权重：越新的样本权重越高。
  final double decay;

  /// 少于此样本数视为不足。
  final int minSamples;

  final int workingUnitsPerCard;
  final int workingUnitsPerQuestion;

  final Map<String, List<WorkSample>> _samples = {};

  static const String stageCard = 'card';
  static const String stageQuestion = 'question';
  static const String stageReview = 'review';

  void record(WorkSample sample) {
    final list = _samples.putIfAbsent(sample.stage, () => <WorkSample>[]);
    list.add(sample);
    // 保留最近 200 条，避免无限增长。
    if (list.length > 200) list.removeRange(0, list.length - 200);
  }

  void recordCard({required double seconds, String? studentId, int retries = 0, DateTime? at}) {
    record(WorkSample(
      stage: stageCard,
      seconds: seconds,
      units: workingUnitsPerCard,
      at: at ?? DateTime.now(),
      studentId: studentId,
      retries: retries,
    ));
  }

  void recordQuestions({
    required double seconds,
    required int questions,
    String? studentId,
    int retries = 0,
    DateTime? at,
  }) {
    record(WorkSample(
      stage: stageQuestion,
      seconds: seconds,
      units: questions * workingUnitsPerQuestion,
      at: at ?? DateTime.now(),
      studentId: studentId,
      questionCount: questions,
      retries: retries,
    ));
  }

  void recordReview({required double seconds, int questions = 1, DateTime? at}) {
    record(WorkSample(
      stage: stageReview,
      seconds: seconds,
      units: max(1, questions),
      at: at ?? DateTime.now(),
      questionCount: questions,
    ));
  }

  List<WorkSample> samplesOf(String stage) => List.unmodifiable(_samples[stage] ?? const []);

  /// 加权平均：单单元耗时 / 样本数 / 变异系数。
  StageStats stats(String stage) {
    final list = _samples[stage] ?? const <WorkSample>[];
    if (list.isEmpty) return const StageStats(count: 0, meanSecondsPerUnit: 0, cv: 0);
    var weight = 1.0;
    var sumW = 0.0;
    var sumWV = 0.0;
    final values = <double>[];
    for (var i = list.length - 1; i >= 0; i--) {
      final v = list[i].secondsPerUnit;
      values.add(v);
      sumW += weight;
      sumWV += weight * v;
      weight *= decay;
    }
    final mean = sumWV / sumW;
    final rawMean = values.reduce((a, b) => a + b) / values.length;
    final variance =
        values.map((v) => pow(v - rawMean, 2).toDouble()).reduce((a, b) => a + b) / values.length;
    final std = sqrt(variance);
    final cv = rawMean <= 0 ? 0.0 : std / rawMean;
    return StageStats(count: list.length, meanSecondsPerUnit: mean, cv: cv);
  }

  /// 估算剩余时间。
  ///
  /// [now] 用于给出预计完成时刻；[elapsed] 用于速度与说明。
  EtaEstimate estimate({
    required RemainingWork remaining,
    required Duration elapsed,
    DateTime? now,
  }) {
    final card = stats(stageCard);
    final question = stats(stageQuestion);
    final review = stats(stageReview);
    final current = now ?? DateTime.now();

    if (remaining.isEmpty) {
      return EtaEstimate(
        insufficient: false,
        remainingLow: Duration.zero,
        remainingHigh: Duration.zero,
        remainingMedian: Duration.zero,
        etaTime: current,
        speedPerMinute: 0,
        note: '没有剩余工作量',
      );
    }

    final cardKnown = card.count >= minSamples || (remaining.cards == 0);
    final questionKnown = question.count >= minSamples || (remaining.questions == 0);

    if (!cardKnown || !questionKnown) {
      // 样本不足：用已有少量样本做粗略值，但标记为“估算中”。
      final roughSeconds = remaining.cards * (card.meanSecondsPerUnit == 0 ? 6 : card.meanSecondsPerUnit) +
          remaining.questions *
              (question.meanSecondsPerUnit == 0 ? 4 : question.meanSecondsPerUnit) +
          remaining.reviewQuestions * (review.meanSecondsPerUnit == 0 ? 8 : review.meanSecondsPerUnit);
      final rough = Duration(seconds: roughSeconds.round());
      return EtaEstimate(
        insufficient: true,
        remainingLow: rough,
        remainingHigh: rough,
        remainingMedian: rough,
        etaTime: current.add(rough),
        lastAverageSeconds: question.meanSecondsPerUnit,
        note: '已完成样本不足（识别 ${card.count} 个 / 评分 ${question.count} 个），正在估算剩余时间……',
      );
    }

    final seconds = remaining.cards * card.meanSecondsPerUnit +
        remaining.questions * question.meanSecondsPerUnit +
        remaining.reviewQuestions * (review.meanSecondsPerUnit == 0
            ? question.meanSecondsPerUnit
            : review.meanSecondsPerUnit) +
        remaining.retryQuestions * (question.meanSecondsPerUnit * 0.6);

    // 波动系数取各阶段加权最大者，决定是否给出区间。
    final spread = [
      if (remaining.cards > 0) card.cv,
      if (remaining.questions > 0) question.cv,
      if (remaining.reviewQuestions > 0) review.cv,
    ].fold<double>(0, max);

    final median = Duration(seconds: seconds.round());
    final spreadFactor = spread.clamp(0.0, 1.0) * 0.30 + 0.08;
    final low = Duration(seconds: max(1, (seconds * (1 - spreadFactor)).round()));
    final high = Duration(seconds: (seconds * (1 + spreadFactor)).round());

    final totalUnits = remaining.totalUnits;
    final speed = elapsed.inSeconds > 0 ? totalUnits / (elapsed.inSeconds / 60) : 0.0;

    return EtaEstimate(
      insufficient: false,
      remainingLow: low,
      remainingHigh: high,
      remainingMedian: median,
      etaTime: current.add(median),
      speedPerMinute: speed,
      lastAverageSeconds: question.meanSecondsPerUnit,
      spreadRatio: spread,
      note: spread > 0.35
          ? '模型响应波动较大，已给出时间区间'
          : '基于最近 ${max(card.count, question.count)} 个真实样本的加权平均',
    );
  }

  Map<String, dynamic> toJson() => {
        for (final e in _samples.entries)
          e.key: [
            for (final s in e.value)
              {
                'seconds': s.seconds,
                'units': s.units,
                'at': s.at.toIso8601String(),
                'studentId': s.studentId,
                'retries': s.retries,
              }
          ]
      };

  static EtaEstimator fromJson(Map<String, dynamic>? json) {
    final e = EtaEstimator();
    if (json == null) return e;
    json.forEach((stage, value) {
      if (value is! List) return;
      for (final item in value) {
        if (item is! Map) continue;
        final at = DateTime.tryParse('${item['at'] ?? ''}') ?? DateTime.now();
        e.record(WorkSample(
          stage: stage,
          seconds: (item['seconds'] as num?)?.toDouble() ?? 0,
          units: (item['units'] as num?)?.toInt() ?? 1,
          at: at,
          studentId: item['studentId'] as String?,
          retries: (item['retries'] as num?)?.toInt() ?? 0,
        ));
      }
    });
    return e;
  }
}

class StageStats {
  const StageStats({required this.count, required this.meanSecondsPerUnit, required this.cv});
  final int count;
  final double meanSecondsPerUnit;
  final double cv;
}
