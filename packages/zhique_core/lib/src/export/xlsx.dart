import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// 单元格取值类型。
enum CellKind { text, integer, decimal, percent, date }

/// 一列的定义（表头、宽度、数字格式）。
class ColumnSpec {
  const ColumnSpec({
    required this.header,
    this.width,
    this.kind = CellKind.text,
    this.decimals = 1,
    this.wrap = false,
  });

  final String header;
  final double? width;
  final CellKind kind;
  final int decimals;
  final bool wrap;

  double get effectiveWidth => width ?? _estimate(header);

  static double _estimate(String header) {
    var w = 8.0;
    for (final r in header.runes) {
      w += r > 0x2E80 ? 1.9 : 1.05;
    }
    return w.clamp(8.0, 40.0);
  }
}

class SheetCell {
  const SheetCell.text(this.value)
      : kind = CellKind.text,
        decimals = 1;
  const SheetCell.number(num v, {this.kind = CellKind.decimal, this.decimals = 1})
      : value = v;
  const SheetCell.blank()
      : value = null,
        kind = CellKind.text,
        decimals = 1;

  final Object? value;
  final CellKind kind;
  final int decimals;

  static SheetCell of(Object? v) {
    if (v == null) return const SheetCell.blank();
    if (v is num) return SheetCell.number(v);
    if (v is DateTime) return SheetCell.text(v.toIso8601String().substring(0, 10));
    return SheetCell.text('$v');
  }
}

/// 一张工作表。
class SheetData {
  SheetData({
    required this.name,
    required this.columns,
    required this.rows,
    this.freezeHeader = true,
    this.freezeFirstColumn = false,
    this.autoFilter = true,
    this.title,
    this.titleRows = 0,
    this.footerNote,
  });

  final String name;
  final List<ColumnSpec> columns;
  final List<List<SheetCell>> rows;
  final bool freezeHeader;
  final bool freezeFirstColumn;
  final bool autoFilter;

  /// 表格上方标题（可选），会占用 [titleRows] 行。
  final String? title;
  final int titleRows;
  final String? footerNote;

  int get headerRowIndex => title == null ? 0 : (titleRows <= 0 ? 1 : titleRows);
}

class WorkbookData {
  WorkbookData({required this.sheets, this.author = '智阅', this.title = '智阅成绩导出'});
  final List<SheetData> sheets;
  final String author;
  final String title;
}

/// 真实 XLSX（Office Open XML）生成器。
///
/// 支持：多工作表、表头样式、冻结表头/首列、自动筛选、列宽、真实数值与
/// 数字格式（0.0 / 0.00 / 0.00%）、中文 inline 字符串（UTF-8，不依赖系统区域）。
class XlsxWriter {
  Uint8List build(WorkbookData data) {
    final archive = Archive();
    final sheetXmls = <String>[];
    for (var i = 0; i < data.sheets.length; i++) {
      sheetXmls.add(_sheetXml(data.sheets[i]));
    }

    void add(String name, String xml) {
      final bytes = utf8.encode(xml);
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    }

    add('[Content_Types].xml', _contentTypes(sheetXmls.length));
    add('_rels/.rels', _rootRels());
    add('docProps/core.xml', _core(data));
    add('docProps/app.xml', _app());
    add('xl/workbook.xml', _workbook(data.sheets));
    add('xl/_rels/workbook.xml.rels', _workbookRels(sheetXmls.length));
    add('xl/styles.xml', _styles());
    for (var i = 0; i < sheetXmls.length; i++) {
      add('xl/worksheets/sheet${i + 1}.xml', sheetXmls[i]);
    }

    final zipped = ZipEncoder().encode(archive)!;
    return Uint8List.fromList(zipped);
  }

  // ------------------------------------------------------------ 各部件生成

  String _contentTypes(int sheetCount) {
    final buf = StringBuffer()
      ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
      ..write('<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">')
      ..write('<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>')
      ..write('<Default Extension="xml" ContentType="application/xml"/>')
      ..write('<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>')
      ..write('<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>')
      ..write('<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>')
      ..write('<Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>');
    for (var i = 1; i <= sheetCount; i++) {
      buf.write('<Override PartName="/xl/worksheets/sheet$i.xml" '
          'ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>');
    }
    buf.write('</Types>');
    return buf.toString();
  }

  String _rootRels() =>
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
      '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>'
      '<Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/>'
      '</Relationships>';

  String _core(WorkbookData data) {
    final now = DateTime.now().toUtc().toIso8601String();
    return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" '
        'xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" '
        'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">'
        '<dc:title>${_esc(data.title)}</dc:title>'
        '<dc:creator>${_esc(data.author)}</dc:creator>'
        '<cp:lastModifiedBy>${_esc(data.author)}</cp:lastModifiedBy>'
        '<dcterms:created xsi:type="dcterms:W3CDTF">$now</dcterms:created>'
        '<dcterms:modified xsi:type="dcterms:W3CDTF">$now</dcterms:modified>'
        '</cp:coreProperties>';
  }

  String _app() => '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties" '
      'xmlns:vt="http://schemas.openxmlformats.org/officeDocument/2006/docPropsVTypes">'
      '<Application>智阅</Application><AppVersion>1.0</AppVersion></Properties>';

  String _workbook(List<SheetData> sheets) {
    final buf = StringBuffer()
      ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
      ..write('<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
          'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">')
      ..write('<sheets>');
    for (var i = 0; i < sheets.length; i++) {
      buf.write('<sheet name="${_esc(sheets[i].name)}" sheetId="${i + 1}" r:id="rId${i + 1}"/>');
    }
    buf.write('</sheets></workbook>');
    return buf.toString();
  }

  String _workbookRels(int sheetCount) {
    final buf = StringBuffer()
      ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
      ..write('<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">');
    for (var i = 1; i <= sheetCount; i++) {
      buf.write('<Relationship Id="rId$i" '
          'Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" '
          'Target="worksheets/sheet$i.xml"/>');
    }
    buf.write('<Relationship Id="rId${sheetCount + 1}" '
        'Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>');
    buf.write('</Relationships>');
    return buf.toString();
  }

  /// 样式索引约定：
  /// 0 默认；1 表头；2 标题；3 0.0 数值；4 0.00 数值；5 0.00% 百分比；6 文本自动换行
  String _styles() => '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
      '<numFmts count="2">'
      '<numFmt numFmtId="164" formatCode="0.0"/>'
      '<numFmt numFmtId="165" formatCode="0.00"/>'
      '</numFmts>'
      '<fonts count="3">'
      '<font><sz val="11"/><name val="等线"/><family val="2"/></font>'
      '<font><b/><sz val="11"/><color rgb="FFFFFFFF"/><name val="等线"/><family val="2"/></font>'
      '<font><b/><sz val="14"/><name val="等线"/><family val="2"/></font>'
      '</fonts>'
      '<fills count="3">'
      '<fill><patternFill patternType="none"/></fill>'
      '<fill><patternFill patternType="gray125"/></fill>'
      '<fill><patternFill patternType="solid"><fgColor rgb="FF4285F4"/><bgColor indexed="64"/></patternFill></fill>'
      '</fills>'
      '<borders count="2">'
      '<border><left/><right/><top/><bottom/><diagonal/></border>'
      '<border><left style="thin"><color rgb="FFD0D7E2"/></left><right style="thin"><color rgb="FFD0D7E2"/></right>'
      '<top style="thin"><color rgb="FFD0D7E2"/></top><bottom style="thin"><color rgb="FFD0D7E2"/></bottom><diagonal/></border>'
      '</borders>'
      '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
      '<cellXfs count="7">'
      '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'
      '<xf numFmtId="0" fontId="1" fillId="2" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1">'
      '<alignment horizontal="center" vertical="center" wrapText="1"/></xf>'
      '<xf numFmtId="0" fontId="2" fillId="0" borderId="0" xfId="0" applyFont="1" applyAlignment="1"><alignment horizontal="left" vertical="center"/></xf>'
      '<xf numFmtId="164" fontId="0" fillId="0" borderId="1" xfId="0" applyNumberFormat="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center"/></xf>'
      '<xf numFmtId="165" fontId="0" fillId="0" borderId="1" xfId="0" applyNumberFormat="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center"/></xf>'
      '<xf numFmtId="10" fontId="0" fillId="0" borderId="1" xfId="0" applyNumberFormat="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center"/></xf>'
      '<xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0" applyBorder="1" applyAlignment="1"><alignment vertical="center" wrapText="1"/></xf>'
      '</cellXfs>'
      '<cellStyles count="1"><cellStyle name="常规" xfId="0" builtinId="0"/></cellStyles>'
      '</styleSheet>';

  String _sheetXml(SheetData sheet) {
    final buf = StringBuffer()
      ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
      ..write('<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
          'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">');

    final lastCol = sheet.columns.length;
    final lastRow = _totalRows(sheet);

    // freeze
    final freezeY = sheet.freezeHeader ? sheet.headerRowIndex + 1 : 0;
    final freezeX = sheet.freezeFirstColumn ? 1 : 0;
    buf.write('<sheetViews><sheetView workbookViewId="0"');
    if (freezeY > 0 || freezeX > 0) {
      buf.write('>');
      final topLeft = '${_colName(freezeX + 1)}${freezeY + 1}';
      buf.write('<pane '
          '${freezeX > 0 ? 'xSplit="$freezeX" ' : ''}'
          '${freezeY > 0 ? 'ySplit="$freezeY" ' : ''}'
          'topLeftCell="$topLeft" activePane="${freezeY > 0 ? 'bottomLeft' : 'topRight'}" state="frozen"/>');
      buf.write('</sheetView>');
    } else {
      buf.write('/>');
    }
    buf.write('</sheetViews>');
    buf.write('<sheetFormatPr defaultRowHeight="16"/>');

    // 列宽
    buf.write('<cols>');
    for (var i = 0; i < sheet.columns.length; i++) {
      final w = sheet.columns[i].effectiveWidth;
      buf.write('<col min="${i + 1}" max="${i + 1}" width="${w.toStringAsFixed(1)}" customWidth="1"/>');
    }
    buf.write('</cols>');

    buf.write('<sheetData>');
    var rowIndex = 0;

    if (sheet.title != null) {
      rowIndex++;
      buf.write('<row r="$rowIndex" ht="24" customHeight="1">');
      buf.write('<c r="A$rowIndex" s="2" t="inlineStr"><is><t xml:space="preserve">${_esc(sheet.title!)}</t></is></c>');
      buf.write('</row>');
      for (var i = 1; i < sheet.titleRows; i++) {
        rowIndex++;
        buf.write('<row r="$rowIndex"/>');
      }
    }

    // 表头
    rowIndex++;
    final headerRow = rowIndex;
    buf.write('<row r="$headerRow" ht="22" customHeight="1">');
    for (var c = 0; c < sheet.columns.length; c++) {
      buf.write('<c r="${_colName(c + 1)}$headerRow" s="1" t="inlineStr">'
          '<is><t xml:space="preserve">${_esc(sheet.columns[c].header)}</t></is></c>');
    }
    buf.write('</row>');

    for (final row in sheet.rows) {
      rowIndex++;
      buf.write('<row r="$rowIndex">');
      for (var c = 0; c < row.length; c++) {
        final cell = row[c];
        final ref = '${_colName(c + 1)}$rowIndex';
        final value = cell.value;
        if (value == null || (value is String && value.isEmpty)) {
          continue;
        }
        if (value is num) {
          final style = switch (cell.kind) {
            CellKind.integer => 1,
            CellKind.decimal => cell.decimals >= 2 ? 4 : 3,
            CellKind.percent => 5,
            _ => 3,
          };
          final v = cell.kind == CellKind.percent ? value / 100 : value;
          buf.write('<c r="$ref" s="$style"><v>${_num(v)}</v></c>');
        } else {
          buf.write('<c r="$ref" s="6" t="inlineStr"><is><t xml:space="preserve">${_esc('$value')}</t></is></c>');
        }
      }
      buf.write('</row>');
    }

    if (sheet.footerNote != null && sheet.footerNote!.trim().isNotEmpty) {
      rowIndex += 2;
      buf.write('<row r="$rowIndex">');
      buf.write('<c r="A$rowIndex" t="inlineStr"><is><t xml:space="preserve">${_esc(sheet.footerNote!)}</t></is></c>');
      buf.write('</row>');
    }

    buf.write('</sheetData>');

    if (sheet.autoFilter && sheet.rows.isNotEmpty && lastCol > 0) {
      buf.write('<autoFilter ref="A$headerRow:${_colName(lastCol)}$lastRow"/>');
    }
    buf.write('<pageMargins left="0.5" right="0.5" top="0.6" bottom="0.6" header="0.3" footer="0.3"/>');
    buf.write('</worksheet>');
    return buf.toString();
  }

  int _totalRows(SheetData sheet) {
    final titleRows = sheet.title == null ? 0 : (sheet.titleRows <= 0 ? 1 : sheet.titleRows);
    return titleRows + 1 + sheet.rows.length;
  }

  String _num(num v) {
    if (v is int) return '$v';
    final s = v.toStringAsFixed(6);
    return s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  }

  String _colName(int index) {
    var i = index;
    var name = '';
    while (i > 0) {
      final rem = (i - 1) % 26;
      name = String.fromCharCode(65 + rem) + name;
      i = (i - 1) ~/ 26;
    }
    return name;
  }

  String _esc(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');
}
