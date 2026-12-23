import 'package:e_screen_recorder/core/permissions_gateway.dart';
import 'package:e_screen_recorder/app/settings_store.dart';
import 'package:e_screen_recorder/features/editor/project_store.dart';
import 'package:e_screen_recorder/features/record/recorder_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_recorder.dart';

Future<(ProviderContainer, FakeRecorder, FakePermissions)> _make() async {
  SharedPreferences.setMockInitialValues({});
  final fake = FakeRecorder();
  final perms = FakePermissions();
  final c = ProviderContainer(
    overrides: [
      settingsStoreProvider.overrideWithValue(await SettingsStore.load()),
      nativeRecorderProvider.overrideWithValue(fake),
      permissionsGatewayProvider.overrideWithValue(perms),
      projectStoreProvider.overrideWithValue(MemoryProjectStore()),
    ],
  );
  addTearDown(c.dispose);
  addTearDown(fake.controller.close);
  c.read(recorderProvider);
  return (c, fake, perms);
}

void main() {
  test('starts when everything is in place', () async {
    final (c, fake, _) = await _make();
    expect(await c.read(recorderProvider.notifier).start(), StartResult.ok);
    expect(fake.calls, contains('start'));
  });

  test('too little free space stops before asking for anything', () async {
    final (c, fake, perms) = await _make();
    fake.freeBytes = 50 * 1024 * 1024;
    expect(
      await c.read(recorderProvider.notifier).start(),
      StartResult.lowStorage,
    );
    expect(fake.calls, isNot(contains('start')));
    expect(perms.calls, isEmpty);
  });

  test('unknown free space does not block', () async {
    final (c, fake, _) = await _make();
    fake.freeBytes = -1;
    expect(await c.read(recorderProvider.notifier).start(), StartResult.ok);
  });

  test('microphone refused', () async {
    final (c, fake, perms) = await _make();
    perms.mic = false;
    expect(
      await c.read(recorderProvider.notifier).start(),
      StartResult.micDenied,
    );
    expect(fake.calls, isNot(contains('start')));
  });

  test('the person cancels the system screen-capture dialog', () async {
    final (c, fake, _) = await _make();
    fake.consent = false;
    expect(
      await c.read(recorderProvider.notifier).start(),
      StartResult.declined,
    );
  });

  test('a native failure ends in the error message, not an exception', () async {
    final (c, fake, _) = await _make();
    fake.startThrows = true;
    expect(
      await c.read(recorderProvider.notifier).start(),
      StartResult.error,
    );
  });
}
