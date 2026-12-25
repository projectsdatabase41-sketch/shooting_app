import '../i18n/i18n.dart';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:printing/printing.dart';

import '../widgets/glass_pill.dart';

/// Просмотр PDF прямо в приложении — вместо ухода во внешнее приложение
/// (решение пользователя: "удобный просмотр файлов внутри приложения").
/// Каждая страница листается и зумится жестами — то же самое ощущение,
/// что и у просмотра фото.
class PdfViewerScreen extends StatefulWidget {
  final Uint8List bytes;
  final String fileName;
  const PdfViewerScreen({super.key, required this.bytes, required this.fileName});

  @override
  State<PdfViewerScreen> createState() => _PdfViewerScreenState();
}

class _PdfViewerScreenState extends State<PdfViewerScreen> {
  final _controller = PdfViewerController();
  int? _page;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassHeader(
        title: Text(widget.fileName,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
        actions: [
          IconButton(
            tooltip: tr('Скачать PDF'),
            icon: const Icon(Icons.download_outlined),
            onPressed: () async {
              try {
                await Printing.sharePdf(
                    bytes: widget.bytes, filename: widget.fileName);
              } catch (e) {
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text(tr('Не удалось скачать: {e}', {'e': '$e'}))));
              }
            },
          ),
          if (_page != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Center(
                child: Text('$_page / ${_controller.isReady ? _controller.pageCount : '…'}',
                    style: Theme.of(context).textTheme.bodyMedium),
              ),
            ),
        ],
      ),
      // Отзыв 35: PDF уходил под шапку — отступаем на её высоту.
      body: Padding(
        padding: EdgeInsets.only(
            top: MediaQuery.paddingOf(context).top + GlassHeader.height),
        child: PdfViewer.data(
          widget.bytes,
          sourceName: widget.fileName,
          controller: _controller,
          params: PdfViewerParams(onPageChanged: (page) => setState(() => _page = page)),
        ),
      ),
    );
  }
}
