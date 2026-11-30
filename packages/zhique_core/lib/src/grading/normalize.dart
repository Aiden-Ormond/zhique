import 'dart:math';

/// 答案文本/公式/单位的规范化与等价判定。
///
/// 目的：避免“字符串不同即判错”。语义等价最终由模型判定，本地规则负责
/// 处理确定性的等价情况（全半角、标点、同义术语、数值、分数、单位），
/// 并作为模型判定的交叉校验。
class AnswerNormalizer {
  AnswerNormalizer({Map<String, List<String>>? synonyms}) : _synonyms = synonyms ?? defaultSynonyms;

  final Map<String, List<String>> _synonyms;

  /// 高频学科同义表述（可被教师自定义词典覆盖/扩展）。
  static const Map<String, List<String>> defaultSynonyms = {
    '推翻': ['结束', '终结', '废除', '打倒'],
    '清王朝': ['清朝', '清政府', '满清', '清廷'],
    '君主专制制度': ['君主专制', '专制制度', '封建专制', '封建君主专制'],
    '民主共和观念': ['民主共和', '共和观念', '民主共和思想', '民主共和意识'],
    '传播': ['宣扬', '宣传', '扩散', '深入人心'],
    '因为': ['由于', '因'],
    '所以': ['因此', '故', '因而'],
    '增加': ['增大', '升高', '提高', '上升'],
    '减少': ['减小', '降低', '下降'],
    '证明': ['证毕', '得证'],
    '三角形': ['△'],
    '平行': ['∥'],
    '垂直': ['⊥'],
    '约等于': ['≈'],
  };

  /// 规范化：全角转半角、去空白、统一标点、去“答：”前缀、统一大小写。
  String normalize(String input) {
    if (input.trim().isEmpty) return '';
    var s = input;
    // 全角转半角
    final buf = StringBuffer();
    for (final rune in s.runes) {
      if (rune >= 0xFF01 && rune <= 0xFF5E) {
        buf.writeCharCode(rune - 0xFEE0);
      } else if (rune == 0x3000) {
        buf.write(' ');
      } else {
        buf.writeCharCode(rune);
      }
    }
    s = buf.toString();
    s = s.replaceAll(RegExp(r'^\s*(答|答案|解答|解)\s*[:：]'), '');
    s = s.replaceAll(RegExp(r'[ \t\u00A0]+'), '');
    s = s.replaceAll(RegExp(r'''[，,。;；:：!！?？"“”‘’'（）()\[\]【】《》<>]'''), '');
    // 小数点必须保留（0.5 与 1/2 的数值等价判定依赖它）。
    s = s.replaceAll(RegExp(r'\.(?![0-9])|(?<![0-9])\.'), '');
    s = s.replaceAll(RegExp(r'-{2,}'), '-');
    return s.trim().toLowerCase();
  }

  /// 同义术语统一到规范词后再比较。
  String canonicalize(String input) {
    var s = normalize(input);
    s = s.replaceAll(RegExp(r'[的了地得着]'), '');
    for (final entry in _synonyms.entries) {
      for (final variant in entry.value) {
        final nv = normalize(variant);
        if (nv.isEmpty) continue;
        if (s.contains(nv)) {
          s = s.replaceAll(nv, normalize(entry.key));
        }
      }
    }
    return s;
  }

  bool isBlank(String s) => normalize(s).isEmpty;

  /// 语义等价（规范化 + 同义术语 + 数值/分数等价）。
  bool isEquivalent(String a, String b) {
    if (isBlank(a) || isBlank(b)) return false;
    if (normalize(a) == normalize(b)) return true;
    final ca = canonicalize(a);
    final cb = canonicalize(b);
    if (ca == cb) return true;

    // 否定词只出现在一侧时，不能判为等价（“推翻了” vs “没有推翻”）。
    if (_hasNegation(ca) != _hasNegation(cb)) return false;

    final va = valueOf(a);
    final vb = valueOf(b);
    if (va != null && vb != null) return numbersClose(va, vb);

    // 包含关系与字符二元组重合度：处理“的/了”等虚词差异导致的措辞不同。
    if (ca.length >= 4 && cb.length >= 4 && (ca.contains(cb) || cb.contains(ca))) return true;
    if (bigramSimilarity(ca, cb) >= 0.80) return true;
    return false;
  }

  /// 数值或分数形式的统一取值。
  double? valueOf(String raw) => parseNumberLoose(raw) ?? parseFraction(raw);

  bool _hasNegation(String s) => RegExp(r'不|没有|未|无|非|错误').hasMatch(s);

  /// 字符二元组相似度（0..1）。
  double bigramSimilarity(String a, String b) {
    if (a.isEmpty || b.isEmpty) return 0;
    if (a.length < 2 || b.length < 2) return a == b ? 1 : 0;
    final ga = <String>{};
    for (var i = 0; i + 1 < a.length; i++) {
      ga.add(a.substring(i, i + 2));
    }
    var hit = 0;
    for (final g in ga) {
      if (b.contains(g)) hit++;
    }
    return hit / ga.length;
  }

  /// 数值比较容差（相对误差）。
  bool numbersClose(double a, double b, {double relTol = 1e-6}) {
    if (a == b) return true;
    final scale = max(a.abs(), b.abs());
    if (scale == 0) return true;
    return (a - b).abs() / scale <= relTol;
  }

  /// 解析可识别为单一数值的答案（支持 1,234.5、-3.2、50%、3e8）。
  double? parseNumberLoose(String raw) {
    var s = normalize(raw).replaceAll(',', '');
    if (s.isEmpty) return null;
    var percent = false;
    if (s.endsWith('%')) {
      percent = true;
      s = s.substring(0, s.length - 1);
    }
    final m = RegExp(r'^[+-]?\d+(\.\d+)?([eE][+-]?\d+)?$').firstMatch(s);
    if (m == null) return null;
    final v = double.tryParse(s);
    if (v == null) return null;
    return percent ? v / 100 : v;
  }

  /// 解析分数表达式（1/2、-3/4）。
  double? parseFraction(String raw) {
    final s = normalize(raw);
    final m = RegExp(r'^([+-]?\d+(?:\.\d+)?)/(\d+(?:\.\d+)?)$').firstMatch(s);
    if (m == null) return null;
    final a = double.parse(m.group(1)!);
    final b = double.parse(m.group(2)!);
    if (b == 0) return null;
    return a / b;
  }

  /// 提取答案中的单位记号（用于“结果正确但漏单位”类扣分提示）。
  Set<String> units(String raw) {
    final s = normalize(raw);
    final known = <String>{
      'km', 'm', 'cm', 'mm', 'dm', 'μm', 'nm', //
      'kg', 'g', 'mg', 't', 'n', 'kn', 'j', 'kj', 'w', 'kw', 'v', 'mv', 'a', 'ma',
      's', 'ms', 'min', 'h', 'mol', 'l', 'ml', 'pa', 'kpa', 'mpa', 'hz', 'khz',
      '℃', '°c', 'k', 'ω', 'ohm', 'rad', '°', '%', 'm/s', 'km/h', 'm/s2', 'cm2', 'm2', 'm3',
    };
    final found = <String>{};
    for (final u in known) {
      if (s.endsWith(u)) found.add(u);
    }
    // 复合单位：捕获数字后的字母/符号串
    final m = RegExp(r'[+-]?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?([a-zA-Zμ°℃Ωω][a-zA-Z0-9μ°℃Ωω/%^·]*)$')
        .firstMatch(s);
    if (m != null) {
      var unit = m.group(1)!.toLowerCase();
      unit = unit.replaceAll('°c', '℃');
      if (unit.isNotEmpty) found.add(unit);
    }
    return found;
  }

  /// 评分点关键词覆盖率（0..1），用于本地交叉校验与提示模型。
  double keywordCoverage(String studentAnswer, List<String> keywords) {
    if (keywords.isEmpty) return 0;
    final canonical = canonicalize(studentAnswer);
    var hit = 0;
    for (final k in keywords) {
      final nk = canonicalize(k);
      if (nk.isEmpty) continue;
      if (canonical.contains(nk)) hit++;
    }
    return hit / keywords.length;
  }

  /// 判断选择题字母答案集合是否等价（支持 "AC"、"A,C"、"A C"）。
  bool choiceEquivalent(String a, String b) {
    final sa = _choiceSet(a);
    final sb = _choiceSet(b);
    if (sa.isEmpty || sb.isEmpty) return false;
    return sa.length == sb.length && sa.containsAll(sb);
  }

  Set<String> _choiceSet(String raw) {
    final s = normalize(raw).toUpperCase();
    final letters = RegExp(r'[A-H]');
    return letters.allMatches(s).map((m) => m.group(0)!).toSet();
  }
}
