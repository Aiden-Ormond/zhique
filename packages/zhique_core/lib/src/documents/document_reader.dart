import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../models/enums.dart';

class DocumentInspection {
  const DocumentInspection({
    required this.format,
    required this.pageCount,
    this.textSample = '',
    this.hasText = false,
    this.warning = '',
    this.embeddedImages = 0,
  });

  final FileFormat format;
  final int pageCount;
  final String textSample;
  final bool hasText;
  final String warning;
  final int embeddedImages;
}

/// 上传资料解析与格式校验。
///
/// 支持 PDF / PNG / JPG / JPEG / DOCX / XLSX / TXT。
/// 图片与 PDF 需要视觉模型识别；DOCX/XLSX/TXT 先抽取文本（真实解压 + XML 解析），
/// 既可作为模型上下文，也可避免无意义的图片识别开销。
class DocumentReader {
  static const Set<FileFormat> supported = {
    FileFormat.pdf,
    FileFormat.png,
    FileFormat.jpg,
    FileFormat.jpeg,
    FileFormat.docx,
    FileFormat.xlsx,
    FileFormat.txt,
  };

  /// 明确的不支持提示（不是静默失败）。
  String? unsupportedReason(String fileName) {
    final fmt = FileFormat.fromExtension(fileName);
    if (fmt == null) {
      return '不支持的文件格式：$fileName。请上传 PDF、PNG、JPG、JPEG、Word（.docx）、Excel（.xlsx）或 TXT。';
    }
    if (!supported.contains(fmt)) {
      return '暂不支持 ${fmt.name.toUpperCase()} 格式，请转换为 PDF 或图片后重试。';
    }
    return null;
  }

  Future<DocumentInspection> inspect(String fileName, Uint8List bytes) async {
    final fmt = FileFormat.fromExtension(fileName);
    if (fmt == null || !supported.contains(fmt)) {
      throw DocumentFormatException(unsupportedReason(fileName) ?? '不支持的格式');
    }
    switch (fmt) {
      case FileFormat.txt:
        final text = _decodeText(bytes);
        return DocumentInspection(
          format: fmt,
          pageCount: 1,
          textSample: text.length > 4000 ? text.substring(0, 4000) : text,
          hasText: text.trim().isNotEmpty,
          warning: text.trim().isEmpty ? '文本文件为空' : '',
        );
      case FileFormat.docx:
        final text = _extractDocx(bytes);
        return DocumentInspection(
          format: fmt,
          pageCount: _guessPagesFromText(text),
          textSample: text.length > 4000 ? text.substring(0, 4000) : text,
          hasText: text.trim().isNotEmpty,
          warning: text.trim().isEmpty ? 'DOCX 中未提取到文字，可能需要按图片识别' : '',
        );
      case FileFormat.xlsx:
        final text = _extractXlsx(bytes);
        return DocumentInspection(
          format: fmt,
          pageCount: 1,
          textSample: text.length > 4000 ? text.substring(0, 4000) : text,
          hasText: text.trim().isNotEmpty,
          warning: text.trim().isEmpty ? 'XLSX 中未提取到文字' : '',
        );
      case FileFormat.pdf:
        final text = _extractPdfText(bytes);
        return DocumentInspection(
          format: fmt,
          pageCount: _pdfPageCount(bytes),
          textSample: text.length > 4000 ? text.substring(0, 4000) : text,
          hasText: text.trim().length > 20,
          warning: text.trim().length > 20
              ? ''
              : 'PDF 未包含可提取文字（可能是扫描件），将使用视觉模型逐页识别。',
        );
      default:
        return DocumentInspection(
          format: fmt,
          pageCount: 1,
          hasText: false,
          warning: '图片文件将以视觉模型识别；建议按页上传以保证题号对应正确。',
        );
    }
  }

  String _decodeText(Uint8List bytes) {
    try {
      return utf8.decode(bytes);
    } catch (_) {
      // 兼容 GBK 常见中文文本：尽力按 latin1 解码，避免直接失败。
      return latin1.decode(bytes, allowInvalid: true);
    }
  }

  int _guessPagesFromText(String text) {
    final pageBreaks = RegExp(r'<w:br[^>]*w:type="page"', caseSensitive: false).allMatches(text).length;
    return 1 + pageBreaks;
  }

  /// DOCX = ZIP + word/document.xml
  String _extractDocx(Uint8List bytes) {
    try {
      final archive = ZipDecoder().decodeBytes(bytes);
      final doc = archive.files.firstWhere(
        (f) => f.name == 'word/document.xml',
        orElse: () => throw const DocumentFormatException('DOCX 结构异常：缺少 word/document.xml'),
      );
      final xml = utf8.decode(doc.content as List<int>, allowMalformed: true);
      final buf = StringBuffer();
      for (final m in RegExp(r'<w:p[ >][\s\S]*?</w:p>').allMatches(xml)) {
        final para = m.group(0)!;
        final texts = RegExp(r'<w:t[^>]*>([\s\S]*?)</w:t>').allMatches(para);
        final line = texts.map((t) => _unescapeXml(t.group(1) ?? '')).join();
        if (line.trim().isNotEmpty) buf.writeln(line);
        if (RegExp(r'<w:br[^>]*w:type="page"').hasMatch(para)) buf.writeln('\n');
      }
      return buf.toString();
    } catch (e) {
      throw DocumentFormatException('DOCX 解析失败：$e');
    }
  }

  /// XLSX = ZIP + sharedStrings.xml + worksheets/sheet1.xml
  String _extractXlsx(Uint8List bytes) {
    try {
      final archive = ZipDecoder().decodeBytes(bytes);
      final shared = <String>[];
      for (final f in archive.files) {
        if (f.name == 'xl/sharedStrings.xml') {
          final xml = utf8.decode(f.content as List<int>, allowMalformed: true);
          for (final m in RegExp(r'<si>([\s\S]*?)</si>').allMatches(xml)) {
            final texts = RegExp(r'<t[^>]*>([\s\S]*?)</t>').allMatches(m.group(1)!);
            shared.add(texts.map((t) => _unescapeXml(t.group(1) ?? '')).join());
          }
        }
      }
      final buf = StringBuffer();
      for (final f in archive.files) {
        if (!f.name.startsWith('xl/worksheets/sheet')) continue;
        final xml = utf8.decode(f.content as List<int>, allowMalformed: true);
        for (final row in RegExp(r'<row[^>]*>([\s\S]*?)</row>').allMatches(xml)) {
          final cells = <String>[];
          for (final c in RegExp(r'<c[^>]*>([\s\S]*?)</c>').allMatches(row.group(1)!)) {
            final raw = c.group(0)!;
            final isShared = RegExp(r't="s"').hasMatch(raw);
            final v = RegExp(r'<v>([\s\S]*?)</v>').firstMatch(c.group(1)!);
            if (v == null) continue;
            final value = v.group(1) ?? '';
            if (isShared) {
              final idx = int.tryParse(value);
              if (idx != null && idx < shared.length) {
                cells.add(shared[idx]);
                continue;
              }
            }
            cells.add(_unescapeXml(value));
          }
          if (cells.isNotEmpty) buf.writeln(cells.join('\t'));
        }
      }
      return buf.toString();
    } catch (e) {
      throw DocumentFormatException('XLSX 解析失败：$e');
    }
  }

  int _pdfPageCount(Uint8List bytes) {
    final text = latin1.decode(bytes, allowInvalid: true);
    final count = RegExp(r'/Type\s*/Page[^s]').allMatches(text).length;
    return count == 0 ? 1 : count;
  }

  String _extractPdfText(Uint8List bytes) {
    final text = latin1.decode(bytes, allowInvalid: true);
    final buf = StringBuffer();
    for (final m in RegExp(r'\(((?:\\.|[^\\)])*)\)\s*Tj').allMatches(text)) {
      buf.write(_unescapePdf(m.group(1) ?? ''));
      buf.write(' ');
    }
    for (final m in RegExp(r'\[((?:\((?:\\.|[^\\)])*\)|[^\]])*)\]\s*TJ').allMatches(text)) {
      final inner = m.group(1) ?? '';
      for (final s in RegExp(r'\(((?:\\.|[^\\)])*)\)').allMatches(inner)) {
        buf.write(_unescapePdf(s.group(1) ?? ''));
      }
      buf.write(' ');
    }
    return buf.toString().trim();
  }

  String _unescapePdf(String s) => s
      .replaceAll(r'\(', '(')
      .replaceAll(r'\)', ')')
      .replaceAll(r'\\', r'\')
      .replaceAll(r'\n', '\n');

  String _unescapeXml(String s) => s
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&amp;', '&');
}

class DocumentFormatException implements Exception {
  const DocumentFormatException(this.message);
  final String message;
  @override
  String toString() => message;
}
