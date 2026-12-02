import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_bot_avatar/open_bot_avatar.dart';
import 'package:open_bot_avatar/src/definition.dart';
import 'package:open_bot_avatar/src/surface_renderer.dart';
import 'package:open_bot_avatar/src/fiber_texture.dart';
import 'package:open_bot_avatar/src/dye_ramp.dart';
import 'package:open_bot_avatar/src/volume.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('pigment ramps match reference values across the color range', () async {
    const reference = {
      0xff000000: (
        0.0,
        [
          [0, 0, 0],
          [12, 12, 12],
          [81, 81, 81]
        ]
      ),
      0xffffffff: (
        0.0,
        [
          [62, 62, 62],
          [245, 245, 245],
          [255, 255, 255]
        ]
      ),
      0xffffe11e: (
        1.0,
        [
          [56, 48, 2],
          [254, 224, 30],
          [255, 243, 175]
        ]
      ),
      0xff2563eb: (
        0.0,
        [
          [0, 1, 7],
          [37, 98, 233],
          [104, 155, 255]
        ]
      ),
    };
    for (final MapEntry(key: color, value: (yellow, samples))
        in reference.entries) {
      final ramp = DyeRamp(Color(color));
      try {
        final data =
            (await ramp.image.toByteData(format: ImageByteFormat.rawRgba))!;
        expect(ramp.yellow, yellow);
        for (final (index, texel) in [0, 39, 95].indexed) {
          for (var channel = 0; channel < 3; channel++) {
            expect(data.getUint8(texel * 4 + channel),
                closeTo(samples[index][channel], 1));
          }
        }
      } finally {
        ramp.image.dispose();
      }
    }
  });

  test('fiber atlas keeps the reference seed and first mip average', () {
    final atlas = FiberTexture.atlas();
    int texel(int x, int y, int channel) =>
        atlas[(y * FiberTexture.side + x) * 4 + channel];
    expect([texel(0, 0, 0), texel(1, 0, 0), texel(2, 0, 0)], [137, 142, 230]);
    expect(texel(64, 0, 0), 99);
    expect(texel(511, 511, 0), 121);
    expect(texel(0, 0, 1), 95);
    expect(texel(511, 511, 3), 255);
  });

  test('fluffy volume samples a full rectangular grid at reference spacing',
      () {
    final definition = getAvatarExample('mug')!;
    final volume =
        AvatarVolume(parseAvatarPath(definition.path), definition.eyes, 6);
    final field = SurfaceField.bake(volume, highQuality: false, fluffy: true);
    expect(field.stepXY, 1.05);
    expect(field.stepZ, 1.05);
    expect(field.gridX, isNot(field.gridY));
    expect(field.z0, closeTo(-31.15, .08));

    double distance(int x, int y, int z) {
      final px = (z % field.columns) * field.gridX + x;
      final py = (z ~/ field.columns) * field.gridY + y;
      final index = (py * field.textureWidth + px) * 4;
      return (field.bytes[index] * 256 + field.bytes[index + 1]) * 64 / 65535 -
          32;
    }

    final x = ((42 - field.origin.dx) / field.stepXY).round();
    final y = ((49 - field.origin.dy) / field.stepXY).round();
    final equator = (-field.z0 / field.stepZ).round();
    expect(distance(x, y, 0), lessThan(0));
    expect(distance(x, y, equator), greaterThan(0));
    expect(distance(x, y, field.gridZ - 1), lessThan(0));
  });

  test('fluffy shades the turned volume and hides eyes from behind', () async {
    final mug = getAvatarExample('mug')!;
    final volume = AvatarVolume(parseAvatarPath(mug.path), mug.eyes, 6);
    final renderer =
        await SurfaceRenderer.load(volume, highQuality: false, fluffy: true);
    addTearDown(renderer.dispose);
    final eyes = [
      for (final plane in volume.eyePlanes)
        Path()
          ..addRRect(RRect.fromRectAndRadius(
            Rect.fromCenter(center: plane.center, width: 5.8, height: 15.9),
            const Radius.circular(2.9),
          )),
    ];
    Future<({List<int> coat, List<int> face, int corner, int fringe, int dark})>
        sample(double yawCos, double yawSin,
            {Color ink = const Color(0xff151515),
            bool hideEyes = false}) async {
      final recorder = PictureRecorder();
      final canvas = Canvas(recorder)..scale(.8);
      renderer.body(canvas,
          eyes: hideEyes ? const [] : eyes,
          eyeScale: 1.45,
          color: const Color(0xffff6a1a),
          ink: ink,
          pixelSize: 1.25,
          cy: yawCos,
          sy: yawSin,
          cp: 1,
          sp: 0);
      final picture = recorder.endRecording();
      final image = await picture.toImage(80, 80);
      try {
        final data = (await image.toByteData(format: ImageByteFormat.rawRgba))!;
        List<int> rgba(int x, int y) => [
              for (var channel = 0; channel < 4; channel++)
                data.getUint8((80 * y + x) * 4 + channel),
            ];
        var fringe = 0;
        var dark = 0;
        for (var i = 3; i < data.lengthInBytes; i += 4) {
          final alpha = data.getUint8(i);
          if (alpha >= 64 && alpha < 224) fringe++;
          if (alpha >= 224 && data.getUint8(i - 3) < 70) dark++;
        }
        return (
          coat: rgba(34, 39),
          face: rgba(27, 39),
          corner: rgba(1, 1)[3],
          fringe: fringe,
          dark: dark
        );
      } finally {
        image.dispose();
        picture.dispose();
      }
    }

    final front = await sample(1, 0);
    final side = await sample(0, 1);
    final back = await sample(-1, 0);
    expect(front.corner, 0);
    expect(front.fringe, greaterThan(100));
    expect(front.coat[3], 255);
    expect(front.coat[0], greaterThan(120));
    expect(front.face[0], lessThan(100));
    expect(side.coat[3], 255);
    expect(front.dark, greaterThan(20));
    expect(side.dark, lessThan(front.dark));
    expect(back.dark, 0);
    expect(back.face[0], greaterThan(120));
    final transparent = await sample(1, 0, ink: const Color(0x00151515));
    final withoutEyes = await sample(1, 0, hideEyes: true);
    expect(transparent.face, withoutEyes.face);
    expect(transparent.dark, withoutEyes.dark);
  }, timeout: const Timeout(Duration(seconds: 60)));
}
