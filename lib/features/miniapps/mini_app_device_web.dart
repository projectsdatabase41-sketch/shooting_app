/// Веб-заглушка устройства: датчики/файлы/микрофон мини-приложения доступны
/// только в APK (Android/iOS).
class MiniAppDeviceServices {
  void startSensors({bool accel = false, bool gyro = false}) {}

  Map<String, dynamic> motion() => {
        'accel': null,
        'gyro': null,
        't': DateTime.now().millisecondsSinceEpoch,
      };

  Never _no() => throw Exception('Недоступно в веб-версии (только Android APK)');

  Future<Map<String, dynamic>> pickImage({
    required bool camera,
    required int maxSize,
    required int quality,
  }) async =>
      _no();

  Future<Map<String, dynamic>> pickFile({List<String>? extensions}) async =>
      _no();

  Future<Map<String, dynamic>> startRecording({int maxSeconds = 30}) async =>
      _no();

  Future<Map<String, dynamic>> stopRecording() async => _no();

  Future<Map<String, dynamic>> transcribe({int seconds = 8}) async => _no();

  Future<void> dispose() async {}
}
