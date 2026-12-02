import 'package:ble_meshkit_example/core/mesh_clock.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('MeshClock', () {
    test('restores the accumulated offset into a new instance', () async {
      final wallTime = DateTime.utc(2026, 10, 9, 12);
      final original = MeshClock(realNow: () => wallTime);
      final restored = MeshClock(realNow: () => wallTime);
      addTearDown(original.dispose);
      addTearDown(restored.dispose);
      await original.restore();
      await original.advance(const Duration(hours: 96));
      await original.advance(const Duration(minutes: 30));

      await restored.restore();

      expect(restored.offset, const Duration(hours: 96, minutes: 30));
      expect(restored.clock.now(), wallTime.add(const Duration(hours: 96, minutes: 30)));
    });

    test('keeps the injected wall clock moving and supplies the mesh clock zone', () async {
      var wallTime = DateTime.utc(2026, 10, 9, 12);
      final meshClock = MeshClock(realNow: () => wallTime);
      addTearDown(meshClock.dispose);
      await meshClock.restore();
      await meshClock.advance(const Duration(hours: 96));
      wallTime = wallTime.add(const Duration(seconds: 15));

      withClock(meshClock.clock, () {
        expect(clock.now(), DateTime.utc(2026, 10, 13, 12, 0, 15));
      });
      expect(wallTime, DateTime.utc(2026, 10, 9, 12, 0, 15));
    });

    test('rejects backwards and zero advances without modifying persisted time', () async {
      final wallTime = DateTime.utc(2026, 10, 9);
      final meshClock = MeshClock(realNow: () => wallTime);
      final restored = MeshClock(realNow: () => wallTime);
      addTearDown(meshClock.dispose);
      addTearDown(restored.dispose);
      await meshClock.advance(const Duration(hours: 1));

      await expectLater(meshClock.advance(const Duration(seconds: -1)), throwsArgumentError);
      await expectLater(meshClock.advance(Duration.zero), throwsArgumentError);
      await restored.restore();

      expect(meshClock.offset, const Duration(hours: 1));
      expect(restored.offset, const Duration(hours: 1));
    });

    test('clears the persisted acceleration for a replacement network', () async {
      final wallTime = DateTime.utc(2026, 10, 9);
      final meshClock = MeshClock(realNow: () => wallTime);
      final restored = MeshClock(realNow: () => wallTime);
      addTearDown(meshClock.dispose);
      addTearDown(restored.dispose);
      await meshClock.advance(const Duration(days: 8));

      await meshClock.resetForNewNetwork();
      await restored.restore();

      expect(meshClock.offset, Duration.zero);
      expect(meshClock.clock.now(), wallTime);
      expect(restored.offset, Duration.zero);
    });
  });
}
