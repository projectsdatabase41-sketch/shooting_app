import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/models/health_record.dart';

HealthRecord record({
  String title = 'Боль в желудке',
  String note = '',
  MedicalKind kind = MedicalKind.complaint,
  int? sys,
  int? dia,
  int? pulse,
  String? icd10,
  String? dose,
  String? freq,
  int? days,
}) =>
    HealthRecord(
      id: 'id-1',
      occurredAt: DateTime(2026, 12, 9, 10, 0),
      discipline: MedicalDiscipline.gastroenterology,
      kind: kind,
      title: title,
      note: note,
      icd10: icd10,
      systolic: sys,
      diastolic: dia,
      pulse: pulse,
      dose: dose,
      frequency: freq,
      durationDays: days,
    );

void main() {
  test('пустой заголовок не проходит валидацию', () {
    expect(record(title: '   ').validate(), isNotNull);
  });

  test('слишком длинные заголовок и заметка не проходят', () {
    expect(record(title: 'а' * (HealthRecord.maxTitle + 1)).validate(), isNotNull);
    expect(record(note: 'а' * (HealthRecord.maxNote + 1)).validate(), isNotNull);
    expect(record(note: 'а' * HealthRecord.maxNote).validate(), isNull);
  });

  test('показатель без значений не сохраняется', () {
    expect(record(kind: MedicalKind.vital).validate(), isNotNull);
    expect(record(kind: MedicalKind.vital, sys: 120, dia: 80).validate(), isNull);
    expect(record(kind: MedicalKind.vital, pulse: 68).validate(), isNull);
  });

  test('дисциплины и типы: неизвестный ключ падает в other/complaint', () {
    expect(MedicalDiscipline.byKey('no-such').key, 'other');
    expect(MedicalKind.byKey('no-such').key, 'complaint');
    expect(MedicalDiscipline.byKey('psychology').title, 'Психология');
  });

  test('toMap/fromMap сохраняют структурные поля', () {
    final x = record(
      kind: MedicalKind.medication,
      title: 'Омега-3',
      dose: '1000 мг',
      freq: '1 раз в день',
      days: 30,
      note: 'после еды',
    );
    final y = HealthRecord.fromMap(x.toMap());
    expect(y.title, 'Омега-3');
    expect(y.kind, MedicalKind.medication);
    expect(y.dose, '1000 мг');
    expect(y.frequency, '1 раз в день');
    expect(y.durationDays, 30);
    expect(y.discipline, MedicalDiscipline.gastroenterology);
  });

  test('диагноз хранит код МКБ-10', () {
    final x = record(kind: MedicalKind.diagnosis, icd10: 'K29.7', title: 'Гастрит');
    final y = HealthRecord.fromMap(x.toMap());
    expect(y.icd10, 'K29.7');
  });

  test('время хранится в UTC, читается локально без сдвига', () {
    final x = record();
    final y = HealthRecord.fromMap(x.toMap());
    expect(y.occurredAt.millisecondsSinceEpoch,
        x.occurredAt.millisecondsSinceEpoch);
  });
}
