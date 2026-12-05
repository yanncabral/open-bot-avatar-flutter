import 'dart:ui';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:open_bot_avatar/open_bot_avatar.dart';
import 'package:open_bot_avatar/src/definition.dart' show parseAvatarPath;
import 'package:open_bot_avatar/src/painter.dart' show AvatarGeometry;

import 'support/color_bits.dart';

void main() {
  test('vector exports validate definitions created by the constructor', () {
    final mug = getAvatarExample('mug')!;
    final invalid = AvatarDefinition(
      id: mug.id,
      name: mug.name,
      path: mug.path,
      eyes: const AvatarEyes(x: 200, y: 50, spacing: 16, scale: 1),
    );
    renderAvatarSvg(definition: mug);
    expect(() => renderAvatarSvg(definition: invalid), throwsFormatException);
    expect(() => buildAvatarFrame(definition: invalid), throwsFormatException);
    expect(() => renderAvatarScene(definition: invalid), throwsFormatException);
    expect(() => buildAvatarSceneFrame(definition: invalid),
        throwsFormatException);

    final invalidName = AvatarDefinition(
      id: mug.id,
      name: '<Mug>',
      path: mug.path,
      eyes: mug.eyes,
    );
    expect(
        () => renderAvatarSvg(definition: invalidName), throwsFormatException);

    final padded = AvatarDefinition(
      id: mug.id,
      name: ' ${mug.name} ',
      path: mug.path,
      eyes: mug.eyes,
    );
    expect(
        renderAvatarSvg(definition: padded), renderAvatarSvg(definition: mug));
    expect(buildAvatarFrame(definition: padded).name, mug.name);
  });

  test('exports a deterministic frame of a state transition', () {
    final definition = getAvatarExample('mug')!;
    const blend = AvatarMotionBlend(
      state: AvatarState.done,
      stateAge: .8,
      mood: AvatarMood.happy,
      progress: .4,
    );
    final outgoing = computeAvatarPose(
      avatarId: definition.id,
      state: AvatarState.done,
      stateAge: .8,
      mood: AvatarMood.happy,
      time: 2,
    );
    final incoming = computeAvatarPose(
      avatarId: definition.id,
      state: AvatarState.waiting,
      stateAge: .2,
      time: 2,
    );
    final expected = renderAvatarSvg(
      definition: definition,
      time: 2,
      pose: AvatarPose.blend(outgoing, incoming, .4),
    );
    expect(
      renderAvatarSvg(
        definition: definition,
        state: AvatarState.waiting,
        stateAge: .2,
        motionBlend: blend,
        time: 2,
      ),
      expected,
    );
    expect(
        expected,
        isNot(
            renderAvatarSvg(definition: definition, time: 2, pose: incoming)));
  });

  test('outgoing presets work inside interrupted transitions', () {
    final mug = getAvatarExample('mug')!;
    const preset = AvatarMotionBlend(
      motion: AvatarMotion.happy,
      state: AvatarState.waiting,
      progress: .4,
      previous: AvatarMotionBlend(
        motion: AvatarMotion.thinking,
        progress: .6,
      ),
    );
    const explicit = AvatarMotionBlend(
      state: AvatarState.waiting,
      mood: AvatarMood.happy,
      progress: .4,
      previous: AvatarMotionBlend(
        state: AvatarState.thinking,
        progress: .6,
      ),
    );
    String frame(AvatarMotionBlend blend) => renderAvatarSvg(
          definition: mug,
          state: AvatarState.done,
          motionBlend: blend,
          time: 2,
        );
    expect(frame(preset), frame(explicit));
    expect(
      frame(const AvatarMotionBlend(
        motion: AvatarMotion.happy,
        mood: AvatarMood.neutral,
        progress: .4,
      )),
      frame(const AvatarMotionBlend(state: AvatarState.idle, progress: .4)),
    );
  });

  TestWidgetsFlutterBinding.ensureInitialized();
  final definition = getAvatarExample('mug')!;

  test('flat frame selects the upstream stack by viewing angle', () {
    final controller = getAvatarExample('controller')!;
    const eyeColor = Color(0xff151515);
    // The reference's avatarFrame at the same view angles and depths.
    const orientations = [
      (yaw: .3, sheets: 1, solids: 11, eyes: 2),
      (yaw: 1.57, sheets: 0, solids: 38, eyes: 2),
      (yaw: 2.35, sheets: 0, solids: 38, eyes: 0),
      (yaw: 3.14, sheets: 1, solids: 17, eyes: 0),
    ];
    for (final depth in [0.0, .01, 6.0]) {
      for (final view in orientations) {
        final frame = buildAvatarFrame(
          definition: controller,
          depth: depth,
          reducedMotion: true,
          view: (yaw: view.yaw, pitch: 0),
          eyeColor: eyeColor,
        );
        final paths = frame.commands.whereType<AvatarPathCommand>();
        final eyes = paths
            .where((path) => path.color?.argbBits == eyeColor.argbBits)
            .length;
        final slices = paths.length - eyes;
        expect(eyes, view.eyes, reason: 'depth $depth, yaw ${view.yaw}');
        expect(slices, depth == 6 ? view.solids : view.sheets,
            reason: 'depth $depth, yaw ${view.yaw}');
      }
    }
  });

  test('flat eyes follow the reference slice paint order at oblique views', () {
    final controller = getAvatarExample('controller')!;
    // Upstream avatarFrame shape indices and eye order at default depth.
    const samples = [
      (.3, 0.0, [(11, 42), (12, 58)], [1, 0, 0, .98006658, 0, -1.96140090]),
      (
        1.57,
        0.0,
        [(17, 58), (25, 42)],
        [.29628087, .18974925, 0, .98006658, 49.51246919, -9.35175217]
      ),
      (-1.57, .2, <(int, int)>[], <double>[]),
      (
        .95,
        -.25,
        [(27, 42), (28, 58)],
        [.79608380, -.03024671, 0, .99875026, 19.27360616, 2.17301407]
      ),
      (
        -.95,
        .25,
        [(17, 42), (25, 58)],
        [.31532236, -.41277560, 0, .90044710, 19.99911259, 23.66882346]
      ),
    ];
    for (final (yaw, pitch, expected, matrix) in samples) {
      final frame = buildAvatarFrame(
          definition: controller,
          reducedMotion: true,
          view: (yaw: yaw, pitch: pitch));
      final eyes = frame.commands
          .whereType<AvatarPathCommand>()
          .indexed
          .where((entry) => entry.$2.color?.argbBits == 0xff151515)
          .toList();
      final order = [
        for (final (index, command) in eyes)
          (index, command.path.getBounds().center.dx.round()),
      ];
      final orientation = 'yaw $yaw, pitch $pitch';
      expect(order, expected, reason: orientation);
      if (eyes.isEmpty) continue;
      final (:a, :b, :c, :d, :x, :y) = eyes.first.$2.transform;
      expect([a, b, c, d, x, y],
          orderedEquals(matrix.map((value) => closeTo(value, .001))),
          reason: orientation);
    }
  });

  test('mixed eye shapes follow the reference slice paint order', () {
    // Eye command indices and identity from avatarFrame at upstream e10afe4.
    const samples = [
      ('controller', .4, -.24, [(7, 0), (8, 1)]),
      ('controller', 1.2, .27, [(18, 1), (26, 0)]),
      ('controller', -1.1, .3, [(19, 0), (27, 1)]),
      ('mug', .4, -.24, [(40, 1), (41, 0)]),
      ('mug', 1.2, .27, [(40, 1), (53, 0)]),
      ('mug', -1.1, .3, [(33, 1)]),
      ('sprout', .4, -.24, [(81, 1), (85, 0)]),
      ('sprout', 1.2, .27, [(73, 1), (117, 0)]),
      ('sprout', -1.1, .3, [(122, 1)]),
    ];
    final state = AvatarStateDefinition(
        id: 'mixed',
        builder: (context) => context.base
          ..arc = .35
          ..slit = .4
          ..blink = .25
          ..squintLeft = .3
          ..squintRight = .6
          ..gaze = const Offset(.55, -.4));
    for (final (id, yaw, pitch, expected) in samples) {
      final definition = getAvatarExample(id)!;
      final frame = buildAvatarFrame(
          definition: definition,
          state: state,
          reducedMotion: true,
          view: (yaw: yaw, pitch: pitch));
      final order = [
        for (final (index, command)
            in frame.commands.whereType<AvatarPathCommand>().indexed)
          if (command.color?.argbBits == avatarDefaultEyeColor.argbBits)
            (
              index,
              command.path.getBounds().center.dx < definition.eyes.x ? 0 : 1
            )
      ];
      expect(order, expected, reason: '\$id at yaw \$yaw, pitch \$pitch');
    }
  });

  test('animated ribbon gradients track the reference working and done frames',
      () {
    final mug = getAvatarExample('mug')!;
    // Endpoints, colors, and ordered digests come from upstream e10afe4 liveFrame.
    for (final (state, time, count, expectedDigest, first, last) in [
      (
        AvatarState.working,
        2.6,
        27,
        219350351,
        (
          const Offset(46.02787355371153, 69.09053625664961),
          [0xffffce94, 0xffffd398, 0xffffd79c]
        ),
        (
          const Offset(2.383227074139157, 40.12626996058391),
          [0xffffd692, 0xffffd791, 0xffffd891]
        )
      ),
      (
        AvatarState.done,
        1.1,
        49,
        899698894,
        (
          const Offset(4.0519681348846674, 49.16751151504209),
          [0xffffce94, 0xffffcf95, 0xffffcf95]
        ),
        (
          const Offset(17.617494721981984, 98.71953179479516),
          [0xffca2346, 0xffc82047, 0xffc61d48]
        )
      ),
    ]) {
      final frame = buildAvatarFrame(
          definition: mug,
          state: state,
          time: time,
          stateAge: time,
          size: 96,
          view: (yaw: .65, pitch: 0));
      final fill = frame.commands
          .whereType<AvatarPathCommand>()
          .map((command) => command.gradient)
          .whereType<AvatarLinearGradient>();
      expect(fill, hasLength(count));
      var digest = 0;
      void add(int value) => digest = (31 * digest + value) % 1000000007;
      for (final ribbon in fill) {
        for (final point in [ribbon.from, ribbon.to]) {
          add((point.dx * 10000 + .5).floor());
          add((point.dy * 10000 + .5).floor());
        }
        for (final color in ribbon.colors) {
          add(color.argbBits & 0xffffff);
        }
      }
      expect(digest, expectedDigest, reason: state.name);
      for (final (ribbon, expected) in [
        (fill.first, first),
        (fill.last, last)
      ]) {
        expect((ribbon.from - expected.$1).distance, lessThan(1e-4));
        expect(ribbon.colors.map((color) => color.argbBits), expected.$2);
      }
    }
  });

  test('ribbon gradients match upstream for neutral and saturated colors', () {
    // Ordered RGB stop digests from e10afe4 liveFrame with Mug at 96 px.
    final mug = getAvatarExample('mug')!;
    for (final (rgb, working, done) in [
      (0x000000, 258286517, 505182188),
      (0xffffff, 657202466, 54160839),
      (0xff0000, 218372192, 590273268),
      (0x0000ff, 824597817, 845746111),
      (0x00ff00, 226040985, 405281145),
      (0xff00ff, 533075065, 757950410),
      (0x123456, 96485353, 85319506),
      (0x808080, 787712136, 71705642),
    ]) {
      for (final (state, time, expected) in [
        (AvatarState.working, 2.6, working),
        (AvatarState.done, 1.1, done),
      ]) {
        final frame = buildAvatarFrame(
          definition: mug,
          color: Color(0xff000000 | rgb),
          state: state,
          time: time,
          stateAge: time,
          size: 96,
          view: (yaw: .65, pitch: 0),
        );
        var digest = 0;
        for (final command in frame.commands.whereType<AvatarPathCommand>()) {
          final gradient = command.gradient;
          if (gradient == null) continue;
          for (final color in gradient.colors) {
            digest = (31 * digest + (color.argbBits & 0xffffff)) % 1000000007;
          }
        }
        expect(digest, expected,
            reason: '${rgb.toRadixString(16)} ${state.name}');
      }
    }
  });

  test('vector frames can select the live slice detail for a display size', () {
    final mug = getAvatarExample('mug')!;
    // Upstream liveFrame at yaw offset .65 adds two eye draws to each stack.
    for (final (size, paths) in <(double?, int)>[
      (null, 54),
      (24, 13),
      (48, 20),
      (96, 36),
      (160, 42),
    ]) {
      final frame = buildAvatarFrame(
        definition: mug,
        view: (yaw: .65, pitch: 0),
        reducedMotion: true,
        size: size,
      );
      expect(frame.commands.whereType<AvatarPathCommand>(), hasLength(paths),
          reason: 'size: $size');
    }
  });

  test('live slice selection matches the reference at different sizes', () {
    final sprout = getAvatarExample('sprout')!;
    const sizes = [32.0, 64.0, 96.0, 192.0, 384.0];
    // Body slice counts from upstream liveFrame on both projection stacks.
    const cases = [
      (.3, -.2, [8, 8, 9, 9, 9]),
      (.43, -.15, [18, 26, 34, 56, 74]),
      (.95, .2, [50, 77, 93, 106, 109]),
      (1.57, -.2, [72, 125, 161, 161, 161]),
    ];
    for (final (yaw, pitch, slices) in cases) {
      for (final (index, size) in sizes.indexed) {
        final frame = buildAvatarFrame(
            definition: sprout,
            reducedMotion: true,
            view: (yaw: yaw, pitch: pitch),
            size: size);
        final body = frame.commands.whereType<AvatarPathCommand>().where(
            (command) =>
                command.color?.argbBits == avatarDefaultColor.argbBits);
        expect(body, hasLength(slices[index]),
            reason: 'size $size, yaw $yaw, pitch $pitch');
      }
    }
  });

  test('a replacing mark retains the body until its scale reaches zero', () {
    final mug = getAvatarExample('mug')!;
    final shrinking = buildAvatarFrame(
        definition: mug,
        pose: AvatarPose()..showMark(AvatarMark.dots, .545),
        reducedMotion: true);
    final replaced = buildAvatarFrame(
        definition: mug,
        pose: AvatarPose()..showMark(AvatarMark.dots, .55),
        reducedMotion: true);

    Iterable<AvatarPathCommand> eyes(AvatarVectorFrame frame) =>
        frame.commands.whereType<AvatarPathCommand>().where((command) =>
            command.color?.argbBits == avatarDefaultEyeColor.argbBits);

    expect(eyes(shrinking), hasLength(2));
    expect(eyes(replaced), isEmpty);
  });

  test('captured bounds include transformed marks and celebration ribbons', () {
    final mug = getAvatarExample('mug')!;
    final state = AvatarMarkDefinition(
        id: 'offset-square',
        builder: (_) => [
              AvatarMarkPart.svg('M-1 -1H1V1H-1Z',
                  offset: const Offset(75, -10), scale: 3),
            ]);
    final mark = buildAvatarFrame(
        definition: mug,
        pose: AvatarPose()..showMark(state),
        reducedMotion: true);
    final center = avatarExtent(mug).center + const Offset(75, -10);
    expect((mark.bounds.center - center).distance, lessThan(1e-5));
    expect(mark.bounds.size, const Size(6, 6));

    final celebration = buildAvatarFrame(
        definition: mug, state: AvatarState.done, time: 1.1, stateAge: 1.1);
    expect(celebration.bounds.left, lessThan(0));
    expect(celebration.bounds.bottom, greaterThan(100));
    expect(avatarExtent(mug).contains(celebration.bounds.bottomRight), isTrue);
  });

  test('captured vector frames replay gradients and opacity layers', () async {
    final pose = computeAvatarPose(
        avatarId: definition.id, state: AvatarState.working, time: 2.8);
    const color = Color(0x80ff6a1a);
    final frame = buildAvatarFrame(
        definition: definition, pose: pose, color: color, depth: 0);
    expect(frame.name, definition.name);
    expect(
        frame.commands
            .whereType<AvatarPathCommand>()
            .any((command) => command.gradient != null),
        isTrue);
    expect(frame.commands.whereType<AvatarOpacityLayer>(), isNotEmpty);
    expect(frame.commands.whereType<AvatarEndLayer>().length,
        frame.commands.whereType<AvatarOpacityLayer>().length);
    final firstPath = frame.commands.whereType<AvatarPathCommand>().first;
    final bounds = firstPath.path.getBounds();
    firstPath.path.reset();
    expect(firstPath.path.getBounds(), bounds);

    final recorder = PictureRecorder();
    frame.paint(Canvas(recorder));
    final picture = recorder.endRecording();
    final image = await picture.toImage(100, 100);
    final direct = await renderAvatarImage(
        definition: definition, pose: pose, size: 100, depth: 0, color: color);
    addTearDown(picture.dispose);
    addTearDown(image.dispose);
    addTearDown(direct.dispose);
    final captured = (await image.toByteData(format: ImageByteFormat.rawRgba))!
        .buffer
        .asUint8List();
    final raster = (await direct.toByteData(format: ImageByteFormat.rawRgba))!
        .buffer
        .asUint8List();
    if (kIsWeb) {
      // The export rasterizes in Canvas2D and replay rasterizes in Flutter.
      var error = 0;
      var coverage = 0;
      for (var i = 0; i < captured.length; i++) {
        error += (captured[i] - raster[i]).abs();
        if (i % 4 == 3) coverage += raster[i];
      }
      expect(error / coverage, lessThan(.035));
    } else {
      expect(captured, orderedEquals(raster));
    }
  });

  test('invisible eyes do not split translucent body layers', () {
    final frame = buildAvatarFrame(
      definition: definition,
      color: const Color(0x80ff6a1a),
      eyeColor: const Color(0x00151515),
      pose: AvatarPose(yaw: .8, pitch: .2),
    );
    expect(frame.commands.whereType<AvatarOpacityLayer>(), hasLength(1));
    expect(frame.commands.whereType<AvatarEndLayer>(), hasLength(1));
    expect(
        frame.commands
            .whereType<AvatarPathCommand>()
            .every((command) => command.color?.argbBits == 0xffff6a1a),
        isTrue);
  });

  test('standalone SVG preserves material color, opacity, size, and label', () {
    final svg = renderAvatarSvg(
      definition: definition,
      color: const Color(0x80ff6a1a),
      label: 'Mug & "tea" <hot>',
      size: 120,
      reducedMotion: true,
    );
    expect(svg, startsWith('<svg xmlns="http://www.w3.org/2000/svg"'));
    expect(svg, contains('viewBox="0 0 100 100" width="120" height="120"'));
    expect(svg, contains('aria-label="Mug &amp; &quot;tea&quot; &lt;hot&gt;"'));
    expect(svg, contains('<title>Mug &amp; "tea" &lt;hot&gt;</title>'));
    expect(svg, contains('<g opacity="0.50196">'));
    expect(svg, contains('fill="#ff6a1a"'));
    expect(svg, contains('fill="#151515"'));
    expect(svg, isNot(contains('<image')));
    expect(svg, isNot(contains('@@')));
    final ids =
        RegExp(r'id="([^"]+)"').allMatches(svg).map((m) => m[1]).toSet();
    for (final match in RegExp(r'href="#([^"]+)"').allMatches(svg)) {
      expect(ids, contains(match[1]));
    }
  });

  test('SVG converts Display P3 and clips extended sRGB channels', () {
    final svg = renderAvatarSvg(
      definition: definition,
      reducedMotion: true,
      color: const Color.from(
          alpha: .6,
          red: .75,
          green: .2,
          blue: .5,
          colorSpace: ColorSpace.displayP3),
      eyeColor: const Color.from(
          alpha: 1,
          red: 1.1,
          green: -.1,
          blue: .5,
          colorSpace: ColorSpace.extendedSRGB),
    );
    expect(svg, contains('fill="#d01d82"'));
    expect(svg, contains('fill="#ff0080"'));
    expect(svg, contains('<g opacity="0.6">'));
  });

  test('standalone SVG ribbon gradient IDs survive unrelated pose changes', () {
    String render(AvatarPose pose, [Color color = avatarDefaultColor]) =>
        renderAvatarSvg(definition: definition, pose: pose, color: color);

    List<String> gradientIds(String svg) => [
          for (final gradient
              in RegExp(r'<linearGradient id="([^"]+)"').allMatches(svg))
            gradient[1]!,
        ];

    final pose = AvatarPose(ribbons: 1, sweep: 4);
    final base = gradientIds(render(pose));
    expect(base, isNotEmpty);
    expect(gradientIds(render(pose..showMark(AvatarMark.dots))), base);
    expect(
        gradientIds(render(pose, const Color(0xff3366ff)))
            .toSet()
            .intersection(base.toSet()),
        isEmpty);
  });

  test('SVG exports gradients for ribbons and vectors for marks', () {
    final working = renderAvatarSvg(
      definition: definition,
      pose: computeAvatarPose(
          avatarId: definition.id, state: AvatarState.working, time: 2.8),
    );
    expect(working, contains('<linearGradient'));
    expect(working, contains('fill="url(#oba-'));
    final thinking = renderAvatarSvg(
      definition: definition,
      label: '',
      reducedMotion: true,
      pose: computeAvatarPose(
          avatarId: definition.id,
          state: AvatarState.thinking,
          reducedMotion: true),
    );
    expect(thinking, contains('aria-hidden="true"'));
    expect(thinking, isNot(contains('fill="#151515"')));
    expect(RegExp('<use ').allMatches(thinking), hasLength(3));
  });

  test('SVG thinking dots reuse circular arc outlines', () {
    final svg = renderAvatarSvg(
      definition: definition,
      state: AvatarState.thinking,
      reducedMotion: true,
    );
    final paths = {
      for (final match
          in RegExp(r'<path id="([^"]+)"[^>]+ d="([^"]+)"').allMatches(svg))
        match[1]!: match[2]!,
    };
    final dots = RegExp(r'<use href="#([^"]+)" fill="#ff6a1a"').allMatches(svg);
    expect(dots, hasLength(3));
    expect(dots.map((dot) => dot[1]).toSet(), hasLength(1));
    for (final dot in dots) {
      final source = paths[dot[1]]!;
      expect('A'.allMatches(source), hasLength(2));
      final bounds = parseAvatarPath(source, centered: true).getBounds();
      expect(bounds.width, closeTo(bounds.height, .001));
    }
  });

  test('SVG preserves authored curves for flat bodies and custom marks', () {
    final body = renderAvatarSvg(
      definition: definition,
      depth: 0,
      reducedMotion: true,
    );
    expect(body,
        contains(RegExp(r'<path [^>]+ d="M22(?:\.0)? 20(?:\.0)?L[^"]+C')));
    final mark = AvatarMarkDefinition(
      id: 'curve',
      builder: (_) =>
          [AvatarMarkPart.svg('m-6.1234,-4 q6 -8 12 0 a6 4 0 0 1 -12 0z')],
    );
    final marked = renderAvatarSvg(
      definition: definition,
      pose: AvatarPose()..showMark(mark),
      reducedMotion: true,
    );
    expect(marked, contains(RegExp(r'd="M-6\.1234 -4(?:\.0)?Q[^"]+A[^"]+Z"')));
  });

  test('SVG retains the original curved cutout of a central slice', () {
    final svg = renderAvatarSvg(
      definition: definition,
      depth: 6,
      reducedMotion: true,
      view: (yaw: .3, pitch: 0),
    );
    // Both the handle and its cutout must have cubic commands in one path.
    final path = RegExp(
      r'<path id="([^"]+)" fill-rule="nonzero" d="(M68(?:\.0)? 36(?:\.0)?C[^"]+'
      r'ZM69(?:\.0)? 45(?:\.0)?L[^"]*C[^"]+Z)"',
    ).firstMatch(svg);
    expect(path, isNotNull);
    expect(svg, contains('href="#${path![1]}" fill="#ff6a1a"'));
    final frame = buildAvatarFrame(
      definition: definition,
      depth: 6,
      reducedMotion: true,
      view: (yaw: .3, pitch: 0),
    );
    final command = frame.commands
        .whereType<AvatarPathCommand>()
        .singleWhere((command) => command.svgPath == path[2]);
    expect(command.fillType, PathFillType.nonZero);
    expect(command.path.computeMetrics(), hasLength(2));
  });

  test('SVG preserves quadratic curves on depth and side slices', () {
    final controller = getAvatarExample('controller')!;
    for (final yaw in [.3, 1.57]) {
      final svg = renderAvatarSvg(
        definition: controller,
        reducedMotion: true,
        view: (yaw: yaw, pitch: 0),
      );
      final bodyCurves =
          RegExp(r'<path id="([^"]+)"[^>]* d="[^"]*[Qq][^"]*"').allMatches(svg);
      expect(bodyCurves, isNotEmpty, reason: 'yaw $yaw');
      for (final curve in bodyCurves) {
        expect(svg, contains('href="#${curve[1]}" fill="#ff6a1a"'));
      }
    }
  });

  test('a fully happy SVG eye uses the reference rounded quadratic stroke', () {
    final svg = renderAvatarSvg(
        definition: definition,
        pose: AvatarPose(arc: 1),
        eyeColor: const Color(0x80151515));
    expect(
        svg,
        contains('<path d="M29.2 50.83Q34 41.3 38.8 50.83" fill="none" '
            'stroke="#151515" stroke-width="4" stroke-linecap="round" '
            'stroke-opacity="0.50196"'));
    expect(RegExp('stroke-linecap="round"').allMatches(svg), hasLength(2));
    final frame =
        buildAvatarFrame(definition: definition, pose: AvatarPose(arc: 1));
    final strokes = frame.commands
        .whereType<AvatarPathCommand>()
        .where((command) => command.strokeWidth != null);
    expect(strokes, hasLength(2));
    for (final stroke in strokes) {
      expect(stroke.strokeWidth, closeTo(4.002, .00001));
      expect(stroke.path.computeMetrics().single.isClosed, isFalse);
      expect(stroke.svgPath, matches(r'^M[^Q]+Q[^Z]+$'));
    }
  });

  test('SVG emits native rounded rectangles for pill eyes', () {
    final svg = renderAvatarSvg(definition: definition, pose: AvatarPose());
    expect(
        svg,
        contains('<rect x="30.67" y="39.83" width="6.67" '
            'height="18.34" rx="3.34" fill="#151515"'));
    expect(RegExp(r'<rect [^>]*fill="#151515"').allMatches(svg), hasLength(2));
    final blink =
        renderAvatarSvg(definition: definition, pose: AvatarPose(blink: 1));
    expect(blink, contains('height="3.67" rx="1.83" fill="#151515"'));
  });

  test('SVG keeps curved eye outlines during morphs', () {
    for (final (arc, gaze) in [
      (.4, Offset.zero),
      (.4, const Offset(.35, -.27)),
    ]) {
      final pose = AvatarPose(yaw: 0, pitch: 0, arc: arc, gaze: gaze);
      final svg = renderAvatarSvg(definition: definition, pose: pose);
      final ink = RegExp(r'<use href="#([^"]+)" fill="#151515"')
          .allMatches(svg)
          .map((match) => match[1]!);
      final paths = {
        for (final match
            in RegExp(r'<path id="([^"]+)"[^>]+ d="([^"]+)"').allMatches(svg))
          match[1]!: match[2]!,
      };
      final captured = buildAvatarFrame(definition: definition, pose: pose)
          .commands
          .whereType<AvatarPathCommand>()
          .where((command) => command.color?.argbBits == 0xff151515)
          .toList();
      expect(ink, hasLength(2));
      for (final (index, id) in ink.indexed) {
        final source = paths[id]!;
        expect(captured[index].svgPath, source);
        expect(captured[index].fillType, PathFillType.nonZero);
        expect(source, contains('Q'));
        if (arc == .4 && gaze == Offset.zero && index == 0) {
          // Coordinates from the original Mug's eyePath at this blend.
          expect(source, startsWith('M33.47 41.61Q34 41.52 34.53 41.61'));
        }
        final bounds = parseAvatarPath(source, centered: true).getBounds();
        final reference = captured[index].path.getBounds();
        expect(bounds.topLeft.dx, closeTo(reference.left, .001));
        expect(bounds.topLeft.dy, closeTo(reference.top, .001));
        expect(bounds.bottomRight.dx, closeTo(reference.right, .001));
        expect(bounds.bottomRight.dy, closeTo(reference.bottom, .001));
      }
    }
  });

  test('SVG ribbons keep reference coordinate precision and paint order', () {
    final pose = computeAvatarPose(
        avatarId: definition.id, state: AvatarState.working, time: 2.8);
    final geometry = AvatarGeometry(definition);
    final pieces = geometry.ribbons(pose, geometry.volume(6).bounds);
    final svg = renderAvatarSvg(definition: definition, pose: pose);
    final paths = {
      for (final match
          in RegExp(r'<path id="([^"]+)"[^>]+ d="([^"]+)"').allMatches(svg))
        match[1]!: match[2]!,
    };
    final ribbonIds =
        RegExp(r'<use href="#([^"]+)" fill="url\(').allMatches(svg);
    final expected = [
      for (final front in [false, true])
        ...pieces.where((piece) => piece.front == front),
    ];
    expect(ribbonIds, hasLength(expected.length));
    expect(expected, isNotEmpty);
    final gradients = RegExp(
            r'<linearGradient [^>]*x1="([^"]+)" y1="([^"]+)" x2="([^"]+)" y2="([^"]+)"')
        .allMatches(svg)
        .toList();
    expect(gradients, hasLength(expected.length));
    double rounded(double value) => (value * 100 + .5).floor() / 100;
    for (final (index, match) in ribbonIds.indexed) {
      final piece = expected[index];
      final end = (piece.end - piece.start).distance <= .01
          ? piece.start + const Offset(.01, 0)
          : piece.end;
      expect([
        for (var i = 1; i <= 4; i++) double.parse(gradients[index][i]!)
      ], [
        rounded(piece.start.dx),
        rounded(piece.start.dy),
        rounded(end.dx),
        rounded(end.dy),
      ]);
      final source = paths[match[1]]!;
      final vertices = RegExp(r'[ML](-?[\d.]+) (-?[\d.]+)').allMatches(source);
      expect(vertices, hasLength(expected[index].points.length));
      for (final (vertex, coordinates) in vertices.indexed) {
        final point = expected[index].points[vertex];
        expect(double.parse(coordinates[1]!), rounded(point.dx));
        expect(double.parse(coordinates[2]!), rounded(point.dy));
      }
    }
  });

  test('subpixel ribbon spans use a constant gradient in vector exports', () {
    final mug = getAvatarExample('mug')!;
    final pose = AvatarPose(ribbons: 1, sweep: 2.4);
    final geometry = AvatarGeometry(mug);
    final pieces = geometry.ribbons(pose, geometry.volume(6).bounds);
    final ordered = [
      ...pieces.where((piece) => !piece.front),
      ...pieces.where((piece) => piece.front),
    ];
    final index = ordered
        .indexWhere((piece) => (piece.start - piece.end).distance <= .01);
    expect(index, isNonNegative);

    final gradients = buildAvatarFrame(definition: mug, pose: pose)
        .commands
        .whereType<AvatarPathCommand>()
        .map((command) => command.gradient)
        .whereType<AvatarLinearGradient>()
        .toList();
    expect(gradients, hasLength(ordered.length));
    final gradient = gradients[index];
    expect(gradient.from, ordered[index].start);
    expect(gradient.to, gradient.from + const Offset(.01, 0));
    expect(gradient.colors, everyElement(gradient.colors.first));
    expect(
        RegExp(r'<linearGradient ')
            .allMatches(renderAvatarSvg(definition: mug, pose: pose)),
        hasLength(ordered.length));
  });

  test('SVG rounds the root, slice, and eye matrices like the reference', () {
    final svg = renderAvatarSvg(
      definition: definition,
      state: AvatarState.waiting,
      time: 1.3,
      stateAge: 1.3,
      view: (yaw: .3, pitch: .17),
    );
    // Generated by renderAvatarSvg at upstream e10afe4 for the same options.
    expect(
        svg,
        contains(
            '<g transform="matrix(0.9946 0.1041 -0.1041 0.9946 9.22 -5.39)">'));
    expect(
        svg, contains('transform="matrix(0.9993 0.014 0 0.9249 -0.99 13.87)"'));
    expect(svg,
        contains('transform="matrix(0.9883 0.1273 0 0.9249 1.57 -12.59)"'));
  });

  test('SVG cancels body motion for ribbons and marks like the reference', () {
    String frame(AvatarState state) => renderAvatarSvg(
          definition: definition,
          state: state,
          time: 2.8,
          stateAge: 2.8,
          view: (yaw: .3, pitch: .17),
        );

    // Inverse root for working ribbons and the two placed blocked marks.
    expect(frame(AvatarState.working),
        contains('transform="matrix(0.9927 -0.0553 0.0544 1.0099 -4.3 2.13)"'));
    expect(
        frame(AvatarState.blocked),
        contains(
            'transform="matrix(1.0101 -0.0039 0.004 0.9804 50.45 42.36)"'));
    expect(
        frame(AvatarState.blocked),
        contains(
            'transform="matrix(1.0101 -0.0039 0.004 0.9804 50.58 72.78)"'));
  });

  test('SVG composes rotated marks before cancelling the body transform', () {
    final mark = AvatarMarkDefinition(
      id: 'rotated-dot',
      builder: (_) => [
        AvatarMarkPart.capsule(
            width: 4,
            height: 4,
            offset: const Offset(-17.304999036036, 0),
            turn: .123456,
            scale: 1.234567),
      ],
    );
    final svg = renderAvatarSvg(
      definition: getAvatarExample('mug')!,
      pose: AvatarPose(roll: 4.2, sx: .96, sy: 1.03, lift: -.34)
        ..showMark(mark),
    );
    // Standalone SVG at upstream e10afe4.
    expect(svg,
        contains('transform="matrix(1.2844 0.0601 -0.0645 1.1971 30 53.53)"'));
  });

  test('custom capsule SVG arcs retain fractional radii', () {
    for (final height in [.008, .026]) {
      final mark = AvatarMarkDefinition(
        id: 'tiny-capsule',
        builder: (_) => [
          AvatarMarkPart.capsule(
            width: .008,
            height: height,
            scale: 1024,
            turn: .37,
          ),
        ],
      );
      final pose = AvatarPose()..showMark(mark);
      final frame = buildAvatarFrame(definition: definition, pose: pose);
      final path = frame.commands.whereType<AvatarPathCommand>().single;
      expect(path.svgPath, contains('A0.004 0.004'));
      expect(renderAvatarSvg(definition: definition, pose: pose),
          contains('A0.004 0.004'));
    }
  });

  test('SVG matches the reference dimensions and keeps full slice detail', () {
    // Standalone renderAvatarSvg at upstream e10afe4 draws 52 body slices.
    for (final (size, dimensions) in <(double?, String?)>[
      (null, null),
      (0, null),
      (double.nan, null),
      (1, '8'),
      (24.126, '24.13'),
      (5000, '4096'),
    ]) {
      final svg = renderAvatarSvg(
          definition: definition,
          size: size,
          view: (yaw: .65, pitch: 0),
          reducedMotion: true);
      final openingTag = svg.substring(0, svg.indexOf('>'));
      if (dimensions == null) {
        expect(openingTag, isNot(contains(' width=')));
        expect(openingTag, isNot(contains(' height=')));
      } else {
        expect(
            openingTag, contains('width="$dimensions" height="$dimensions"'));
      }
      expect(RegExp(r'<use ').allMatches(svg), hasLength(52), reason: '$size');
    }
  });

  test('legacy motion presets resolve independently of explicit overrides', () {
    String render({
      AvatarMotion? motion,
      AvatarBehavior? state,
      AvatarMood? mood,
    }) =>
        renderAvatarSvg(
          definition: definition,
          motion: motion,
          state: state,
          mood: mood,
          reducedMotion: true,
        );

    expect(render(motion: AvatarMotion.idle), render());
    expect(render(motion: AvatarMotion.thinking),
        render(state: AvatarState.thinking));
    expect(render(motion: AvatarMotion.happy), render(mood: AvatarMood.happy));
    expect(
        render(motion: AvatarMotion.happy, mood: AvatarMood.neutral), render());
    expect(render(motion: AvatarMotion.thinking, state: AvatarState.working),
        render(state: AvatarState.working));
    expect(render(motion: AvatarMotion.happy, state: AvatarState.waiting),
        render(state: AvatarState.waiting, mood: AvatarMood.happy));
  });

  test('SVG resolves pose options like an explicit pose', () {
    const view = (yaw: .4, pitch: .25);
    final explicit = renderAvatarSvg(
      definition: definition,
      pose: computeAvatarPose(
        avatarId: definition.id,
        state: AvatarState.waiting,
        mood: AvatarMood.happy,
        view: view,
        reducedMotion: true,
      ),
      reducedMotion: true,
    );
    expect(
      renderAvatarSvg(
        definition: definition,
        state: AvatarState.waiting,
        mood: AvatarMood.happy,
        view: view,
        reducedMotion: true,
      ),
      explicit,
    );
  });

  test('SVG exposes the requested viewBox for a padded export', () {
    final svg = renderAvatarSvg(
      definition: definition,
      viewBox: const Rect.fromLTWH(-20, -30, 160, 140),
    );
    expect(svg, contains('viewBox="-20 -30 160 140"'));
  });
}
