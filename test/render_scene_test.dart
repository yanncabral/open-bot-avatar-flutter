import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/foundation.dart' show ValueNotifier, kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:open_bot_avatar/open_bot_avatar.dart';
import 'package:open_bot_avatar/src/painter.dart'
    show AvatarFrame, AvatarGeometry, AvatarPainter, AvatarSceneLayerCache;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('still Scene and Canvas exports use the same flat thumbnail', () async {
    final definition = getAvatarExample('mug')!;
    final pose = AvatarPose(yaw: .65, pitch: .17, blink: .5);
    Future<Uint8List> pixels(AvatarRenderer renderer) async {
      final image = await renderAvatarImage(
        definition: definition,
        renderer: renderer,
        pose: pose,
        size: 72,
        pixelRatio: 1.25,
        still: true,
      );
      try {
        final data = (await image.toByteData())!;
        return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      } finally {
        image.dispose();
      }
    }

    expect(await pixels(AvatarRenderer.scene),
        orderedEquals(await pixels(AvatarRenderer.canvas)));
  });

  test('translucent Scene tint accumulates across overlapping body layers',
      () async {
    final geometry = AvatarGeometry(getAvatarExample('mug')!);
    final frame =
        ValueNotifier(AvatarFrame(AvatarPose(yaw: .35, pitch: .15), 0, false));
    addTearDown(frame.dispose);
    final layers = AvatarSceneLayerCache();
    addTearDown(layers.clear);
    Future<int> centerAlpha(AvatarRenderer renderer) async {
      final recorder = PictureRecorder();
      AvatarPainter(
        geometry: geometry,
        frame: frame,
        color: const Color(0x80ff6a1a),
        eyeColor: const Color(0x00000000),
        depth: 6,
        material: AvatarMaterial.flat,
        renderer: renderer,
        sceneLayerCache: layers,
      ).paint(Canvas(recorder), const Size.square(96));
      final picture = recorder.endRecording();
      final image = await picture.toImage(96, 96);
      try {
        return (await image.toByteData())!.getUint8(4 * (48 * 96 + 48) + 3);
      } finally {
        image.dispose();
        picture.dispose();
      }
    }

    expect(await centerAlpha(AvatarRenderer.canvas), closeTo(128, 1));
    // The same tint on several visible CSS slices accumulates on the center.
    expect(await centerAlpha(AvatarRenderer.scene), greaterThan(240));
  });

  test('live scene composites antialiased edges from overlapping slices',
      () async {
    final definition = getAvatarExample('mug')!;
    final pose = computeAvatarPose(
      avatarId: definition.id,
      view: (yaw: .65, pitch: 0),
      time: 1.25,
      stateAge: 1.25,
    );
    final frame = ValueNotifier(AvatarFrame(pose, 1.25, false));
    addTearDown(frame.dispose);
    final layers = AvatarSceneLayerCache();
    addTearDown(layers.clear);
    final recorder = PictureRecorder();
    final painter = AvatarPainter(
      geometry: AvatarGeometry(definition),
      frame: frame,
      color: const Color(0xffff6a1a),
      eyeColor: const Color(0xff151515),
      depth: 6,
      material: AvatarMaterial.flat,
      renderer: AvatarRenderer.scene,
      sceneLayerCache: layers,
    );
    var allocations = 0;
    final onCreate = Image.onCreate;
    Image.onCreate = (image) {
      allocations++;
      onCreate?.call(image);
    };
    addTearDown(() => Image.onCreate = onCreate);
    painter.paint(Canvas(recorder), const Size.square(96));
    final firstPaint = allocations;
    expect(firstPaint, greaterThan(0));
    final moved = PictureRecorder();
    frame.value = AvatarFrame(pose..lift += 2, 1.25, false);
    painter.paint(Canvas(moved), const Size.square(96));
    moved.endRecording().dispose();
    expect(allocations, firstPaint);
    final picture = recorder.endRecording();
    addTearDown(picture.dispose);
    final image = await picture.toImage(96, 96);
    addTearDown(image.dispose);
    final data = (await image.toByteData())!;
    // Alpha on the left rim in a capture of the upstream CSS scene.
    expect(data.getUint8(4 * (43 * 96 + 14) + 3), closeTo(216, 45));
  });

  test('native scene export preserves fractional coverage on thin slices',
      () async {
    // CSS scene from upstream e10afe4, captured in Chrome at DPR 1.
    const cases = [
      (
        'watering-can',
        AvatarMood.neutral,
        .65,
        0.0,
        1.25,
        [(18, 66, 44), (9, 48, 152), (14, 29, 36)]
      ),
      (
        'paint-brush',
        AvatarMood.happy,
        .4,
        -.28,
        .19,
        [(67, 2, 74), (71, 17, 79), (54, 21, 44)]
      ),
    ];
    for (final (id, mood, yaw, pitch, time, edges) in cases) {
      final image = await renderAvatarImage(
        definition: [...avatarExamples, ...avatarGallery]
            .firstWhere((avatar) => avatar.id == id),
        renderer: AvatarRenderer.scene,
        mood: mood,
        view: (yaw: yaw, pitch: pitch),
        time: time,
        stateAge: time,
        size: 96,
      );
      addTearDown(image.dispose);
      final data = (await image.toByteData())!;
      for (final (x, y, alpha) in edges) {
        expect(data.getUint8(4 * (y * 96 + x) + 3), closeTo(alpha, 6),
            reason: '$id alpha at ($x, $y)');
      }
    }
  }, skip: kIsWeb);

  test('Flutter scene layers use the same rounded positions as CSS', () {
    final definition = getAvatarExample('mug')!;
    final geometry = AvatarGeometry(definition);
    final volume = geometry.volume(6);
    final html = renderAvatarScene(definition: definition);
    final sideMarkup = html.split('data-stack="x"').last.split('</div>').first;
    final positions = [
      for (final m in RegExp(
              r'viewBox="([0-9.-]+) [^"]+"[^>]+left:([0-9.-]+)cqw;[^>]+transform-origin:([0-9.-]+)cqw')
          .allMatches(sideMarkup))
        (
          viewBoxX: double.parse(m[1]!),
          left: double.parse(m[2]!),
          origin: double.parse(m[3]!)
        ),
    ];
    const yaw = 1.04;
    final pose = AvatarPose(yaw: yaw, pitch: .21);
    final visible = buildAvatarSceneFrame(definition: definition, pose: pose);
    expect(visible.stack, 'x');
    expect(positions, hasLength(visible.slices.length));

    final frame = ValueNotifier(AvatarFrame(pose, 0, false));
    addTearDown(frame.dispose);
    final capture = _SceneMatrixCapture();
    AvatarPainter(
      geometry: geometry,
      frame: frame,
      color: const Color(0xffff6a1a),
      eyeColor: const Color(0x00000000),
      depth: 6,
      material: AvatarMaterial.flat,
      renderer: AvatarRenderer.scene,
    ).paintVector(capture, const Size.square(100));
    final pivot = (volume.bounds.center.dx * 100 + .5).floor() / 100;
    final drawn = [
      for (var i = 0; i < positions.length; i++)
        if (visible.slices[i]) positions[i],
    ]..sort((a, b) => (b.left + b.origin).compareTo(a.left + a.origin));
    expect(capture.matrices, hasLength(drawn.length));
    for (final (index, layer) in drawn.indexed) {
      final x = pivot +
          math.cos(yaw) * (layer.left + layer.origin - pivot) +
          math.sin(yaw) * (layer.viewBoxX + layer.origin);
      expect(capture.matrices[index][12], closeTo(x, 1e-8));
    }
  });

  test('live scene keeps sub-precision transforms in the same frame', () async {
    final geometry = AvatarGeometry(getAvatarExample('mug')!);
    final frame = ValueNotifier(AvatarFrame(AvatarPose(), 0, false));
    addTearDown(frame.dispose);
    final painter = AvatarPainter(
      geometry: geometry,
      frame: frame,
      color: const Color(0xffff6a1a),
      eyeColor: const Color(0xff151515),
      depth: 6,
      material: AvatarMaterial.flat,
      renderer: AvatarRenderer.scene,
    );

    Future<List<int>> pixels(AvatarPose pose) async {
      frame.value = AvatarFrame(pose, 0, false);
      final recorder = PictureRecorder();
      painter.paint(Canvas(recorder), const Size.square(320));
      final picture = recorder.endRecording();
      final image = await picture.toImage(320, 320);
      try {
        return (await image.toByteData())!.buffer.asUint8List();
      } finally {
        image.dispose();
        picture.dispose();
      }
    }

    final baseline = await pixels(AvatarPose(yaw: .3, pitch: .1));
    final rounded = await pixels(AvatarPose(
        yaw: .30004, pitch: .10004, lift: .004, roll: .004, sx: 1.00004));
    expect(rounded, orderedEquals(baseline));
    expect(await pixels(AvatarPose(yaw: .3, pitch: .1, lift: 1)),
        isNot(orderedEquals(baseline)));
  });

  test('Scene hides eye layers turned away by rounded CSS rotation', () {
    final definition = getAvatarExample('mug')!;
    final pose = AvatarPose(yaw: math.pi / 2 - .000002, pitch: 0);
    final css = buildAvatarSceneFrame(
      definition: definition,
      pose: pose,
      depth: 0,
    );
    expect(css.eyes.map((eye) => eye.visible), everyElement(isTrue));
    expect(css.view, contains('rotateY(1.5708rad)'));

    const ink = Color(0xff151515);
    final frame = ValueNotifier(AvatarFrame(pose, 0, false));
    addTearDown(frame.dispose);
    final capture = _SceneMatrixCapture();
    AvatarPainter(
      geometry: AvatarGeometry(definition),
      frame: frame,
      color: const Color(0xffffffff),
      eyeColor: ink,
      depth: 0,
      material: AvatarMaterial.flat,
      renderer: AvatarRenderer.scene,
    ).paint(capture, const Size.square(96));
    expect(capture.pathColors, isEmpty);
  });

  test('live scene raises eyes above their canvas surface before a turn',
      () async {
    const size = 800;
    const yaw = .3;
    final geometry = AvatarGeometry(getAvatarExample('mug')!);
    final frame =
        ValueNotifier(AvatarFrame(AvatarPose(yaw: yaw, pitch: 0), 0, false));
    addTearDown(frame.dispose);

    Future<double> eyeCenter(AvatarRenderer renderer) async {
      final painter = AvatarPainter(
        geometry: geometry,
        frame: frame,
        color: const Color(0xffffffff),
        eyeColor: const Color(0xff151515),
        depth: 6,
        material: AvatarMaterial.flat,
        renderer: renderer,
      );
      final recorder = PictureRecorder();
      painter.paint(Canvas(recorder), Size.square(size.toDouble()));
      final picture = recorder.endRecording();
      final image = await picture.toImage(size, size);
      try {
        final rgba = (await image.toByteData())!;
        var sum = 0;
        var count = 0;
        for (var y = 0; y < size; y++) {
          for (var x = 0; x < size; x++) {
            final i = 4 * (y * size + x);
            if (rgba.getUint8(i + 3) == 255 && rgba.getUint8(i) < 80) {
              sum += x;
              count++;
            }
          }
        }
        expect(count, greaterThan(0));
        return sum / count;
      } finally {
        image.dispose();
        picture.dispose();
      }
    }

    final canvas = await eyeCenter(AvatarRenderer.canvas);
    final scene = await eyeCenter(AvatarRenderer.scene);
    // The CSS scene places each eye 1.5 viewBox units above its surface.
    expect(scene - canvas, closeTo(1.5 * math.sin(yaw) * size / 100, .35));
  });

  test('Scene markup and frames use the upstream identifier', () {
    final definition = getAvatarExample('mug')!;
    for (final (depth, expected) in [
      (0.0, 'oba-1fbi0jy'),
      (6.0, 'oba-1fvh7xw'),
      (6.5, 'oba-1jmj1fl'),
    ]) {
      expect(buildAvatarSceneFrame(definition: definition, depth: depth).scene,
          expected);
      expect(renderAvatarScene(definition: definition, depth: depth),
          contains('data-avatar-scene="$expected"'));
    }
  });

  test('CSS scene carries both volume stacks and separate eye layers', () {
    final definition = getAvatarExample('controller')!;
    final scene = renderAvatarScene(definition: definition);
    String stack(String axis) =>
        RegExp('<div data-stack="$axis"[^>]*>(.*?)</div>')
            .firstMatch(scene)![1]!;

    // Full stack lengths from the reference buildVolume at natural depth.
    expect('<svg '.allMatches(stack('z')), hasLength(29));
    expect('<svg '.allMatches(stack('x')), hasLength(38));
    expect(stack('z'), startsWith('<svg viewBox="20.39 33.01 59.23 35.14"'));
    expect(stack('z'), contains('viewBox="8.39 21.01 83.22 60.18"'));
    expect(stack('z'), contains('translateZ('));
    expect(stack('x'), startsWith('<svg viewBox="-5.42 47.27 10.85 16.24"'));
    expect(stack('x'), contains('rotateY(90deg)'));
    expect('data-eye='.allMatches(scene), hasLength(2));
    expect('data-morph'.allMatches(scene), hasLength(2));
    expect(
        scene.indexOf('data-fx="back"'), lessThan(scene.indexOf('data-view')));
    expect(scene.indexOf('data-fx="front"'),
        greaterThan(scene.indexOf('data-view')));
    expect(scene, renderAvatarScene(definition: definition));
  });

  test('scene frames track the reference visibility at different sizes', () {
    final definition = getAvatarExample('controller')!;
    final scene = renderAvatarScene(definition: definition);
    for (final (yaw, size, axis, mask, eyes) in [
      (.3, 32.0, 'z', '00000000001010101010000000000', true),
      (.3, 100.0, 'z', '00000000011111111111000000000', true),
      (1.57, 32.0, 'x', '10101010101010101010101010101010101011', true),
      (2.35, 100.0, 'x', '11111111111111111111111111111111111111', false),
    ]) {
      final frame = buildAvatarSceneFrame(
        definition: definition,
        view: (yaw: yaw, pitch: 0),
        size: size,
        reducedMotion: true,
      );
      expect(scene, contains('data-avatar-scene="${frame.scene}"'));
      expect(frame.stack, axis);
      expect(frame.slices.map((shown) => shown ? '1' : '0').join(), mask);
      expect(frame.eyes.map((eye) => eye.visible), [eyes, eyes]);
    }
  });

  test('CSS scene transform rounds values immediately below a midpoint', () {
    // Upstream Math.round at both CSS transform precisions.
    final frame = buildAvatarSceneFrame(
      definition: getAvatarExample('mug')!,
      pose: AvatarPose(
        yaw: .00004999999999999999,
        pitch: .00005,
        roll: .004999999999999999,
        lift: -.005000000000000001,
      ),
    );
    expect(frame.motion, 'translate(0,-0.01cqw) rotate(0deg) scale(1,1)');
    expect(frame.view, 'rotateX(0.0001rad) rotateY(0rad)');
  });

  test('CSS mark transforms use reference matrix precision', () {
    final mark = AvatarMarkDefinition(
        id: 'rotated-dot',
        builder: (_) => [
              AvatarMarkPart.capsule(
                  width: 4,
                  height: 4,
                  offset: const Offset(-20.652184139576057, 0),
                  scale: 1.234567,
                  turn: .123456),
            ]);
    final definition = getAvatarExample('mug')!;
    final pose = AvatarPose()..showMark(mark);
    final scene = buildAvatarSceneFrame(definition: definition, pose: pose);
    expect(scene.front,
        contains('transform="matrix(1.2252 0.152 -0.152 1.2252 30 50.46)"'));
    final frame = ValueNotifier(AvatarFrame(pose, 0, false));
    addTearDown(frame.dispose);
    final capture = _SceneMatrixCapture();
    AvatarPainter(
      geometry: AvatarGeometry(definition),
      frame: frame,
      color: const Color(0xffff6a1a),
      eyeColor: const Color(0xff151515),
      depth: 6,
      material: AvatarMaterial.flat,
      renderer: AvatarRenderer.scene,
    ).paintVector(capture, const Size.square(100));
    final matrix = capture.matrices.single;
    expect([matrix[0], matrix[1], matrix[4], matrix[5], matrix[12], matrix[13]],
        [1.2252, .152, -.152, 1.2252, 30, 50.46]);
  });

  test('animated built-in marks match reference positions and scales', () {
    final mug = getAvatarExample('mug')!;
    // Transforms sampled from sceneFrame at upstream e10afe4.
    const frames = [
      (
        AvatarState.thinking,
        .6,
        null,
        [
          '1.115 0 0 1.115 30.04 42.88',
          '1.0254 0 0 1.0254 50.5 50.77',
          '1 0 0 1 70.96 53',
        ]
      ),
      (
        AvatarState.blocked,
        .1,
        null,
        [
          '1 -0.0031 0.0031 1 50.46 39.22',
          '1 -0.0031 0.0031 1 50.56 71.5',
        ]
      ),
      (
        AvatarState.blocked,
        2.6,
        null,
        [
          '0.9991 0.0424 -0.0424 0.9991 51.16 37.43',
          '0.9991 0.0424 -0.0424 0.9991 49.75 70.67',
        ]
      ),
      (
        AvatarState.blocked,
        .6,
        AvatarMotionBlend(
            state: AvatarState.thinking, stateAge: .9, progress: .5),
        [
          '0.0233 0 0 0.0233 50.5 52.75',
          '0.0233 0 0 0.0233 50.5 53.46',
          '0.026 0 0 0.026 50.02 52.76',
          '0.0239 0 0 0.0239 50.5 52.95',
          '0.0233 0 0 0.0233 50.98 53',
        ]
      ),
    ];
    for (final (state, time, blend, expected) in frames) {
      final frame = buildAvatarSceneFrame(
          definition: mug,
          state: state,
          time: time,
          stateAge: blend == null ? time : .2,
          motionBlend: blend);
      if (state == AvatarState.thinking) {
        expect(frame.front,
            contains('d="M6.6 0A6.6 6.6 0 1 1 -6.6 0A6.6 6.6 0 1 1 6.6 0Z"'));
      }
      final matrices = RegExp(r'transform="matrix\(([^"]+)\)"')
          .allMatches(frame.front)
          .map((match) => match[1]);
      expect(matrices, orderedEquals(expected),
          reason: '${state.name} at $time seconds');
    }
  });

  test('scene frames preserve eye morphs, ribbons, and replacing marks', () {
    final definition = getAvatarExample('mug')!;
    final custom = buildAvatarSceneFrame(
      definition: definition,
      pose: AvatarPose(arc: .5, ribbons: 1, sweep: 4),
    );
    expect(custom.eyes.every((eye) => eye.d.contains('Q')), isTrue);
    // Upstream eyePath for the first Mug eye at an even pill-to-arc blend.
    expect(
        custom.eyes.first.d,
        startsWith(
            'M33.48 42.03Q34 41.95 34.52 42.03Q35.05 42.11 35.53 42.33'));
    expect(custom.back + custom.front, contains('<linearGradient'));
    final thinking = buildAvatarSceneFrame(
      definition: definition,
      state: AvatarState.thinking,
      reducedMotion: true,
    );
    expect(thinking.body, 0);
    expect('<path '.allMatches(thinking.front), hasLength(3));
    expect(thinking.front, isNot(contains('<defs>')));
    expect(thinking.back, isEmpty);
    expect('fill="currentColor"'.allMatches(thinking.front), hasLength(3));
    final themed = buildAvatarSceneFrame(
      definition: definition,
      state: AvatarState.thinking,
      color: const Color(0x80123456),
      reducedMotion: true,
    );
    expect(themed.front, thinking.front);
  });

  test('scene ribbons use the upstream gradient IDs and stops', () {
    AvatarSceneFrame render(Color color) => buildAvatarSceneFrame(
          definition: getAvatarExample('mug')!,
          state: AvatarState.working,
          time: 2.8,
          stateAge: 2.8,
          view: (yaw: .3, pitch: .17),
          color: color,
        );
    final frame = render(const Color(0xffff6a1a));
    // Generated by sceneFrame at upstream e10afe4.
    expect(frame.back, contains('<linearGradient id="oba-g13hoq1t"'));
    expect(frame.front, contains('<linearGradient id="oba-g1u5nze"'));
    expect(frame.back, contains('<stop offset="0.5" stop-color="#ffd398"/>'));
    final translucent = render(const Color(0x80ff6a1a));
    expect(translucent.back, contains('stop-opacity="0.50196"'));
    expect(translucent.back, isNot(contains('oba-g13hoq1t')));
  });

  test('celebration ribbons preserve reference colors across the gamut', () {
    final mug = getAvatarExample('mug')!;
    // First and last gradient stops from sceneFrame at upstream e10afe4.
    for (final (color, first, last) in [
      (0xff000000, '#798d92', '#5c6e76'),
      (0xffffffff, '#bac1d2', '#707282'),
      (0xff808080, '#a8bbc4', '#4e505f'),
      (0xff7f8080, '#a7bbc4', '#4e505f'),
      (0xff8888aa, '#e1abff', '#4e48b7'),
      (0xffff0000, '#ffaa68', '#a30053'),
      (0xff0000ff, '#0095d0', '#25007c'),
    ]) {
      final frame = buildAvatarSceneFrame(
        definition: mug,
        state: AvatarState.done,
        time: 1.1,
        stateAge: 1.1,
        view: (yaw: .3, pitch: .17),
        color: Color(color),
      );
      final stops = RegExp(r'stop-color="([^"]+)"')
          .allMatches(frame.back + frame.front)
          .map((match) => match[1]!);
      expect(stops, hasLength(147), reason: color.toRadixString(16));
      expect(stops.first, first, reason: color.toRadixString(16));
      expect(stops.last, last, reason: color.toRadixString(16));
    }
  });

  test('scene ribbon gradient IDs survive changes to state marks', () {
    final definition = getAvatarExample('mug')!;
    String front(AvatarPose pose) =>
        buildAvatarSceneFrame(definition: definition, pose: pose).front;
    List<String> gradients(String fragment) =>
        RegExp(r'<linearGradient id="([^"]+)"')
            .allMatches(fragment)
            .map((match) => match[1]!)
            .toList();

    final ribbons = front(AvatarPose(ribbons: 1, sweep: 4));
    final marked =
        front(AvatarPose(ribbons: 1, sweep: 4)..showMark(AvatarMark.dots));
    final ids = gradients(ribbons);

    expect(ids, isNotEmpty);
    expect(marked, contains('fill="currentColor"'));
    expect(gradients(marked), ids);
    expect(marked, isNot(contains('<use ')));
    expect(RegExp(r'<path d="M[^"]+Z" fill="url\(#').allMatches(marked),
        hasLength(ids.length));
    for (final id in ids) {
      expect(marked, contains('fill="url(#$id)"'));
    }
  });

  test('scene CSS uses reference rounding for depth and transforms', () {
    final mug = getAvatarExample('mug')!;
    final markup = renderAvatarScene(definition: mug, depth: 6);
    expect(renderAvatarScene(definition: mug, depth: 6.24), markup);
    final frame = buildAvatarSceneFrame(
      definition: mug,
      depth: 6.24,
      pose: AvatarPose(yaw: .123456, roll: -1.23456),
    );
    expect(markup, contains('data-avatar-scene="${frame.scene}"'));
    expect(frame.motion, contains('rotate(-1.23deg)'));
    expect(frame.view, contains('rotateY(0.1235rad)'));
    expect(frame.eyes.first.transform, contains('translateZ(28.33cqw)'));
    expect(frame.eyes.first.transform, contains('matrix3d(1,0,0.2983,0'));
  });

  test('depth normalization is shared by scene, SVG, and extent exports', () {
    final definition = getAvatarExample('mug')!;
    for (final (input, expected) in [
      (-2.0, 0.0),
      (17.0, 14.0),
      (double.nan, avatarDefaultDepth),
      (double.infinity, avatarDefaultDepth),
      (double.negativeInfinity, avatarDefaultDepth),
    ]) {
      expect(renderAvatarScene(definition: definition, depth: input),
          renderAvatarScene(definition: definition, depth: expected));
      expect(renderAvatarSvg(definition: definition, depth: input),
          renderAvatarSvg(definition: definition, depth: expected));
      expect(avatarExtent(definition, depth: input),
          avatarExtent(definition, depth: expected));
    }
  });

  test('Scene uses the reference geometry of fractional authored paths', () {
    const definition = AvatarDefinition(
      id: 'fractional-rect',
      name: 'Fractional rectangle',
      path: 'M19.996 19.996H80.004V80.004H19.996Z',
      eyes: AvatarEyes(x: 50, y: 50, spacing: 16, scale: 1),
    );
    final markup = renderAvatarScene(definition: definition, depth: 0);
    // The reference rounds the path before measuring the slice box.
    expect(markup, contains('viewBox="19.7 19.7 60.6 60.6"'));
    expect(markup, isNot(contains('19.996')));
  });

  test('lateral slice boxes match reference rim and padding arithmetic', () {
    for (final (id, depth, index, box) in [
      ('rocket', .5, 9, '-1.73 17.33 3.43 59.97'),
      ('rocket', 14.0, 28, '-48.14 10.11 96.26 67.19'),
      ('bull', 6.0, 59, '-5.19 28.67 10.38 10.28'),
      ('barbell', 14.0, 7, '-18.08 42.08 36.14 15.84'),
    ]) {
      final definition = getAvatarExample(id) ??
          avatarGallery.firstWhere((avatar) => avatar.id == id);
      final markup = renderAvatarScene(definition: definition, depth: depth);
      final stack = markup.split('data-stack="x"').last.split('</div>').first;
      final viewBoxes = RegExp(r'viewBox="([^"]+)"').allMatches(stack);
      expect(viewBoxes.elementAt(index)[1], box, reason: '$id at depth $depth');
    }
  });

  test('generated slice paths use the reference even-odd fill rule', () {
    final definition = getAvatarExample('mug')!;
    final volume = AvatarGeometry(definition).volume(6);
    for (final slice in [...volume.depthSlices, ...volume.horizontalSlices]) {
      expect(slice.outline.fillType,
          slice.contours == null ? PathFillType.nonZero : PathFillType.evenOdd);
    }
    final scene = renderAvatarScene(definition: definition);
    for (final axis in ['x', 'z']) {
      final stack =
          scene.split('data-stack="$axis"').last.split('</div>').first;
      final slices = RegExp(r'<svg([^>]+)><path([^>]+)>').allMatches(stack);
      expect(slices, isNotEmpty);
      for (final slice in slices) {
        final authored = axis == 'z' && slice[1]!.contains('translateZ(0cqw)');
        const fillRule = 'fill-rule="evenodd"';
        expect(slice[2],
            authored ? isNot(contains(fillRule)) : contains(fillRule));
      }
    }
    final svg = renderAvatarSvg(definition: definition);
    expect(svg, contains('fill-rule="evenodd"'));
    expect(svg, contains('fill-rule="nonzero"'));
  });

  test('a zero-depth scene keeps each authored front layer', () {
    final definition = getAvatarExample('mug')!;
    final scene = renderAvatarScene(definition: definition, depth: 0);
    expect(RegExp(r'data-stack="x"[^>]*></div>').hasMatch(scene), isTrue);
    expect('translateZ(0cqw)'.allMatches(scene), hasLength(2));
    expect(scene, contains(RegExp(r'd="M68[^"]+ZM69[^"]+Z"')));
    expect(scene, contains(RegExp(r'd="M22(?:\.0)? 20(?:\.0)?L[^"]+C')));
  });
}

class _SceneMatrixCapture implements Canvas {
  final matrices = <Float64List>[];
  final pathColors = <Color>[];

  @override
  void transform(Float64List matrix4) => matrices.add(matrix4);

  @override
  void translate(double dx, double dy) {}

  @override
  void scale(double sx, [double? sy]) {}

  @override
  void rotate(double radians) {}

  @override
  void save() {}

  @override
  void restore() {}

  @override
  void drawPath(Path path, Paint paint) => pathColors.add(paint.color);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
