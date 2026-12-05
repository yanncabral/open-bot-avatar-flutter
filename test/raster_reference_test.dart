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
    // Fluffy and glass frames use SwiftShader with a microtask between captures
    // so each state has a fresh coat texture. The flat thinking and blocked
    // frames also use SwiftShader to capture the mark edges on its sample grid.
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
          final expected =
              Uint8List.sublistView(reference, offset, offset + stride);
          _expectRasterNear(data, expected,
              minAlphaOverlap: .99,
              maxColorError: 1,
              label: '${state.name} / ${material.name}');
        } finally {
          image.dispose();
        }
        offset += stride;
      }
    }
  });

  // Straight RGBA from liveFrame and paintCanvas at upstream e10afe4.
  // Rasterized with Chromium SwiftShader at DPR 1 on a transparent canvas.
  const orange = avatarDefaultColor;
  for (final (fixture, minOverlap, maxColorError, frames) in [
    (
      'flat',
      .997,
      .3,
      [
        ('palette', AvatarMaterial.flat, AvatarState.idle, .37, .2, .1, orange),
        (
          'watering-can',
          AvatarMaterial.flat,
          AvatarState.idle,
          .37,
          .2,
          .1,
          orange
        ),
        (
          'camera',
          AvatarMaterial.flat,
          AvatarState.done,
          1.1,
          1.4,
          .35,
          orange
        ),
      ],
    ),
    (
      'material',
      .999,
      .3,
      [
        (
          'egg',
          AvatarMaterial.glass,
          AvatarState.working,
          2.6,
          .65,
          .26,
          orange
        ),
        (
          'cloud',
          AvatarMaterial.glass,
          AvatarState.working,
          2.6,
          .65,
          .26,
          orange
        ),
        (
          'egg',
          AvatarMaterial.fluffy,
          AvatarState.working,
          2.6,
          .65,
          .26,
          orange
        ),
        (
          'paint-brush',
          AvatarMaterial.fluffy,
          AvatarState.working,
          2.6,
          .65,
          .26,
          orange,
        ),
      ],
    ),
    (
      'pigment',
      .9995,
      .15,
      [
        (
          'palette',
          AvatarMaterial.glass,
          AvatarState.idle,
          1.25,
          .7,
          .21,
          const Color(0xff823bf4)
        ),
        (
          'cat',
          AvatarMaterial.glass,
          AvatarState.idle,
          1.25,
          .4,
          .21,
          const Color(0xff000000)
        ),
        (
          'egg',
          AvatarMaterial.fluffy,
          AvatarState.idle,
          1.25,
          1.1,
          .21,
          const Color(0xffffffff)
        ),
        (
          'cat',
          AvatarMaterial.fluffy,
          AvatarState.idle,
          1.25,
          .4,
          .21,
          const Color(0xff19cc63)
        ),
      ],
    ),
  ]) {
    test('$fixture gallery exports track reference coverage and color',
        () async {
      const size = 96;
      const stride = size * size * 4;
      final definitions = {
        for (final avatar in [...avatarExamples, ...avatarGallery])
          avatar.id: avatar,
      };
      final expected = Uint8List.fromList(gzip.decode(
        File('test/fixtures/reference_${fixture}_gallery_96.rgba.gz')
            .readAsBytesSync(),
      ));
      expect(expected, hasLength(stride * frames.length));
      for (final (index, (id, material, state, time, yaw, pitch, color))
          in frames.indexed) {
        final image = await renderAvatarImage(
          definition: definitions[id]!,
          material: material,
          color: color,
          state: state,
          time: time,
          stateAge: time,
          view: (yaw: yaw, pitch: pitch),
          size: size,
        );
        addTearDown(image.dispose);
        final data =
            (await image.toByteData(format: ImageByteFormat.rawStraightRgba))!;
        _expectRasterNear(
          data,
          Uint8List.sublistView(expected, index * stride, (index + 1) * stride),
          minAlphaOverlap: minOverlap,
          maxColorError: maxColorError,
          label: '$id / ${state.name} / ${material.name}',
        );
      }
    });
  }

  test('tiny material bodies retain fractional coverage in transitions',
      () async {
    // SwiftShader Canvas2D coverage while the coat gives way to a mark.
    for (final (id, material, state, x, y, alpha) in [
      ('controller', AvatarMaterial.fluffy, AvatarState.thinking, 47, 48, 158),
      ('watering-can', AvatarMaterial.glass, AvatarState.blocked, 48, 55, 118),
    ]) {
      final image = await renderAvatarImage(
        definition: getAvatarExample(id)!,
        material: material,
        state: state,
        time: 2.6,
        stateAge: 2.6,
        motionBlend: const AvatarMotionBlend(
            state: AvatarState.working, stateAge: 2.6, progress: .52),
        view: (yaw: .65, pitch: .26),
        size: 96,
      );
      addTearDown(image.dispose);
      final data = (await image.toByteData())!;
      expect(data.getUint8(4 * (y * 96 + x) + 3), closeTo(alpha, 8),
          reason: '${material.name} alpha at ($x, $y)');
    }
  });

  test('native flat body and marks share coverage during a transition',
      () async {
    // Alpha from the Canvas2D reference at DPR 1, from upstream e10afe4.
    for (final (id, previous, state, progress, x, y, alpha) in [
      ('shield', AvatarState.working, AvatarState.thinking, .52, 46, 48, 64),
      ('cat', AvatarState.working, AvatarState.blocked, .49, 50, 46, 64),
      ('book', AvatarState.working, AvatarState.blocked, .52, 48, 51, 192),
      ('rocket', AvatarState.idle, AvatarState.blocked, .52, 48, 47, 64),
    ]) {
      final image = await renderAvatarImage(
        definition: avatarGallery.firstWhere((avatar) => avatar.id == id),
        state: state,
        time: 2.6,
        stateAge: 2.6,
        motionBlend: AvatarMotionBlend(
          state: previous,
          stateAge: 2.6,
          progress: progress,
        ),
        view: (yaw: .65, pitch: .26),
        size: 96,
      );
      addTearDown(image.dispose);
      final data = (await image.toByteData())!;
      expect(data.getUint8(4 * (y * 96 + x) + 3), closeTo(alpha, 2),
          reason: '$id ${state.name} alpha at ($x, $y)');
    }
  });

  // Canvas2D and the standalone SVG at DPR 1, from upstream e10afe4.
  // The first circle crosses the shrinking body's edge. The second grows
  // after the body disappears.
  const markOnlySamples = [
    (.63, 47, 48, 64),
    (.7, 47, 47, 128),
    (.7, 47, 49, 128),
    (.72, 45, 46, 0),
    (.73, 44, 48, 192),
    (.8, 43, 45, 128),
    (.9, 43, 43, 192),
    (1.0, 47, 45, 64),
  ];
  for (final (phase, width, offset, samples, still) in [
    (
      'overlapping the body',
      80.0,
      const Offset(-60, -60),
      [
        (.485, 47, 50, 128),
        (.49, 47, 49, 64),
        (.495, 47, 49, 255),
        (.51, 47, 49, 128),
        (.52, 47, 48, 128),
      ],
      false,
    ),
    (
      'after the body disappears',
      8.0,
      const Offset(-5, -5),
      markOnlySamples,
      false
    ),
    ('in a thumbnail', 8.0, const Offset(-5, -5), markOnlySamples, true),
  ]) {
    test('native custom capsules match coverage $phase', () async {
      final mark = AvatarMarkDefinition(
        id: 'custom',
        builder: (_) => [
          AvatarMarkPart.capsule(width: width, height: width, offset: offset),
        ],
      );
      final state = AvatarStateDefinition(
        id: 'custom',
        builder: (context) => context.base..showMark(mark),
      );
      for (final (progress, x, y, alpha) in samples) {
        final image = await renderAvatarImage(
          definition: getAvatarExample('mug')!,
          state: state,
          time: 2.6,
          stateAge: 2.6,
          motionBlend: AvatarMotionBlend(
              state: AvatarState.idle, stateAge: 2.6, progress: progress),
          view: (yaw: .65, pitch: .26),
          size: 96,
          still: still,
        );
        addTearDown(image.dispose);
        final data = (await image.toByteData())!;
        expect(data.getUint8(4 * (y * 96 + x) + 3), closeTo(alpha, 2),
            reason: 'progress $progress at ($x, $y)');
      }
    });
  }

  test('native celebration ribbons share coverage without the body', () async {
    // Canvas2D at DPR 1 from upstream e10afe4. The old mark is still
    // visible, but the body is fully replaced at this blend progress.
    for (final material in AvatarMaterial.values) {
      for (final previous in [AvatarState.thinking, AvatarState.blocked]) {
        final image = await renderAvatarImage(
          definition: getAvatarExample('mug')!,
          state: AvatarState.done,
          material: material,
          time: 1.1,
          stateAge: 1.1,
          motionBlend:
              AvatarMotionBlend(state: previous, stateAge: .6, progress: .35),
          view: (yaw: .65, pitch: .26),
          size: 96,
        );
        addTearDown(image.dispose);
        final data = (await image.toByteData())!;
        for (final (x, y, alpha) in [(17, 89, 255), (45, 73, 192)]) {
          expect(data.getUint8(4 * (y * 96 + x) + 3), closeTo(alpha, 2),
              reason: '${material.name} ${previous.name} alpha at ($x, $y)');
        }
      }
    }
  });

  test('native animated flat marks use Canvas2D edge coverage', () async {
    final mug = getAvatarExample('mug')!;
    // SwiftShader Canvas2D at DPR 1 from upstream e10afe4.
    for (final (state, time, edges) in [
      (AvatarState.thinking, .6, [(24, 46, 128), (44, 53, 128), (26, 34, 64)]),
      (AvatarState.blocked, 1.2, [(54, 73, 128), (42, 29, 192), (48, 62, 64)]),
    ]) {
      final image = await renderAvatarImage(
        definition: mug,
        state: state,
        time: time,
        stateAge: time,
        view: (yaw: .65, pitch: .26),
        size: 96,
      );
      addTearDown(image.dispose);
      final data = (await image.toByteData())!;
      for (final (x, y, alpha) in edges) {
        expect(data.getUint8(4 * (y * 96 + x) + 3), closeTo(alpha, 2),
            reason: '${state.name} alpha at ($x, $y)');
      }
    }
  });

  test('native thumbnails sample the edges of built-in state marks', () async {
    // SVG from upstream e10afe4, rasterized in Chrome at DPR 1.
    final mug = getAvatarExample('mug')!;
    for (final (state, size, edges) in [
      (AvatarState.thinking, 48, [(26, 27, 128), (31, 27, 64), (12, 27, 191)]),
      (AvatarState.blocked, 96, [(54, 73, 128), (51, 63, 128), (54, 29, 191)]),
    ]) {
      final image = await renderAvatarImage(
        definition: mug,
        color: avatarGalleryColors[mug.id]!,
        still: true,
        state: state,
        view: (yaw: .65, pitch: .26),
        size: size,
      );
      addTearDown(image.dispose);
      final data = (await image.toByteData())!;
      for (final (x, y, alpha) in edges) {
        expect(data.getUint8(4 * (y * size + x) + 3), closeTo(alpha, 2),
            reason: '${state.name} alpha at ($x, $y)');
      }
    }
  });

  test('flat sample centers cover the rim and handle like the reference',
      () async {
    final image = await renderAvatarImage(
      definition: getAvatarExample('mug')!,
      size: 96,
      view: (yaw: .65, pitch: 0),
      time: 1.25,
      stateAge: 1.25,
    );
    addTearDown(image.dispose);
    final actual = (await image.toByteData())!;
    // SwiftShader Canvas2D at DPR 1 from upstream e10afe4. Check both sides
    // of the rim as well as the inside and outside edges of the handle.
    const edge = [
      (32, 15, 192),
      (59, 17, 255),
      (74, 38, 128),
      (78, 40, 0),
      (73, 49, 64),
      (82, 57, 64),
      (79, 63, 255),
    ];
    for (final (x, y, alpha) in edge) {
      expect(actual.getUint8(4 * (y * 96 + x) + 3), closeTo(alpha, 2),
          reason: 'alpha at ($x, $y)');
    }
  });

  test('native ribbons resolve coverage on the reference sample grid',
      () async {
    final mug = getAvatarExample('mug')!;
    final image = await renderAvatarImage(
      definition: mug,
      material: AvatarMaterial.glass,
      color: avatarGalleryColors[mug.id]!,
      state: AvatarState.done,
      mood: AvatarMood.happy,
      view: (yaw: .65, pitch: .26),
      time: 2,
      stateAge: 2,
      size: 96,
    );
    addTearDown(image.dispose);
    final data = (await image.toByteData())!;
    const edges = [
      (82, 63, 255),
      (51, 84, 128),
      (20, 85, 128),
      (50, 83, 128),
      (80, 64, 255),
      (58, 84, 128),
    ];
    final error = edges.fold(0, (sum, edge) {
      final (x, y, expected) = edge;
      return sum + (data.getUint8((y * 96 + x) * 4 + 3) - expected).abs();
    });
    expect(error, lessThan(520));
  });

  test('native ribbon polygons share coverage within each layer', () async {
    final mug = getAvatarExample('mug')!;
    // Alpha from the Canvas2D reference at DPR 1, from upstream e10afe4.
    for (final (state, time, samples) in [
      (AvatarState.working, 2.6, [(3, 34, 64), (2, 62, 128), (10, 52, 192)]),
      (AvatarState.done, 1.1, [(38, 0, 128), (76, 20, 64), (79, 36, 128)]),
    ]) {
      final image = await renderAvatarImage(
        definition: mug,
        material: AvatarMaterial.glass,
        state: state,
        time: time,
        stateAge: time,
        view: (yaw: .65, pitch: .26),
        size: 96,
      );
      addTearDown(image.dispose);
      final data = (await image.toByteData())!;
      for (final (x, y, expected) in samples) {
        expect(data.getUint8((y * 96 + x) * 4 + 3), closeTo(expected, 2),
            reason: '${state.name} alpha at ($x, $y)');
      }
    }
  });

  test('native flat exports share coverage between the body and ribbons',
      () async {
    // Canvas2D at DPR 1, from upstream e10afe4. The front ribbon meets the
    // silhouette at (69, 37) and the back ribbon at (74, 69).
    final mug = getAvatarExample('mug')!;
    for (final (state, time, samples) in [
      (AvatarState.working, 2.6, [(74, 69, 128), (0, 48, 255)]),
      (AvatarState.done, 1.1, [(69, 37, 255), (45, 11, 192), (75, 13, 255)]),
    ]) {
      final image = await renderAvatarImage(
        definition: mug,
        state: state,
        time: time,
        stateAge: time,
        view: (yaw: .65, pitch: .26),
        size: 96,
      );
      addTearDown(image.dispose);
      final data = (await image.toByteData())!;
      for (final (x, y, expected) in samples) {
        expect(data.getUint8((y * 96 + x) * 4 + 3), closeTo(expected, 2),
            reason: '${state.name} alpha at ($x, $y)');
      }
    }
  });

  test('native flat slices match subpixel coverage away from ribbons',
      () async {
    // These pixels touch the mug silhouette in the 96 px Canvas2D reference.
    final image = await renderAvatarImage(
      definition: getAvatarExample('mug')!,
      state: AvatarState.done,
      time: 1.1,
      stateAge: 1.1,
      view: (yaw: .65, pitch: .26),
      size: 96,
    );
    addTearDown(image.dispose);
    final data = (await image.toByteData())!;
    for (final (x, y, expected) in [(24, 13, 64), (28, 84, 192)]) {
      expect(data.getUint8((y * 96 + x) * 4 + 3), closeTo(expected, 2),
          reason: 'silhouette alpha at ($x, $y)');
    }
  });

  test('glass and fluffy share ribbon coverage in cropped exports', () async {
    final mug = getAvatarExample('mug')!;
    // The viewport starts at pixel (45, 54) in the 96 px Canvas2D reference.
    const scale = .96;
    for (final (material, pixelRatio, coatAlpha) in [
      (AvatarMaterial.glass, 1.0, 128),
      (AvatarMaterial.glass, 2.0, 128),
      (AvatarMaterial.fluffy, 1.0, 138),
      (AvatarMaterial.fluffy, 2.0, 138),
    ]) {
      final image = await renderAvatarImage(
        definition: mug,
        material: material,
        state: AvatarState.done,
        time: 1.1,
        stateAge: 1.1,
        view: (yaw: .65, pitch: .26),
        size: 44 ~/ pixelRatio,
        pixelRatio: pixelRatio,
        viewBox:
            const Rect.fromLTWH(45 / scale, 54 / scale, 44 / scale, 44 / scale),
      );
      addTearDown(image.dispose);
      final data = (await image.toByteData())!;
      for (final (x, y, expected) in [(20, 33, 192), (24, 17, coatAlpha)]) {
        expect(data.getUint8((y * 44 + x) * 4 + 3), closeTo(expected, 3),
            reason: '${material.name} at ${pixelRatio}x, alpha at ($x, $y)');
      }
    }
  });

  test('glass export matches the reference clipped texture quad', () async {
    // SwiftShader and Canvas2D at DPR 1, from upstream e10afe4.
    for (final (id, x, y, expected) in [
      ('shield', 22, 13, [145, 153, 156, 156]),
      ('egg', 35, 79, [41, 42, 42, 52]),
    ]) {
      final image = await renderAvatarImage(
          definition: avatarGallery.firstWhere((avatar) => avatar.id == id),
          material: AvatarMaterial.glass,
          color: avatarGalleryColors[id]!,
          state: AvatarState.working,
          stateAge: .5,
          time: .5,
          view: (yaw: .65, pitch: .26),
          size: 96);
      addTearDown(image.dispose);
      final bytes = (await image.toByteData())!;
      final pixel = 4 * (96 * y + x);
      for (var channel = 0; channel < 4; channel++) {
        expect(bytes.getUint8(pixel + channel), closeTo(expected[channel], 2),
            reason: '$id channel $channel');
      }
    }
  });

  test('retina exports keep reference coverage at fractional material edges',
      () async {
    // SwiftShader Canvas2D at DPR 2 from upstream e10afe4.
    for (final (id, material, state, time, size, view, samples) in [
      (
        'watering-can',
        AvatarMaterial.flat,
        AvatarState.idle,
        .37,
        72,
        (yaw: .2, pitch: .1),
        [
          (23, 46, [255, 108, 28, 64]),
          (108, 109, [255, 106, 26, 128])
        ],
      ),
      (
        'watering-can',
        AvatarMaterial.glass,
        AvatarState.working,
        2.6,
        96,
        (yaw: .2, pitch: .1),
        [
          (38, 60, [110, 84, 61, 79]),
          (65, 114, [173, 132, 105, 112])
        ],
      ),
      (
        'rocket',
        AvatarMaterial.fluffy,
        AvatarState.idle,
        .37,
        72,
        (yaw: -.8, pitch: .1),
        [
          (67, 12, [255, 160, 122, 67]),
          (37, 116, [219, 89, 20, 63])
        ],
      ),
    ]) {
      final definition = getAvatarExample(id) ??
          avatarGallery.firstWhere((avatar) => avatar.id == id);
      final image = await renderAvatarImage(
        definition: definition,
        material: material,
        state: state,
        time: time,
        stateAge: time,
        view: view,
        size: size,
        pixelRatio: 2,
      );
      addTearDown(image.dispose);
      expect(image.width, size * 2);
      final data =
          (await image.toByteData(format: ImageByteFormat.rawStraightRgba))!;
      for (final (x, y, rgba) in samples) {
        final start = 4 * (y * image.width + x);
        for (final (channel, value) in rgba.indexed) {
          expect(data.getUint8(start + channel), closeTo(value, 3),
              reason: '$id / ${material.name} at ($x, $y), channel $channel');
        }
      }
    }
  });

  test('glass switches atlas resolution at 1.4 physical pixels per unit',
      () async {
    // Straight RGBA samples from the upstream Barbell, using SwiftShader.
    // Each ray misses or changes color substantially with the other atlas.
    for (final (size, pixelRatio, x, y, expected) in [
      (139, 1.0, 38, 38, [242, 206, 186, 240]),
      (140, 1.0, 85, 35, [227, 188, 162, 242]),
      (70, 2.0, 85, 35, [227, 188, 162, 242]),
    ]) {
      final image = await renderAvatarImage(
        definition: getAvatarExample('barbell')!,
        material: AvatarMaterial.glass,
        state: AvatarState.idle,
        time: 1.25,
        stateAge: 1.25,
        view: (yaw: 1.2, pitch: .21),
        size: size,
        pixelRatio: pixelRatio,
      );
      addTearDown(image.dispose);
      final data =
          (await image.toByteData(format: ImageByteFormat.rawStraightRgba))!;
      final offset = 4 * (y * image.width + x);
      for (final (channel, value) in expected.indexed) {
        expect(data.getUint8(offset + channel), closeTo(value, 2),
            reason: '$size at ${pixelRatio}x, channel $channel');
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
    // Captured from upstream e10afe4 using liveFrame and paintCanvas at DPR 1
    // with SwiftShader, the reference for the native distance-field sampler.
    final reference = gzip.decode(
        File('test/fixtures/reference_barbell_glass_192.rgba.gz')
            .readAsBytesSync());
    final straight =
        (await image.toByteData(format: ImageByteFormat.rawStraightRgba))!;
    _expectRasterNear(straight, reference,
        minAlphaOverlap: .998, maxColorError: .35, label: 'barbell / glass');

    final rgba = (await image.toByteData(format: ImageByteFormat.rawRgba))!;

    // Premultiplied RGBA at the refracted edge of the barbell.
    const referencePixel = [17, 12, 9, 25];
    const pixel = 4 * (69 * 192 + 116);
    for (var channel = 0; channel < referencePixel.length; channel++) {
      expect(
          rgba.getUint8(pixel + channel), closeTo(referencePixel[channel], 3),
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

// Both inputs use straight RGBA. Weight color error only where both renders
// have coverage so invisible pixels cannot dominate the comparison.
void _expectRasterNear(ByteData actual, List<int> expected,
    {required double minAlphaOverlap,
    required double maxColorError,
    required String label}) {
  expect(actual.lengthInBytes, expected.length, reason: label);
  var sharedAlpha = 0;
  var unionAlpha = 0;
  var weightedError = 0;
  for (var i = 0; i < expected.length; i += 4) {
    final expectedAlpha = expected[i + 3];
    final actualAlpha = actual.getUint8(i + 3);
    final shared = math.min(expectedAlpha, actualAlpha);
    sharedAlpha += shared;
    unionAlpha += math.max(expectedAlpha, actualAlpha);
    for (var channel = 0; channel < 3; channel++) {
      weightedError +=
          shared * (expected[i + channel] - actual.getUint8(i + channel)).abs();
    }
  }
  expect(sharedAlpha / unionAlpha, greaterThan(minAlphaOverlap), reason: label);
  expect(weightedError / (3 * sharedAlpha), lessThan(maxColorError),
      reason: label);
}
