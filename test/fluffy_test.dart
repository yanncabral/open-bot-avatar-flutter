import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_bot_avatar/open_bot_avatar.dart';
import 'package:open_bot_avatar/src/definition.dart';
import 'package:open_bot_avatar/src/surface_renderer.dart';
import 'package:open_bot_avatar/src/fiber_texture.dart';
import 'package:open_bot_avatar/src/volume.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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
        sample(double yawCos, double yawSin) async {
      final recorder = PictureRecorder();
      final canvas = Canvas(recorder)..scale(.8);
      renderer.body(canvas,
          eyes: eyes,
          eyeScale: 1.45,
          color: const Color(0xffff6a1a),
          ink: const Color(0xff151515),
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
  }, timeout: const Timeout(Duration(seconds: 60)));
}
