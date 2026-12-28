import 'package:flutter_test/flutter_test.dart';
import 'package:shooting_app/features/miniapps/mini_app_library.dart';
import 'package:shooting_app/features/miniapps/mini_app_preview_screen.dart';

void main() {
  const item = MiniAppLibraryItem(
    listingId: 'listing-1',
    title: 'Demo',
    versionId: 'version-1',
    version: 3,
  );

  test('preview bridge keeps only session-local own state', () async {
    final bridge = MiniAppPreviewBridge(item: item);
    expect(await bridge.handle('getApp', null), {
      'id': 'preview:listing-1',
      'title': 'Demo',
      'version': 3,
    });
    expect((await bridge.handle('loadState', null) as Map)['data'], isEmpty);

    final saved = await bridge.handle('saveState', {
      'data': {'count': 2},
      'rev': 1,
    }) as Map;
    expect(saved['ok'], isTrue);
    expect(saved['rev'], 2);
    expect(saved['pending'], isFalse);
    expect(bridge.data, {'count': 2});

    final loaded = await bridge.handle('pullState', null) as Map;
    expect(loaded['data'], {'count': 2});
    expect(loaded['rev'], 2);
  });

  test('preview bridge denies tables, network, files and device APIs',
      () async {
    final bridge = MiniAppPreviewBridge(item: item);
    for (final method in [
      'select',
      'insert',
      'update',
      'rpc',
      'fetch',
      'openUrl',
      'pickImage',
      'pickFile',
      'uploadFile',
      'startRecording',
      'motion',
    ]) {
      final r = await bridge.handle(method, {'table': 'health_records'}) as Map;
      expect(r['__bridgeError'], isNotEmpty, reason: method);
    }
  });

  test('preview bridge reports toast and close without persistence', () async {
    final messages = <String>[];
    var closed = false;
    final bridge = MiniAppPreviewBridge(
      item: item,
      onToast: messages.add,
      onClose: () => closed = true,
    );
    await bridge.handle('toast', {'message': 'Привет'});
    await bridge.handle('close', null);
    expect(messages, ['Привет']);
    expect(closed, isTrue);
    final state = await bridge.handle('loadState', null) as Map;
    expect(state['data'], isEmpty);
  });
}
