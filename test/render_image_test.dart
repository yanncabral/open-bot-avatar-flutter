import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_bot_avatar/open_bot_avatar.dart';
import 'package:open_bot_avatar/src/flat_canvas_stub.dart'
    if (dart.library.js_interop) 'package:open_bot_avatar/src/flat_canvas_web.dart';
import 'package:open_bot_avatar/src/flat_resolve.dart';
import 'package:open_bot_avatar/src/painter.dart';
import 'package:open_bot_avatar/src/render_resources.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Web sockets retain the sampled stroke coverage', () {
    final alpha = rasterizeEyeSocket(
      96,
      const Rect.fromLTWH(22.1, 26.8, 13.4, 11.7),
      .8,
      outline: 'M24.63 35.97Q28.8 29.33 32.97 35.97',
      strokeWidth: 2.53,
      padding: 3.8,
    );
    expect(alpha, isNotNull);
    // The reference reads these edge pixels from a software Canvas2D tile.
    expect(alpha![48 * 96 + 33], closeTo(177, 2));
    expect(alpha[47 * 96 + 61], closeTo(112, 2));
  }, skip: !kIsWeb);

  test('Web fluffy export samples the coat in its fitted frame', () async {
    final shield = avatarGallery.firstWhere((avatar) => avatar.id == 'shield');
    final image = await renderAvatarImage(
      definition: shield,
      material: AvatarMaterial.fluffy,
      color: avatarGalleryColors[shield.id]!,
      view: (yaw: 0, pitch: 0),
      time: .5,
      stateAge: .5,
      size: 96,
    );
    addTearDown(image.dispose);
    final pixels = (await image.toByteData())!;
    // Upstream Canvas2D coverage at DPR 1 with the Shield’s front view.
    // Allow the observed difference between hardware and SwiftShader.
    for (final (x, y, alpha) in [(83, 28, 238), (83, 40, 232), (12, 43, 174)]) {
      expect(pixels.getUint8(4 * (y * 96 + x) + 3), closeTo(alpha, 3));
    }
  }, skip: !kIsWeb);

  test('material mark capture keeps the cancelled root transform', () async {
    final definition = getAvatarExample('mug')!;
    final geometry = AvatarGeometry(definition);
    final pose = computeAvatarPose(
      avatarId: definition.id,
      state: AvatarState.thinking,
      view: (yaw: .65, pitch: .26),
      time: 2,
      stateAge: 2,
    );
    final frame = ValueNotifier(AvatarFrame(pose, 2, false));
    addTearDown(frame.dispose);
    final recorder = PictureRecorder();
    Canvas(recorder).drawColor(const Color(0xffffffff), BlendMode.src);
    final picture = recorder.endRecording();
    addTearDown(picture.dispose);
    final sprite = await picture.toImage(4, 4);
    addTearDown(sprite.dispose);
    final marks =
        frame.value.layoutMarks(geometry.volume(6).bounds, geometry.seed);
    final capture = FlatCanvasFrame.capture(
      AvatarPainter(
        geometry: geometry,
        frame: frame,
        depth: 6,
        material: AvatarMaterial.fluffy,
        color: avatarDefaultColor,
        eyeColor: avatarDefaultEyeColor,
        markImages: {
          for (final mark in marks)
            mark.part.capsule!: (image: sprite, bounds: mark.part.capsule!),
        },
      ),
      96,
    );
    addTearDown(capture.disposeImages);
    final bitmaps = capture.draws.where((draw) => draw.bitmap != null);
    expect(bitmaps, hasLength(3));
    for (final draw in bitmaps) {
      expect(draw.transform.b, isNot(0));
      expect(draw.transform.b, closeTo(0, 1e-14));
    }
  });

  test('a rectangular avatar aligns flat samples to output pixels', () async {
    final resolver = await FlatBodyResolver.load();
    expect(resolver, isNotNull);
    final geometry = AvatarGeometry(getAvatarExample('mug')!);
    final frame = ValueNotifier(AvatarFrame(AvatarPose(yaw: .65), 0, false));
    addTearDown(frame.dispose);

    Future<Uint8List> capture(
        {required bool padded, required bool live}) async {
      final recorder = PictureRecorder();
      final canvas = Canvas(recorder);
      if (!padded) canvas.translate(.5, 0);
      final cache = FlatBodyBitmapCache();
      AvatarPainter(
        geometry: geometry,
        frame: frame,
        color: avatarDefaultColor,
        eyeColor: avatarDefaultEyeColor,
        depth: 6,
        material: AvatarMaterial.flat,
        retainLiveView: live,
        flatResolver: resolver,
        flatBitmapCache: cache,
        flatPixelPhase: padded ? Offset.zero : const Offset(.5, 0),
      ).paint(canvas, padded ? const Size(101, 100) : const Size.square(100));
      final picture = recorder.endRecording();
      final image = await picture.toImage(101, 100);
      try {
        return (await image.toByteData())!.buffer.asUint8List();
      } finally {
        image.dispose();
        picture.dispose();
        cache.clear();
      }
    }

    for (final live in [false, true]) {
      expect(await capture(padded: true, live: live),
          await capture(padded: false, live: live));
    }
  });

  test('flat rasterization preserves partial coverage at an eye edge',
      () async {
    final image = await renderAvatarImage(
      definition: getAvatarExample('mug')!,
      size: 96,
      color: avatarGalleryColors['mug']!,
      time: 1.25,
      stateAge: 1.25,
      view: (yaw: .65, pitch: 0),
    );
    addTearDown(image.dispose);
    final rgba = (await image.toByteData())!;
    const pixel = 4 * (35 * 96 + 54);
    // SwiftShader covers three of four eye samples at this grazing corner.
    // Canvas2D also uses other partial-coverage values on different drivers.
    for (var channel = 0; channel < 3; channel++) {
      expect(
          rgba.getUint8(pixel + channel),
          kIsWeb
              ? anyOf(closeTo(77, 3), closeTo(99, 8), closeTo(133, 5))
              : closeTo(77, 3));
    }
    expect(rgba.getUint8(pixel + 3), 255);
  });

  test('Web ribbons match across materials in default and cropped exports',
      () async {
    final definition = getAvatarExample('mug')!;
    Future<List<int>> ribbonAlpha(
        AvatarMaterial material, Rect? viewBox) async {
      final image = await renderAvatarImage(
        definition: definition,
        material: material,
        state: AvatarState.done,
        view: (yaw: .65, pitch: .26),
        time: 2,
        stateAge: 2,
        size: 96,
        viewBox: viewBox,
        color: avatarGalleryColors[definition.id]!,
      );
      try {
        final rgba = (await image.toByteData())!;
        // These pixels touch the ribbons outside the body and its shadow.
        return [
          for (final (x, y) in [(26, 3), (8, 63), (19, 90), (58, 95)])
            rgba.getUint8(4 * (y * 96 + x - (viewBox == null ? 0 : 2)) + 3),
        ];
      } finally {
        image.dispose();
      }
    }

    for (final box in [null, const Rect.fromLTWH(200 / 96, 4, 100, 92)]) {
      final expected = await ribbonAlpha(AvatarMaterial.flat, box);
      expect(expected.any((alpha) => alpha > 0 && alpha < 255), isTrue);
      for (final material in [AvatarMaterial.glass, AvatarMaterial.fluffy]) {
        final actual = await ribbonAlpha(material, box);
        if (box == null) {
          expect(actual, expected, reason: material.name);
        } else {
          for (var i = 0; i < expected.length; i++) {
            expect(actual[i], closeTo(expected[i], 4),
                reason: '${material.name}, cropped ribbon sample $i');
          }
          expect(actual.last, 0);
        }
      }
    }
  }, skip: !kIsWeb);

  for (final material in AvatarMaterial.values) {
    test('${material.name} shades equivalent Display P3 and sRGB colors',
        () async {
      const p3 = Color.from(
          alpha: 1,
          red: .75,
          green: .2,
          blue: .5,
          colorSpace: ColorSpace.displayP3);
      const srgb = Color.from(
          alpha: 1,
          red: .816751635887,
          green: .115062329491,
          blue: .508733677795);
      final definition = getAvatarExample('mug')!;
      Future<Uint8List> raster(Color color) async {
        final image = await renderAvatarImage(
          definition: definition,
          material: material,
          color: color,
          eyeColor: color,
          reducedMotion: true,
          size: 48,
        );
        try {
          return (await image.toByteData())!.buffer.asUint8List();
        } finally {
          image.dispose();
        }
      }

      final wide = await raster(p3);
      final standard = await raster(srgb);
      expect(wide.any((byte) => byte != 0), isTrue);
      expect(wide, standard, reason: material.name);
    });
  }

  test('fractional depth uses the same half-unit steps in every export',
      () async {
    final definition = getAvatarExample('mug')!;
    for (final (requested, effective) in [(6.24, 6.0), (6.25, 6.5)]) {
      expect(
        renderAvatarSvg(definition: definition, depth: requested),
        renderAvatarSvg(definition: definition, depth: effective),
      );
    }
    final shallowGlass = await renderAvatarImage(
      definition: definition,
      material: AvatarMaterial.glass,
      depth: .24,
      reducedMotion: true,
    );
    addTearDown(shallowGlass.dispose);
    final flat = await renderAvatarImage(
      definition: definition,
      depth: 0,
      reducedMotion: true,
    );
    addTearDown(flat.dispose);
    expect((await shallowGlass.toByteData())!.buffer.asUint8List(),
        (await flat.toByteData())!.buffer.asUint8List());
    expect(
      avatarExtent(definition, material: AvatarMaterial.glass, depth: .24),
      avatarExtent(definition, depth: 0).inflate(3),
    );
  });

  test('a flat thumbnail keeps slice detail at a small output size', () async {
    final definition = getAvatarExample('mug')!;
    final pose = AvatarPose(yaw: 1.15, pitch: .3);
    final thumbnail = await renderAvatarImage(
        definition: definition, pose: pose, size: 48, depth: 14, still: true);
    addTearDown(thumbnail.dispose);
    final live = await renderAvatarImage(
        definition: definition,
        pose: pose,
        size: 48,
        depth: 14,
        reducedMotion: true);
    addTearDown(live.dispose);
    final thumbBytes = (await thumbnail.toByteData())!.buffer.asUint8List();
    final liveBytes = (await live.toByteData())!.buffer.asUint8List();
    expect(thumbBytes, isNot(orderedEquals(liveBytes)));
  });

  test('flat image export preserves through-holes and the eyes', () async {
    final image = await renderAvatarImage(
      definition: getAvatarExample('mug')!,
      size: 100,
      pose: AvatarPose(yaw: 0, pitch: 0),
    );
    addTearDown(image.dispose);
    final pixels = (await image.toByteData(format: ImageByteFormat.rawRgba))!;
    int channel(int x, int y, int channel) =>
        pixels.getUint8((y * image.width + x) * 4 + channel);
    expect(channel(75, 53, 3), 0);
    expect(channel(82, 53, 3), 255);
    expect(channel(34, 49, 0), lessThan(40));
  });

  test('live flat composition preserves the mug handle cutout', () async {
    final frame =
        ValueNotifier(AvatarFrame(AvatarPose(yaw: 0, pitch: 0), 0, false));
    addTearDown(frame.dispose);
    final painter = AvatarPainter(
      geometry: AvatarGeometry(getAvatarExample('mug')!),
      frame: frame,
      color: const Color(0xffff6a1a),
      eyeColor: const Color(0xff151515),
      depth: 6,
      material: AvatarMaterial.flat,
    );
    final recorder = PictureRecorder();
    painter.paint(Canvas(recorder), const Size.square(100));
    final picture = recorder.endRecording();
    addTearDown(picture.dispose);
    final image = await picture.toImage(100, 100);
    addTearDown(image.dispose);
    final pixels = (await image.toByteData(format: ImageByteFormat.rawRgba))!;
    expect(pixels.getUint8((53 * 100 + 75) * 4 + 3), 0);
    expect(pixels.getUint8((53 * 100 + 82) * 4 + 3), 255);
  });

  for (final depth in [6.0, 0.0]) {
    test(
        'live flat projection holds during small turns while root motion paints at depth $depth',
        () async {
      final frame = ValueNotifier(AvatarFrame(AvatarPose(), 0, false));
      addTearDown(frame.dispose);
      final cache = FlatBodyBitmapCache();
      addTearDown(cache.clear);
      final resolver = (await FlatBodyResolver.load())!;
      final painter = AvatarPainter(
        geometry: AvatarGeometry(getAvatarExample('mug')!),
        frame: frame,
        color: const Color(0xffff6a1a),
        eyeColor: const Color(0xff151515),
        depth: depth,
        material: AvatarMaterial.flat,
        retainLiveView: true,
        flatResolver: resolver,
        flatBitmapCache: cache,
      );

      Future<Uint8List> paint(AvatarPose pose) async {
        frame.value = AvatarFrame(pose, 0, false);
        final recorder = PictureRecorder();
        painter.paint(Canvas(recorder), const Size.square(100));
        final picture = recorder.endRecording();
        final image = await picture.toImage(100, 100);
        try {
          return (await image.toByteData())!.buffer.asUint8List();
        } finally {
          image.dispose();
          picture.dispose();
        }
      }

      var renderedTextures = 0;
      final previous = Image.onCreate;
      Image.onCreate = (image) {
        if (image.width != 100 || image.height != 100) renderedTextures++;
        previous?.call(image);
      };
      addTearDown(() => Image.onCreate = previous);

      final initial = await paint(AvatarPose(yaw: .4));
      expect(renderedTextures, 2);
      expect(await paint(AvatarPose(yaw: .41)), orderedEquals(initial));
      expect(await paint(AvatarPose(yaw: .41, lift: .004)),
          orderedEquals(initial));
      expect(
          await paint(
              AvatarPose(yaw: .41, blink: .0001, gaze: const Offset(.0001, 0))),
          orderedEquals(initial));
      expect(renderedTextures, 2);
      final lifted = await paint(AvatarPose(yaw: .41, lift: 5));
      const rowBytes = 100 * 4;
      expect(lifted.sublist(5 * rowBytes),
          orderedEquals(initial.sublist(0, 95 * rowBytes)));
      expect(await paint(AvatarPose(yaw: .41, roll: 10, sx: 1.1, sy: .9)),
          isNot(orderedEquals(initial)));
      expect(renderedTextures, 2);
      expect(await paint(AvatarPose(yaw: .7)), isNot(orderedEquals(initial)));
      expect(await paint(AvatarPose(yaw: .4, blink: .5)),
          isNot(orderedEquals(initial)));
      if (depth == 0) {
        await paint(AvatarPose(yaw: .4));
        final texturesBeforeTurn = renderedTextures;
        // Moves under .6 px using only the actual flat outline, but over
        // .6 px with the nominal depth-zero extent used by the reference.
        expect(
            await paint(AvatarPose(yaw: .428)), isNot(orderedEquals(initial)));
        expect(renderedTextures, texturesBeforeTurn + 2);
      }
    });
  }

  test('live fluffy bitmap uses the reference root translation precision',
      () async {
    final body = await decodeRenderPixels(
        Uint8List.fromList([255, 0, 0, 255, 0, 0, 255, 255]), 1, 2);
    addTearDown(body.dispose);
    final frame = ValueNotifier(AvatarFrame(AvatarPose(), 0, false));
    addTearDown(frame.dispose);
    final painter = AvatarPainter(
      geometry: AvatarGeometry(getAvatarExample('mug')!),
      frame: frame,
      color: const Color(0xffff641e),
      eyeColor: const Color(0xff151515),
      depth: 6,
      material: AvatarMaterial.fluffy,
      retainLiveView: true,
      bodyImage: (image: body, bounds: const Rect.fromLTWH(30, 30, 40, 2)),
    );

    Future<Uint8List> paint(double lift) async {
      frame.value = AvatarFrame(AvatarPose(lift: lift), 0, false);
      final recorder = PictureRecorder();
      painter.paint(Canvas(recorder), const Size.square(100));
      final picture = recorder.endRecording();
      final image = await picture.toImage(100, 100);
      try {
        return (await image.toByteData())!.buffer.asUint8List();
      } finally {
        image.dispose();
        picture.dispose();
      }
    }

    expect(await paint(.504), orderedEquals(await paint(.5)));
    expect(await paint(.5), isNot(orderedEquals(await paint(1))));
  });

  test('axis-aligned clipped textures retain fractional sampling', () async {
    final bytes = Uint8List(8 * 8 * 4);
    for (var i = 0; i < 64; i++) {
      bytes.setRange(
          i * 4, i * 4 + 4, [(i & 1) * 255, (i >> 3 & 1) * 255, 0, 255]);
    }
    final source = await decodeRenderPixels(bytes, 8, 8);
    addTearDown(source.dispose);
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    const bounds = Rect.fromLTWH(-1.03125, 1.25, 13.5, 13.5);
    const viewport = Rect.fromLTWH(0, 0, 16, 16);
    final paint = Paint()..filterQuality = FilterQuality.low;
    if (!drawMaterialQuad(canvas, source, bounds, viewport, paint)) {
      canvas.drawImageRect(
          source, const Rect.fromLTWH(0, 0, 8, 8), bounds, paint);
    }
    final picture = recorder.endRecording();
    addTearDown(picture.dispose);
    final image = await picture.toImage(16, 16);
    addTearDown(image.dispose);
    final rgba = (await image.toByteData())!;
    // Red channel from the matching clipped Canvas2D rectangle in Chrome.
    final row = [for (var x = 0; x < 6; x++) rgba.getUint8(4 * (4 * 16 + x))];
    expect(row, [104, 255, 104, 47, 198, 161]);
  }, skip: kIsWeb);

  test('decodes and paints premultiplied pixels without darkening the edge',
      () async {
    final pixels = Uint8List.fromList([64, 32, 16, 128, 255, 106, 26, 255]);
    final image = await decodeRenderPixels(pixels, 2, 1);
    addTearDown(image.dispose);
    final rgba = (await image.toByteData(format: ImageByteFormat.rawRgba))!;
    expect(rgba.buffer.asUint8List(), orderedEquals(pixels));

    final recorder = PictureRecorder();
    Canvas(recorder).drawImage(image, Offset.zero, Paint());
    final picture = recorder.endRecording();
    addTearDown(picture.dispose);
    final composed = await picture.toImage(2, 1);
    addTearDown(composed.dispose);
    final actual =
        (await composed.toByteData(format: ImageByteFormat.rawRgba))!;
    expect(actual.buffer.asUint8List(), orderedEquals(pixels));
  });

  test('Web Canvas2D keeps premultiplied material pixels through upload',
      () async {
    final pixels = Uint8List.fromList([100, 40, 20, 128]);
    final source = await decodeRenderPixels(pixels, 1, 1);
    addTearDown(source.dispose);
    final frame = ValueNotifier(AvatarFrame(AvatarPose(), 0, false));
    addTearDown(frame.dispose);
    final capture = FlatCanvasFrame.capture(
      AvatarPainter(
        geometry: AvatarGeometry(getAvatarExample('mug')!),
        frame: frame,
        color: avatarDefaultColor,
        eyeColor: avatarDefaultEyeColor,
        depth: 6,
        material: AvatarMaterial.fluffy,
        bodyImage: (image: source, bounds: const Rect.fromLTWH(30, 30, 40, 40)),
      ),
      100,
    );
    addTearDown(capture.disposeImages);
    final image =
        await rasterizeMaterialCanvas(capture, 100, 1, origin: Offset.zero);
    expect(image, isNotNull);
    addTearDown(image!.dispose);
    final rgba = (await image.toByteData())!.buffer.asUint8List();
    const offset = 4 * (50 * 100 + 50);
    expect(rgba.sublist(offset, offset + 4), pixels);
  }, skip: !kIsWeb);

  test('exports interrupted animator transitions in each material', () async {
    final definition = getAvatarExample('mug')!;
    final animator = AvatarAnimator()
      ..step(now: 0, state: AvatarState.done)
      ..step(now: .2, state: AvatarState.working, mood: AvatarMood.happy)
      ..step(now: .31, state: AvatarState.thinking);
    const time = .4;
    final step = animator.step(now: time, state: AvatarState.thinking);
    expect(step.motionBlend?.previous, isNotNull);

    for (final material in AvatarMaterial.values) {
      final fromOptions = await renderAvatarImage(
        definition: definition,
        material: material,
        size: 48,
        time: time,
        state: step.state,
        mood: step.mood,
        stateAge: step.stateAge,
        motionBlend: step.motionBlend,
        lookAt: step.gaze,
        gazeWeight: step.gazeWeight,
      );
      addTearDown(fromOptions.dispose);
      final fromPose = await renderAvatarImage(
        definition: definition,
        material: material,
        size: 48,
        time: time,
        pose: step.poseAt(avatarId: definition.id, time: time),
      );
      addTearDown(fromPose.dispose);
      expect(
        (await fromOptions.toByteData())!.buffer.asUint8List(),
        orderedEquals((await fromPose.toByteData())!.buffer.asUint8List()),
        reason: material.name,
      );
    }
  });

  test('captures a deterministic working frame at a chosen resolution',
      () async {
    final definition = getAvatarExample('mug')!;
    const time = 2.8;
    final pose = computeAvatarPose(
        avatarId: definition.id, state: AvatarState.working, time: time);
    expect(pose.ribbons, greaterThan(0));
    final first = await renderAvatarImage(
        definition: definition, pose: pose, time: time, size: 64);
    addTearDown(first.dispose);
    final second = await renderAvatarImage(
        definition: definition, pose: pose, time: time, size: 64);
    addTearDown(second.dispose);
    expect(first.width, 64);
    expect(first.height, 64);
    final firstBytes = (await first.toByteData())!.buffer.asUint8List();
    final secondBytes = (await second.toByteData())!.buffer.asUint8List();
    expect(firstBytes, orderedEquals(secondBytes));
    expect(firstBytes.any((value) => value != 0), isTrue);
  });

  test('small fluffy exports replace cached sockets when eyes change',
      () async {
    final definition = getAvatarExample('mug')!;
    Future<Uint8List> frame(double blink, Color ink) async {
      final image = await renderAvatarImage(
        definition: definition,
        material: AvatarMaterial.fluffy,
        pose: AvatarPose(yaw: 0, pitch: 0, blink: blink),
        eyeColor: ink,
        size: 64,
      );
      try {
        return (await image.toByteData())!.buffer.asUint8List();
      } finally {
        image.dispose();
      }
    }

    const ink = Color(0xff151515);
    final open = await frame(0, ink);
    expect(await frame(0, ink), orderedEquals(open));
    final changed = await Future.wait([
      frame(1, ink),
      frame(0, const Color(0)),
      frame(0, ink),
    ]);
    expect(changed[0], isNot(orderedEquals(open)));
    expect(changed[1], isNot(orderedEquals(open)));
    expect(changed[2], orderedEquals(open));
  });

  test('small glass exports preserve coverage across the material grid',
      () async {
    final image = await renderAvatarImage(
      definition: getAvatarExample('mug')!,
      material: AvatarMaterial.glass,
      view: (yaw: 0, pitch: 0),
      reducedMotion: true,
      size: 24,
    );
    addTearDown(image.dispose);
    final data = (await image.toByteData(format: ImageByteFormat.rawRgba))!;
    int alpha(int x, int y) => data.getUint8((y * 24 + x) * 4 + 3);

    // Reference at 1x DPR has alpha 203 on the handle and 88 on the top edge.
    expect(alpha(17, 10), closeTo(203, 8));
    expect(alpha(13, 4), closeTo(88, 8));
  });

  for (final still in [false, true]) {
    test('flat slice overlap applies pigment opacity once (still: $still)',
        () async {
      final definition = getAvatarExample('mug')!;
      Future<Uint8List> raster(Color color) async {
        final image = await renderAvatarImage(
          definition: definition,
          size: 96,
          view: (yaw: .65, pitch: .26),
          reducedMotion: true,
          still: still,
          color: color,
          eyeColor: const Color(0),
        );
        try {
          return (await image.toByteData())!.buffer.asUint8List();
        } finally {
          image.dispose();
        }
      }

      final solid = await raster(const Color(0xffff6a1a));
      final faded = await raster(const Color(0x80ff6a1a));
      var largestAlpha = 0;
      for (var i = 3; i < solid.length; i += 4) {
        final alpha = faded[i];
        if (alpha > largestAlpha) largestAlpha = alpha;
        if (kIsWeb) expect(alpha, closeTo(solid[i] * 128 / 255, 1));
      }
      expect(largestAlpha, 128);
      expect(faded[4 * (56 * 96 + 48) + 3], 128);
    });
  }

  for (final material in [AvatarMaterial.glass, AvatarMaterial.fluffy]) {
    test('${material.name} opacity scales the composited image', () async {
      final definition = getAvatarExample('mug')!;
      Future<int> sample(Color color) async {
        final image = await renderAvatarImage(
          definition: definition,
          view: (yaw: 0, pitch: 0),
          reducedMotion: true,
          material: material,
          size: 24,
          color: color,
        );
        try {
          final bytes =
              (await image.toByteData(format: ImageByteFormat.rawRgba))!;
          return bytes.getUint8((12 * 24 + 10) * 4 + 3);
        } finally {
          image.dispose();
        }
      }

      final solid = await sample(const Color(0xffff6a1a));
      final faded = await sample(const Color(0x80ff6a1a));
      expect(solid, greaterThan(30));
      expect(faded, closeTo(solid * 128 / 255, 1));
    });
  }

  test('raster marks retain their pigment and apply opacity once', () async {
    final definition = getAvatarExample('mug')!;
    final mixed = AvatarMarkDefinition(
        id: 'two-shapes',
        builder: (_) => [
              AvatarMarkPart.capsule(
                  width: 13, height: 25, offset: const Offset(-15, 0)),
              AvatarMarkPart.svg('M0 -10L10 0L0 10L-10 0Z',
                  offset: const Offset(15, 0)),
            ]);
    for (final material in [AvatarMaterial.glass, AvatarMaterial.fluffy]) {
      Future<ByteData> pixels(Color color) async {
        final image = await renderAvatarImage(
          definition: definition,
          pose: AvatarPose()..showMark(mixed),
          material: material,
          color: color,
          reducedMotion: true,
          depth: 0,
        );
        try {
          return (await image.toByteData(format: ImageByteFormat.rawRgba))!;
        } finally {
          image.dispose();
        }
      }

      final opaque = await pixels(const Color(0xffff6a1a));
      final faded = await pixels(const Color(0x80ff6a1a));
      for (final x in [35, 65]) {
        final offset = (53 * 100 + x) * 4;
        expect(opaque.getUint8(offset + 3), greaterThan(30));
        for (var channel = 0; channel < 4; channel++) {
          expect(faded.getUint8(offset + channel),
              closeTo(opaque.getUint8(offset + channel) * 128 / 255, 1),
              reason: '${material.name}, x=$x, channel=$channel');
        }
      }
    }
  });

  test('glass mark resolution is independent of repeated outline order',
      () async {
    const path = 'M0 -16L16 0L0 16L-16 0Z';
    final small =
        AvatarMarkPart.svg(path, offset: const Offset(0, -24), scale: .5);
    final large = AvatarMarkPart.svg(path,
        bounds: const Rect.fromLTWH(-20, -24, 40, 48),
        offset: const Offset(0, 20),
        scale: 1.5);

    Future<List<int>> pixels(List<AvatarMarkPart> parts) async {
      final mark = AvatarMarkDefinition(id: 'diamonds', builder: (_) => parts);
      final image = await renderAvatarImage(
        definition: getAvatarExample('mug')!,
        pose: AvatarPose()..showMark(mark),
        material: AvatarMaterial.glass,
        size: 160,
        reducedMotion: true,
      );
      try {
        return (await image.toByteData(format: ImageByteFormat.rawRgba))!
            .buffer
            .asUint8List();
      } finally {
        image.dispose();
      }
    }

    expect(await pixels([small, large]), await pixels([large, small]));
  });

  test('captures a glass mark with no mounted widget or controller', () async {
    final definition = getAvatarExample('mug')!;
    final pose = computeAvatarPose(
        avatarId: definition.id,
        state: AvatarState.blocked,
        reducedMotion: true);
    final image = await renderAvatarImage(
      definition: definition,
      pose: pose,
      reducedMotion: true,
      material: AvatarMaterial.glass,
      size: 64,
    );
    addTearDown(image.dispose);
    final data = (await image.toByteData(format: ImageByteFormat.rawRgba))!;
    int alpha(int x, int y) => data.getUint8((y * 64 + x) * 4 + 3);
    expect(alpha(0, 0), 0);
    expect(alpha(32, 25), inInclusiveRange(30, 245));
    expect(alpha(32, 46), inInclusiveRange(30, 245));
  });

  test(
      'built-in materials shade capsule and SVG marks independently of body depth',
      () async {
    final mark = AvatarMarkDefinition(
        id: 'paired',
        builder: (_) => [
              AvatarMarkPart.capsule(
                  width: 13, height: 25, offset: const Offset(-15, 0)),
              AvatarMarkPart.svg('M0 -10L10 0L0 10L-10 0Z',
                  offset: const Offset(15, 0)),
            ]);
    final state = AvatarStateDefinition(
      id: 'paired',
      builder: (context) => context.base..showMark(mark),
    );
    final definition = getAvatarExample('mug')!;
    Future<ByteData> capture(AvatarMaterial material, double depth) async {
      final image = await renderAvatarImage(
          definition: definition,
          state: state,
          material: material,
          depth: depth,
          reducedMotion: true);
      addTearDown(image.dispose);
      return (await image.toByteData(format: ImageByteFormat.rawRgba))!;
    }

    final flat = await capture(AvatarMaterial.flat, 0);
    for (final material in [AvatarMaterial.fluffy, AvatarMaterial.glass]) {
      final planar = await capture(material, 0);
      final thick = await capture(material, 6);
      expect(planar.buffer.asUint8List(), thick.buffer.asUint8List(),
          reason: material.name);
      for (final x in [35, 65]) {
        final i = (53 * 100 + x) * 4;
        expect(planar.getUint8(i + 3), greaterThan(30), reason: material.name);
        expect(planar.getUint32(i), isNot(flat.getUint32(i)),
            reason: material.name);
      }
    }
  });

  test('small fluffy dots preserve their pigment at translucent edges',
      () async {
    final image = await renderAvatarImage(
      definition: getAvatarExample('mug')!,
      state: AvatarState.thinking,
      material: AvatarMaterial.fluffy,
      reducedMotion: true,
      size: 64,
    );
    addTearDown(image.dispose);
    // Decode the premultiplied channels explicitly so the test uses the
    // same edge pigments on every backend.
    final data = (await image.toByteData(format: ImageByteFormat.rawRgba))!;
    var antialiased = 0;
    for (var i = 0; i < data.lengthInBytes; i += 4) {
      final alpha = data.getUint8(i + 3);
      if (alpha < 32 || alpha > 180) continue;
      antialiased++;
      expect(data.getUint8(i + 1) * 255 / alpha, lessThan(190));
      expect(data.getUint8(i + 2) * 255 / alpha, lessThan(140));
    }
    expect(antialiased, greaterThan(12));
  });

  test('a fractional crop clips the composed avatar once', () async {
    const definition = AvatarDefinition(
      id: 'crop-square',
      name: 'Square',
      path: 'M5 5H95V95H5Z',
      eyes: AvatarEyes(x: 50, y: 50, spacing: 12, scale: 1),
    );
    for (final renderer in AvatarRenderer.values) {
      for (final (size, pixelRatio) in [(96, 1.0), (48, 2.0)]) {
        final image = await renderAvatarImage(
          definition: definition,
          renderer: renderer,
          size: size,
          pixelRatio: pixelRatio,
          viewBox: const Rect.fromLTWH(20, 25, 60, 31.875),
          pose: AvatarPose(yaw: .42, pitch: .15),
          eyeColor: const Color(0),
        );
        addTearDown(image.dispose);
        final rgba = (await image.toByteData())!;
        // The 51 px tall clip is centered in the 96 px output, so its
        // first and last rows cover half a pixel over solid body geometry.
        for (final (y, alpha) in [
          (21, 0),
          (22, 128),
          (23, 255),
          (72, 255),
          (73, 128),
          (74, 0),
        ]) {
          expect(rgba.getUint8(4 * (y * 96 + 48) + 3), closeTo(alpha, 2),
              reason: '${renderer.name} at ${pixelRatio}x, row $y');
        }
      }
    }
  });

  test('a fractional crop aligns flat samples to output pixels', () async {
    const definition = AvatarDefinition(
      id: 'pixel-grid',
      name: 'Pixel grid',
      path: 'M20 20H80V80H20Z',
      eyes: AvatarEyes(x: 50, y: 50, spacing: 16, scale: 1),
    );
    final image = await renderAvatarImage(
      definition: definition,
      size: 96,
      depth: 0,
      viewBox: const Rect.fromLTWH(19.8, 26, 48, 48),
      pose: AvatarPose(yaw: 0, pitch: 0),
    );
    addTearDown(image.dispose);
    final rgba = (await image.toByteData())!;
    // The edge is at x = .4 px. Canvas2D can integrate the 60% coverage;
    // the four-sample resolver sees two covered sample positions.
    final edgeAlpha = rgba.getUint8(4 * (48 * image.width) + 3);
    expect(edgeAlpha,
        kIsWeb ? anyOf(closeTo(153, 7), closeTo(128, 1)) : closeTo(128, 1));
    expect(rgba.getUint8(4 * (48 * image.width + 1) + 3), 255);
  });

  for (final (material, shape, part) in [
    (
      AvatarMaterial.glass,
      'SVG',
      AvatarMarkPart.svg('M0 -16L16 0L0 16L-16 0Z')
    ),
    (
      AvatarMaterial.glass,
      'capsule',
      AvatarMarkPart.capsule(width: 12, height: 32)
    ),
    (
      AvatarMaterial.fluffy,
      'slender capsule',
      AvatarMarkPart.capsule(width: 4, height: 132)
    ),
  ]) {
    test(
        '${material.name} $shape marks export without a texture for the hidden body',
        () async {
      final mark =
          AvatarMarkDefinition(id: 'replacement', builder: (_) => [part]);
      final pose = AvatarPose()..showMark(mark);
      Future<List<(int, int)>> capture(double depth) async {
        final allocations = <(int, int)>[];
        final previous = Image.onCreate;
        Image.onCreate = (image) {
          // The capsule sprite and the fluffy dye ramp can already be cached.
          final dyeRamp = material == AvatarMaterial.fluffy &&
              image.width == 96 &&
              image.height == 1;
          if (!dyeRamp &&
              (part.capsule == null ||
                  image.width != image.height ||
                  image.width == 1)) {
            allocations.add((image.width, image.height));
          }
          previous?.call(image);
        };
        try {
          final image = await renderAvatarImage(
            definition: getAvatarExample('mug')!,
            depth: depth,
            pose: pose,
            material: material,
            pixelRatio: 2,
          );
          try {
            final data = (await image.toByteData())!;
            final alpha = data.getUint8(4 * (106 * image.width + 100) + 3);
            expect(
                alpha,
                inInclusiveRange(
                    30, material == AvatarMaterial.glass ? 245 : 255));
          } finally {
            image.dispose();
          }
          return allocations;
        } finally {
          Image.onCreate = previous;
        }
      }

      await FlatBodyResolver.load();
      final withoutBody = await capture(0);
      expect(withoutBody, isNotEmpty);
      if (part.capsule != null) expect(withoutBody, [(1, 1)]);
      expect(await capture(6), withoutBody);
    }, skip: kIsWeb ? 'Image creation hooks are native only' : false);
  }

  test('a zoomed flat export limits its sample atlas to the visible crop',
      () async {
    final allocations = <(int, int)>[];
    final previous = Image.onCreate;
    Image.onCreate = (image) {
      allocations.add((image.width, image.height));
      previous?.call(image);
    };
    try {
      final image = await renderAvatarImage(
        definition: getAvatarExample('mug')!,
        size: 192,
        viewBox: const Rect.fromLTWH(45, 42, 8, 12),
        pose: AvatarPose(yaw: 0, pitch: 0),
      );
      addTearDown(image.dispose);
      // The crop occupies 130 by 194 pixels in a 2×2 atlas at 5× precision.
      expect(allocations, contains((1300, 1940)));
      expect(allocations.every((size) => size.$1 <= 1320 && size.$2 <= 1960),
          isTrue);
      final data = (await image.toByteData())!;
      expect(data.getUint8(4 * (96 * image.width + 96) + 3), 255);
    } finally {
      Image.onCreate = previous;
    }
  }, skip: kIsWeb ? 'Image creation hooks are native only' : false);

  test('a close crop of a capsule keeps its fill at extreme zoom', () async {
    final definition = getAvatarExample('mug')!;
    final center = AvatarGeometry(definition).volume(6).bounds.center;
    final mark = AvatarMarkDefinition(
      id: 'close-up',
      builder: (_) => [AvatarMarkPart.capsule(width: 16, height: 24)],
    );
    final image = await renderAvatarImage(
      definition: definition,
      pose: AvatarPose()..showMark(mark),
      viewBox: Rect.fromCenter(
          center: center + const Offset(8, 0), width: .0001, height: .0001),
      size: 64,
    );
    addTearDown(image.dispose);
    final data = (await image.toByteData())!;
    expect(data.getUint8(4 * (32 * image.width + 16) + 3), 255);
    expect(data.getUint8(4 * (32 * image.width + 48) + 3), 0);
  }, skip: kIsWeb ? 'The native capsule sampler is under test' : false);

  for (final still in [false, true]) {
    test('a rectangular view box clips the square padding (still: $still)',
        () async {
      final image = await renderAvatarImage(
        definition: getAvatarExample('mug')!,
        view: (yaw: 0, pitch: 0),
        reducedMotion: true,
        still: still,
        viewBox: const Rect.fromLTWH(10, 35, 80, 30),
        size: 80,
        pixelRatio: 1.335,
      );
      addTearDown(image.dispose);
      expect(image.width, 107);
      expect(image.height, 107);
      final data = (await image.toByteData(format: ImageByteFormat.rawRgba))!;
      int alpha(int x, int y) => data.getUint8((y * image.width + x) * 4 + 3);
      expect(alpha(40, 26), 0);
      if (kIsWeb) expect(alpha(40, 33), closeTo(159, 2));
      expect(alpha(40, 53), 255);
      expect(alpha(40, 80), 0);
    });
  }

  test('material extents include the finish margin', () {
    final definition = getAvatarExample('mug')!;
    final flat = avatarExtent(definition);
    for (final material in [AvatarMaterial.fluffy, AvatarMaterial.glass]) {
      expect(avatarExtent(definition, material: material), flat.inflate(3));
      expect(avatarExtent(definition, depth: 0, material: material),
          avatarExtent(definition, depth: 0).inflate(3));
    }
  });

  test('extent matches the reference size and leaves room for a deep side view',
      () async {
    final barbell = getAvatarExample('barbell')!;
    final box = avatarExtent(barbell, depth: 14);
    // Reference upstream e10afe4, depth 14.
    expect(box.width, closeTo(249.0768, .15));
    expect(box.center.dx, closeTo(50, .1));
    expect(box.center.dy, closeTo(50, .1));
    final mug = avatarExtent(getAvatarExample('mug')!);
    expect(mug.width, closeTo(172.01669, .25));
    final pose = computeAvatarPose(
      avatarId: barbell.id,
      reducedMotion: true,
      view: (yaw: 1.87, pitch: -.2),
    );
    Future<int> borderOpacity(Rect? viewBox) async {
      final image = await renderAvatarImage(
        definition: barbell,
        pose: pose,
        depth: 14,
        size: 96,
        viewBox: viewBox,
      );
      try {
        final data = (await image.toByteData(format: ImageByteFormat.rawRgba))!;
        var alpha = 0;
        for (var row = 0; row < 96; row++) {
          alpha += data.getUint8((row * 96) * 4 + 3);
          alpha += data.getUint8((row * 96 + 95) * 4 + 3);
        }
        return alpha;
      } finally {
        image.dispose();
      }
    }

    expect(await borderOpacity(null), greaterThan(0));
    expect(await borderOpacity(box), 0);
  });
}
