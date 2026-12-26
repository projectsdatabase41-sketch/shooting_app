// Ведомость финала в PDF (отзыв 26.12.2026, docs/finals-report-plan.md).
// Тёмная тема A4 (альбомная — в ведомости много колонок), палитра как в
// training_report_pdf.dart: фон #141117, панели #1B1721/#1F1A26, золото #F3D27A.
//
// Источник данных — FinalRecord.data (запись хода финала):
//   standings: [{id, name, place, total, user}] — места могут быть null,
//              пока участник в борьбе;
//   shots:     [{who, i, so?, x, y, s, t}] — `so` — перестрелка (в зачёт не идёт);
//   log:       [{e: 'exclude', who, t}, ...] — исключение судьёй.
// Стартовых номеров в записи нет, колонку «№» не выводим.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../i18n/i18n.dart';
import '../features/finals/logic/final_engine.dart';
import '../features/finals/logic/finals_repository.dart';

const _bg = PdfColor.fromInt(0xFF141117);
const _panel = PdfColor.fromInt(0xFF1B1721);
const _panel2 = PdfColor.fromInt(0xFF1F1A26);
const _border = PdfColor.fromInt(0xFF332C3E);
const _ink = PdfColor.fromInt(0xFFF2EEF5);
const _muted = PdfColor.fromInt(0xFFB4A7C4);
const _gold = PdfColor.fromInt(0xFFF3D27A);

/// Группа зачётных выстрелов участника в второй таблице: сумма [count]
/// выстрелов с индекса [from] (нумерация с 0, перестрелки не считаются).
class _Group {
  final String header;
  final int from;
  final int count;
  const _Group(this.header, this.from, this.count);
}

/// PDF-ведомость финала: таблица участников (место, имя, итог, отставание,
/// статус) и результаты по сериям (суммы серий и одиночных выстрелов).
Future<Uint8List> buildFinalReportPdf({
  required FinalRecord record,
  String? title,
}) async {
  final base = pw.Font.ttf(await rootBundle.load('assets/fonts/Roboto-regular.ttf'));
  final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/Roboto-bold.ttf'));
  final theme = pw.ThemeData.withFont(base: base, bold: bold);

  final data = record.data;
  final knownFormat = FinalFormat.all.any((f) => f.id == record.formatId);
  final fmt = FinalFormat.all.firstWhere((f) => f.id == record.formatId,
      orElse: () => FinalFormat.airRifle10m);
  final standings =
      (data['standings'] as List? ?? const []).cast<Map<String, dynamic>>();
  final shots =
      (data['shots'] as List? ?? const []).cast<Map<String, dynamic>>();
  final log = (data['log'] as List? ?? const []).cast<Map<String, dynamic>>();
  // Исключённые судьёй (не сделал выстрел, неисправность).
  final excluded = {for (final e in log) if (e['e'] == 'exclude') '${e['who']}'};

  String f1(double v) => v.toStringAsFixed(1);

  // Порядок ведомости: места по возрастанию, затем ещё в борьбе — по сумме.
  final rows = [...standings]..sort((a, b) {
      final pa = a['place'], pb = b['place'];
      if (pa is int && pb is int) return pa.compareTo(pb);
      if (pa is int) return -1;
      if (pb is int) return 1;
      return (b['total'] as num)
          .toDouble()
          .compareTo((a['total'] as num).toDouble());
    });
  var leaderTotal = 0.0;
  for (final p in rows) {
    leaderTotal = math.max(leaderTotal, (p['total'] as num?)?.toDouble() ?? 0);
  }

  String statusOf(Map<String, dynamic> p) {
    if (excluded.contains('${p['id']}')) return tr('Исключён');
    final place = p['place'];
    if (place is! int || place <= 2) return tr('В финале');
    return tr('Выбыл');
  }

  // Зачётные выстрелы каждого участника по порядку (без перестрелки).
  final perShooter = <String, List<double>>{
    for (final p in rows)
      '${p['id']}': [
        for (final x in shots)
          if (x['who'] == p['id'] && x['so'] != true) (x['s'] as num).toDouble()
      ],
  };

  // Колонки второй таблицы. Для известного формата — суммы серий и одиночные
  // выстрелы (как протокол на экране); для своего формата структура серий в
  // записи не хранится, группируем по 5 выстрелов.
  final groups = <_Group>[];
  if (knownFormat) {
    var at = 0;
    for (var i = 0; i < fmt.seriesShots.length; i++) {
      final n = fmt.seriesShots[i];
      groups.add(_Group(
          (i == 0 && fmt.hasOpenStage)
              ? tr('Откр.')
              : 'C${i + 1 - (fmt.hasOpenStage ? 1 : 0)}',
          at,
          n));
      at += n;
    }
    for (var i = 0; i < fmt.singleShots; i++) {
      groups.add(_Group('${at + i + 1}', at + i, 1));
    }
  } else {
    var maxShots = 0;
    for (final v in perShooter.values) {
      if (v.length > maxShots) maxShots = v.length;
    }
    for (var at = 0; at < maxShots; at += 5) {
      final n = math.min(5, maxShots - at);
      groups.add(_Group('${at + 1}–${at + n}', at, n));
    }
  }

  String groupCell(List<double> v, _Group g) {
    if (v.length < g.from + g.count) return g.count == 1 ? '' : '—';
    final part = v.sublist(g.from, g.from + g.count);
    return f1(part.fold(0.0, (a, b) => a + b));
  }

  // ---------------- таблицы ----------------
  pw.Widget cell(String t,
          {bool head = false, bool bold = false, PdfColor? color}) =>
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 2.2),
        child: pw.Text(t,
            style: pw.TextStyle(
                fontSize: head ? 6.8 : 7.8,
                fontWeight:
                    head || bold ? pw.FontWeight.bold : pw.FontWeight.normal,
                color: color ?? (head ? _gold : _ink))),
      );
  pw.TableRow row(List<pw.Widget> cells, {bool head = false}) => pw.TableRow(
        decoration: head ? const pw.BoxDecoration(color: _panel2) : null,
        children: cells,
      );

  pw.Widget panel(String titleText, pw.Widget child) => pw.Container(
        margin: const pw.EdgeInsets.only(bottom: 8),
        padding: const pw.EdgeInsets.all(9),
        decoration: pw.BoxDecoration(
          color: _panel,
          borderRadius: pw.BorderRadius.circular(10),
          border: pw.Border.all(color: _border, width: 0.7),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(titleText,
                style:
                    pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: _ink)),
            pw.SizedBox(height: 5),
            child,
          ],
        ),
      );

  /// Строка ведомости: место | участник | итог | отставание | статус.
  pw.TableRow standingRow(Map<String, dynamic> p) {
    final total = (p['total'] as num?)?.toDouble() ?? 0;
    final diff = leaderTotal - total;
    final me = p['user'] == true;
    final status = statusOf(p);
    return row([
      cell('${p['place'] ?? '—'}', bold: true),
      cell('${p['name']}', bold: me),
      cell(f1(total), bold: true, color: me ? _gold : _ink),
      cell(diff < 0.05 ? '—' : '-${f1(diff)}'),
      cell(status, color: status == tr('Исключён') ? _muted : null),
    ]);
  }

  // Таблица 1: место | участник | итог | отставание от лидера | статус.
  final table1 = pw.Table(
    columnWidths: const {
      0: pw.FixedColumnWidth(30),
      2: pw.FixedColumnWidth(64),
      3: pw.FixedColumnWidth(84),
      4: pw.FixedColumnWidth(96),
    },
    children: [
      row([
        cell('#', head: true),
        cell(tr('Участник'), head: true),
        cell(tr('Итог'), head: true),
        cell(tr('Отставание'), head: true),
        cell(tr('Статус'), head: true),
      ], head: true),
      for (final p in rows) standingRow(p),
    ],
  );

  // Таблица 2: результаты по сериям (суммы серий, одиночные, Σ).
  final widths = <int, pw.TableColumnWidth>{
    0: const pw.FixedColumnWidth(26),
    1: const pw.FlexColumnWidth(3),
    groups.length + 2: const pw.FixedColumnWidth(44),
  };
  for (var i = 0; i < groups.length; i++) {
    widths[i + 2] = const pw.FlexColumnWidth(1);
  }
  /// Строка «результатов по сериям»: суммы групп выстрелов и Σ.
  pw.TableRow seriesRow(Map<String, dynamic> p) {
    final v = perShooter['${p['id']}'] ?? const <double>[];
    return row([
      cell('${p['place'] ?? '—'}'),
      cell('${p['name']}', bold: p['user'] == true),
      for (final g in groups) cell(groupCell(v, g)),
      cell(f1((p['total'] as num?)?.toDouble() ?? 0), bold: true, color: _gold),
    ]);
  }

  final table2 = pw.Table(
    columnWidths: widths,
    children: [
      row([
        cell('#', head: true),
        cell(tr('Участник'), head: true),
        for (final g in groups) cell(g.header, head: true),
        cell('Σ', head: true),
      ], head: true),
      for (final p in rows) seriesRow(p),
    ],
  );

  // ---------------- документ ----------------
  final d = record.finishedAt.toLocal();
  final dateLabel =
      '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year} '
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  final formatName = knownFormat
      ? tr(fmt.nameKey)
      : (data['custom'] == true ? tr('Свой финал') : record.formatId);
  final subtitle = '$dateLabel · ${tr('{n} участников', {'n': '${rows.length}'})}'
      '${(title == null || title.isEmpty) ? '' : ' · $title'}';

  final doc = pw.Document();
  final pageTheme = pw.PageTheme(
    pageFormat: PdfPageFormat.a4.landscape,
    margin: const pw.EdgeInsets.all(22),
    theme: theme,
    buildBackground: (ctx) => pw.FullPage(
      ignoreMargins: true,
      child: pw.Container(color: _bg),
    ),
  );
  pw.Widget footer(pw.Context ctx) => pw.Container(
        margin: const pw.EdgeInsets.only(top: 6),
        child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text('Nexus · ${tr('Ведомость финала')}',
                  style: const pw.TextStyle(fontSize: 6.5, color: _muted)),
              pw.Text(
                  '${tr('Сформировано автоматически')} · '
                  '${tr('Стр. {n} из {m}', {'n': '${ctx.pageNumber}', 'm': '${ctx.pagesCount}'})}',
                  style: const pw.TextStyle(fontSize: 6.5, color: _muted)),
            ]),
      );

  doc.addPage(pw.MultiPage(
    pageTheme: pageTheme,
    footer: footer,
    build: (ctx) => [
      pw.Text('${tr('Ведомость финала')} · $formatName',
          style: pw.TextStyle(
              fontSize: 15, fontWeight: pw.FontWeight.bold, color: _ink)),
      pw.SizedBox(height: 2),
      pw.Text(subtitle, style: const pw.TextStyle(fontSize: 8, color: _muted)),
      pw.SizedBox(height: 8),
      panel(tr('Участники'), table1),
      panel(tr('Результаты по сериям'), table2),
    ],
  ));
  return doc.save();
}
