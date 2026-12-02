@TestOn('vm')
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_bot_avatar/open_bot_avatar.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Mug raster exports stay close to the upstream reference', () async {
    // Captured from upstream e10afe4 using liveFrame and paintCanvas, at DPR 1.
    // Each frame is straight RGBA in row order after drawing the upstream
    // surface at its reported offset on a transparent 96 px square.
    const size = 96;
    const stride = size * size * 4;
    const frames = [
      (AvatarState.idle, 1.25),
      (AvatarState.thinking, .6),
      (AvatarState.working, 2.6),
      (AvatarState.waiting, 2.1),
      (AvatarState.blocked, 1.2),
      (AvatarState.done, 1.1),
    ];
    final reference = Uint8List.fromList(gzip.decode(
        File('test/fixtures/reference_mug_96.rgba.gz').readAsBytesSync()));
    expect(reference.length,
        stride * frames.length * AvatarMaterial.values.length);
    final mug = getAvatarExample('mug')!;
    var offset = 0;

    for (final (state, time) in frames) {
      for (final material in AvatarMaterial.values) {
        final image = await renderAvatarImage(
            definition: mug,
            material: material,
            state: state,
            time: time,
            stateAge: time,
            size: size,
            view: (yaw: .65, pitch: 0));
        try {
          final data = (await image.toByteData(
              format: ImageByteFormat.rawStraightRgba))!;
          final actual =
              data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
          var sharedAlpha = 0;
          var unionAlpha = 0;
          var weightedError = 0;
          for (var i = 0; i < stride; i += 4) {
            final expectedAlpha = reference[offset + i + 3];
            final actualAlpha = actual[i + 3];
            final shared = math.min(expectedAlpha, actualAlpha);
            sharedAlpha += shared;
            unionAlpha += math.max(expectedAlpha, actualAlpha);
            for (var channel = 0; channel < 3; channel++) {
              weightedError += shared *
                  (reference[offset + i + channel] - actual[i + channel]).abs();
            }
          }
          final label = '${state.name} / ${material.name}';
          expect(sharedAlpha / unionAlpha, greaterThan(.99), reason: label);
          expect(weightedError / (3 * sharedAlpha), lessThan(1), reason: label);
        } finally {
          image.dispose();
        }
        offset += stride;
      }
    }
  });
  test('glass matches the barbell refraction at a grazing ray', () async {
    final image = await renderAvatarImage(
      definition: getAvatarExample('barbell')!,
      material: AvatarMaterial.glass,
      view: (yaw: 0, pitch: 0),
      time: 1.25,
      stateAge: 1.25,
      size: 192,
    );
    addTearDown(image.dispose);
    final rgba = (await image.toByteData(format: ImageByteFormat.rawRgba))!;

    // Premultiplied RGBA at upstream e10afe4, 192 px and DPR 1.
    const reference = [54, 41, 30, 158];
    const pixel = 4 * (69 * 192 + 116);
    for (var channel = 0; channel < reference.length; channel++) {
      expect(rgba.getUint8(pixel + channel), closeTo(reference[channel], 3),
          reason: 'channel $channel');
    }
  });

  test('fluffy eye lip stays close to the reference at 192 px', () async {
    final mug = getAvatarExample('mug')!;
    const view = (yaw: 0.0, pitch: 0.0);
    final pose = computeAvatarPose(
        avatarId: mug.id,
        state: AvatarState.working,
        time: 2.8,
        stateAge: 2.8,
        view: view)
      ..ribbons = 0;
    final image = await renderAvatarImage(
        definition: mug,
        material: AvatarMaterial.fluffy,
        pose: pose,
        time: 2.8,
        size: 192);
    addTearDown(image.dispose);
    final rgba =
        (await image.toByteData(format: ImageByteFormat.rawStraightRgba))!;
    // Original e10afe4, with ribbons omitted in both renderers.
    const reference = [239, 107, 37, 255];
    const pixel = 4 * (98 * 192 + 83);
    for (var channel = 0; channel < 4; channel++) {
      expect(rgba.getUint8(pixel + channel), closeTo(reference[channel], 44));
    }
  });
}
