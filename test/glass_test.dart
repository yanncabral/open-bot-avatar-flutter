import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_bot_avatar/open_bot_avatar.dart';
import 'package:open_bot_avatar/src/definition.dart';
import 'package:open_bot_avatar/src/surface_renderer.dart';
import 'package:open_bot_avatar/src/volume.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('glass atlas keeps the reflected ghost plane and a hollow handle', () {
    final mug = getAvatarExample('mug')!;
    final volume = AvatarVolume(parseAvatarPath(mug.path), mug.eyes, 6);
    final field = SurfaceField.bake(volume, highQuality: false);
    double sample(double x, double y, int z) {
      final n = field.gridXY;
      final columns = field.textureSide ~/ n;
      final i = ((x - field.origin.dx) / field.stepXY).round();
      final j = ((y - field.origin.dy) / field.stepXY).round();
      final offset =
          ((z ~/ columns * n + j) * field.textureSide + z % columns * n + i) *
              4;
      final code = field.bytes[offset] * 256 + field.bytes[offset + 1];
      return code * (64 / 65535) - 32;
    }

    expect(sample(42, 49, 1), greaterThan(0));
    expect(sample(75, 53, 1), lessThan(0));
    expect(sample(42, 49, 0), sample(42, 49, 2));
  });

  test('runtime glass shader renders transmissive body and solid eyes',
      () async {
    final mug = getAvatarExample('mug')!;
    final volume = AvatarVolume(parseAvatarPath(mug.path), mug.eyes, 6);
    final renderer = await SurfaceRenderer.load(volume, highQuality: false);
    addTearDown(renderer.dispose);
    final eyes = [
      for (final plane in volume.eyePlanes)
        Path()
          ..addRRect(RRect.fromRectAndRadius(
            Rect.fromCenter(center: plane.center, width: 5.8, height: 15.9),
            const Radius.circular(2.9),
          )),
    ];
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder)..scale(.48);
    renderer.body(canvas,
        eyes: eyes,
        eyeScale: 1.45,
        color: const Color(0xffff6a1a),
        ink: const Color(0xff151515),
        pixelSize: 100 / 48,
        cy: 1,
        sy: 0,
        cp: 1,
        sp: 0);
    final picture = recorder.endRecording();
    final image = await picture.toImage(48, 48);
    final data = (await image.toByteData(format: ImageByteFormat.rawRgba))!;
    int alpha(double x, double y) =>
        data.getUint8(((y * .48).floor() * 48 + (x * .48).floor()) * 4 + 3);
    expect(alpha(2, 2), 0);
    expect(alpha(42, 48), inInclusiveRange(30, 245));
    expect(alpha(34, 49), greaterThan(230));
    expect(alpha(50, 49), greaterThan(230));
    image.dispose();
    picture.dispose();
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('glass state marks keep separate centers in a recorded frame', () async {
    final mug = getAvatarExample('mug')!;
    final volume = AvatarVolume(parseAvatarPath(mug.path), mug.eyes, 6);
    final renderer = await SurfaceRenderer.load(volume, highQuality: false);
    addTearDown(renderer.dispose);
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder)..scale(.5);
    for (final x in [20.0, 50.0, 80.0]) {
      renderer.capsule(
          canvas,
          Rect.fromCircle(center: Offset(x, 50), radius: 6),
          const Color(0xffff6a1a),
          2);
    }
    final picture = recorder.endRecording();
    final image = await picture.toImage(50, 50);
    try {
      final data = (await image.toByteData(format: ImageByteFormat.rawRgba))!;
      int alpha(int x) => data.getUint8((25 * 50 + x) * 4 + 3);
      expect([alpha(10), alpha(25), alpha(40)], everyElement(greaterThan(25)));
      expect([alpha(3), alpha(17), alpha(33), alpha(48)], everyElement(0));
    } finally {
      image.dispose();
      picture.dispose();
    }
  });
}
