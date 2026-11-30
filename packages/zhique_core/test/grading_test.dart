import 'package:test/test.dart';
import 'package:zhique_core/zhique_core.dart';

Question _history() => const Question(
      id: 'q1',
      number: '1',
      section: '一、材料分析题',
      stem: '简述辛亥革命的历史意义。',
      maxScore: 6,
      type: QuestionType.subjective,
      standardAnswer: '辛亥革命推翻了清王朝的统治，结束了君主立宪/君主专制制度，推动了民主共和观念的传播。',
      rubric: [
        RubricPoint(id: 'p1', title: '推翻清王朝统治', score: 2, keywords: ['推翻', '清王朝', '清朝']),
        RubricPoint(id: 'p2', title: '结束君主专制制度', score: 2, keywords: ['君主专制', '专制制度']),
        RubricPoint(id: 'p3', title: '推动民主共和观念传播', score: 2, keywords: ['民主共和', '传播']),
      ],
    );

Question _math() => const Question(
      id: 'q2',
      number: '12',
      stem: '解方程 2x - 4 = 0。',
      maxScore: 4,
      type: QuestionType.subjective,
      standardAnswer: 'x = 2',
      rubric: [
        RubricPoint(id: 'm1', title: '移项正确', score: 3, keywords: ['2x=4', '移项']),
        RubricPoint(id: 'm2', title: '结果正确', score: 1, keywords: ['x=2'], necessary: true),
      ],
    );

ModelProposal _proposal(Map<String, HitLevel> levels, {String rationale = '依据学生作答内容判定，符合评分点要求。', double confidence = 0.9, List<Deduction> deductions = const []}) =>
    ModelProposal(
      points: levels.entries.map((e) => PointAssessment(pointId: e.key, level: e.value, evidence: '学生原文')).toList(),
      deductions: deductions,
      rationale: rationale,
      confidence: confidence,
    );

OcrAnswer _ans(String text, {double confidence = 0.95, bool needs = false, bool blank = false}) =>
    OcrAnswer(questionId: 'q1', text: text, confidence: confidence, needsConfirmation: needs, blank: blank);

void main() {
  group('答案规范化', () {
    final n = AnswerNormalizer();

    test('同义表达判定为等价（辛亥革命例子）', () {
      expect(
        n.isEquivalent('辛亥革命推翻了清王朝的统治。', '辛亥革命结束了清朝的统治。'),
        isTrue,
      );
    });

    test('全角/半角、标点、空格不影响判定', () {
      expect(n.isEquivalent('X＝２', 'x=2'), isTrue);
    });

    test('分数与小数等价', () {
      expect(n.isEquivalent('0.5', '1/2'), isTrue);
      expect(n.isEquivalent('50%', '0.5'), isTrue);
    });

    test('不同数值不等价', () {
      expect(n.isEquivalent('x=3', 'x=2'), isFalse);
    });

    test('选择题字母集合比较（顺序无关）', () {
      expect(n.choiceEquivalent('CA', 'A,C'), isTrue);
      expect(n.choiceEquivalent('AB', 'A'), isFalse);
    });

    test('单位识别（漏单位可被发现）', () {
      expect(n.units('9.8m/s2'), contains('m/s2'));
      expect(n.units('25'), isEmpty);
    });
  });

  group('评分细则引擎', () {
    final engine = GradingEngine();

    test('三个评分点全命中 = 满分', () {
      final r = engine.gradeSubjective(
        question: _history(),
        answer: _ans('推翻了清王朝，结束君主专制制度，民主共和观念传播'),
        proposal: _proposal({'p1': HitLevel.full, 'p2': HitLevel.full, 'p3': HitLevel.full}),
      );
      expect(r.score, 6);
      expect(r.status, ScoreStatus.aiScored);
      expect(r.rationale, contains('合计：6 / 6'));
    });

    test('只命中两个评分点 = 4 分（部分得分）', () {
      final r = engine.gradeSubjective(
        question: _history(),
        answer: _ans('推翻了清王朝，结束了君主专制制度'),
        proposal: _proposal({'p1': HitLevel.full, 'p2': HitLevel.full, 'p3': HitLevel.none}),
      );
      expect(r.score, 4);
      expect(r.pointHits.length, 3);
    });

    test('模型虚构评分点被忽略', () {
      final r = engine.gradeSubjective(
        question: _history(),
        answer: _ans('推翻了清王朝'),
        proposal: _proposal({'p1': HitLevel.full, 'fake': HitLevel.full}),
      );
      expect(r.score, 2);
      expect(r.pointHits.map((e) => e.pointId), isNot(contains('fake')));
    });

    test('必要条件未满足时按上限封顶', () {
      final r = engine.gradeSubjective(
        question: _math(),
        answer: _ans('2x=4，所以 x=3'),
        proposal: _proposal({'m1': HitLevel.full, 'm2': HitLevel.none}),
      );
      // 移项得 3 分，但必要点 m2 未满足 → 封顶 60% × 4 = 2.4 → 取 0.5 步长 → 2.5
      expect(r.score, 2.5);
      expect(r.cappedByNecessary, isTrue);
      expect(r.reviewReasons, contains(ReviewReason.weakEvidence));
    });

    test('错误知识点扣分且不出现负分', () {
      final r = engine.gradeSubjective(
        question: _history(),
        answer: _ans('推翻了清王朝，但错误地认为辛亥革命建立了君主立宪'),
        proposal: _proposal(
          {'p1': HitLevel.full, 'p2': HitLevel.none, 'p3': HitLevel.none},
          deductions: const [Deduction(points: 1, reason: '史实错误：辛亥革命并未建立君主立宪')],
        ),
      );
      expect(r.score, 1);
      expect(r.penaltyApplied, 1);
    });

    test('扣分有上限（不超过满分的 30%）', () {
      final r = engine.gradeSubjective(
        question: _history(),
        answer: _ans('内容错误较多'),
        proposal: _proposal(
          {'p1': HitLevel.full, 'p2': HitLevel.full, 'p3': HitLevel.full},
          deductions: const [Deduction(points: 5, reason: '多处错误')],
        ),
      );
      expect(r.penaltyApplied, closeTo(1.8, 1e-9));
      expect(r.score, 4.0);
    });

    test('缺少评分细则：只给建议分并强制复核，不冒充正式标准', () {
      final q = Question(
        id: 'q9',
        number: '9',
        stem: '简述光合作用的意义。',
        maxScore: 5,
        type: QuestionType.subjective,
        standardAnswer: '将光能转化为化学能，制造有机物并释放氧气。',
      );
      final r = engine.gradeSubjective(
        question: q,
        answer: _ans('把光能变成化学能，制造有机物，放出氧气'),
        proposal: _proposal(const {}, rationale: '答案基本正确，建议给满分。'),
      );
      expect(r.status, ScoreStatus.needsReview);
      expect(r.reviewReasons, contains(ReviewReason.rubricGap));
      expect(r.aiHintScore, isNotNull);
      expect(r.rationale, contains('缺少教师评分细则'));
    });

    test('空白答案：0 分且无需复核', () {
      final r = engine.gradeSubjective(
        question: _history(),
        answer: _ans('', blank: true),
        proposal: _proposal(const {}),
      );
      expect(r.score, 0);
      expect(r.reviewReasons, isEmpty);
    });

    test('客观题本地判分：选项顺序不同仍得满分', () {
      final q = const Question(
        id: 'q3',
        number: '3',
        stem: '以下属于辛亥革命成果的是（ ）',
        maxScore: 2,
        type: QuestionType.objective,
        standardAnswer: 'A,C',
      );
      final r = engine.gradeObjective(
        question: q,
        answer: const OcrAnswer(questionId: 'q3', text: 'C A'),
      );
      expect(r.score, 2);

      final wrong = engine.gradeObjective(
        question: q,
        answer: const OcrAnswer(questionId: 'q3', text: 'A,B'),
      );
      expect(wrong.score, 0);
    });
  });

  group('答案比对与复核判定', () {
    final comparator = AnswerComparator();

    test('等价表达判为 equivalent 而非冲突', () {
      final cmp = comparator.compare(
        question: _history(),
        aiSolve: const SolveResult(questionId: 'q1', answer: '辛亥革命推翻了清王朝，结束君主专制制度，传播民主共和观念'),
        teacherAnswer: '辛亥革命推翻了清王朝的统治，结束了君主专制制度，推动了民主共和观念的传播。',
      );
      expect(cmp.relation, anyOf(AnswerRelation.identical, AnswerRelation.equivalent));
      expect(cmp.requiresTeacherConfirm, isFalse);
    });

    test('数值冲突时标记冲突并要求教师确认', () {
      final cmp = comparator.compare(
        question: _math(),
        aiSolve: const SolveResult(questionId: 'q2', answer: 'x = -2'),
        teacherAnswer: 'x = 2',
      );
      expect(cmp.relation, AnswerRelation.conflict);
      expect(cmp.requiresTeacherConfirm, isTrue);
      expect(cmp.note, contains('未自动覆盖'));
    });

    test('OCR 置信度过低 → ocrUncertain + handwritingUnclear', () {
      final engine = GradingEngine();
      final r = engine.gradeSubjective(
        question: _history(),
        answer: _ans('推翻了清王朝统治', confidence: 0.4, needs: true),
        proposal: _proposal({'p1': HitLevel.full, 'p2': HitLevel.none, 'p3': HitLevel.none}),
      );
      expect(r.reviewReasons, containsAll([ReviewReason.ocrUncertain, ReviewReason.handwritingUnclear]));
      expect(r.status, ScoreStatus.needsReview);
    });

    test('多模型评分不一致 → modelDisagreement', () {
      final engine = GradingEngine();
      final r = engine.gradeSubjective(
        question: _history(),
        answer: _ans('推翻了清王朝，结束君主专制制度，民主共和观念传播'),
        proposal: _proposal({'p1': HitLevel.full, 'p2': HitLevel.full, 'p3': HitLevel.full}),
        secondModelScore: 2,
      );
      expect(r.reviewReasons, contains(ReviewReason.modelDisagreement));
    });

    test('不同解法进入人工复核', () {
      final engine = GradingEngine();
      final cmp = AnswerComparison(
        questionId: 'q2',
        relation: AnswerRelation.alternativeMethod,
        requiresTeacherConfirm: true,
        note: '使用了另一种等价解法',
      );
      final r = engine.gradeSubjective(
        question: _math(),
        answer: _ans('2x=4 → x=2'),
        proposal: _proposal({'m1': HitLevel.full, 'm2': HitLevel.full}),
        comparison: cmp,
      );
      expect(r.reviewReasons, contains(ReviewReason.alternativeMethod));
    });

    test('教师改分必须填写原因并留痕', () {
      final engine = GradingEngine();
      final current = ScoreResult(
        questionId: 'q1',
        score: 4,
        maxScore: 6,
        status: ScoreStatus.aiScored,
        updatedAt: DateTime.now(),
      );
      expect(
        () => engine.applyTeacherOverride(
          question: _history(),
          current: current,
          studentId: 's1',
          newScore: 5,
          reason: '  ',
          reviewer: '张老师',
        ),
        throwsArgumentError,
      );

      final out = engine.applyTeacherOverride(
        question: _history(),
        current: current,
        studentId: 's1',
        newScore: 5,
        reason: '学生补充了第三个知识点的等价表述',
        reviewer: '张老师',
      );
      expect(out.score.score, 5);
      expect(out.score.status, ScoreStatus.manuallyAdjusted);
      expect(out.record.originalScore, 4);
      expect(out.record.newScore, 5);
      expect(out.record.reason, contains('等价表述'));
    });
  });
}
