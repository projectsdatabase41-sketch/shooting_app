import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shooting_app/features/knowledge/services/knowledge_ingest.dart';

Uint8List _docx(String text) {
  final archive = Archive();
  final content = '<?xml version="1.0" encoding="UTF-8"?><w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body><w:p><w:r><w:t>$text</w:t></w:r></w:p></w:body></w:document>';
  final bytes = utf8.encode(content);
  archive.addFile(ArchiveFile('word/document.xml', bytes.length, bytes));
  return Uint8List.fromList(ZipEncoder().encode(archive)!);
}

void main() {
  test('DOCX разбирается через word/document.xml', () {
    final text = KnowledgeIngest.extractDocx(_docx('Привет, база знаний'));
    expect(text, contains('Привет, база знаний'));
  });

  test('чанки идут с перекрытием и не теряют хвост', () {
    final words = List.generate(100, (i) => 'w$i');
    final chunks = KnowledgeIngest.chunk(words.join(' '), size: 30, overlap: 5);
    expect(chunks.length, greaterThan(1));
    expect(chunks.first.split(' ').length, 30);
    expect(chunks.last, contains('w99'));
  });
}
