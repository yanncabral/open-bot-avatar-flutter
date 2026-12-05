import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_bot_avatar/open_bot_avatar.dart';
import 'package:open_bot_avatar/src/flat_canvas_live.dart';
import 'package:open_bot_avatar/src/fluffy_body.dart'
    show webFluffyContextEpoch;
import 'package:open_bot_avatar/src/painter.dart'
    show AvatarFrame, AvatarGeometry, AvatarPainter;

// Flutter widget tests use software rendering for the asynchronous coat.
const _coatTimeout = Duration(seconds: 30);

void main() {
  testWidgets('invalid widget definitions fail and can be replaced',
      (tester) async {
    final mug = getAvatarExample('mug')!;
    final invalid = AvatarDefinition(
      id: mug.id,
      name: mug.name,
      path: mug.path,
      eyes: const AvatarEyes(x: 200, y: 50, spacing: 16, scale: 1),
    );
    final controller = AvatarController();
    addTearDown(controller.dispose);
    Future<void> show(AvatarDefinition definition) => tester.pumpWidget(
        OpenBotAvatar(definition: definition, controller: controller));

    await show(invalid);
    expect(tester.takeException(), isA<FormatException>());
    await show(mug);
    expect(tester.takeException(), isNull);
    expect(find.byType(CustomPaint), findsOneWidget);
    await show(invalid);
    expect(tester.takeException(), isA<FormatException>());
    controller.state = AvatarState.blocked;
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
    await show(mug);
    expect(tester.takeException(), isNull);
    expect(find.byType(CustomPaint), findsOneWidget);
  });

  for (final (depth, color) in [
    (0.0, const Color(0xfff4f4f4)),
    (6.0, const Color(0xfff4f4f4)),
    (6.0, const Color(0x80f4f4f4)),
  ]) {
    testWidgets('Web canvas updates at depth $depth and opacity ${color.a}',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      final definition = getAvatarExample('mug')!;
      final controller = AvatarController(view: (yaw: .65, pitch: 0));
      addTearDown(controller.dispose);
      final host = GlobalKey();
      await tester.pumpWidget(Center(
        child: RepaintBoundary(
          key: host,
          child: OpenBotAvatar(
            definition: definition,
            controller: controller,
            size: 96,
            depth: depth,
            color: color,
            reducedMotion: true,
          ),
        ),
      ));
      final boundary =
          host.currentContext!.findRenderObject()! as RenderRepaintBoundary;

      Future<List<int>> capture() async {
        final painter = tester
            .widget<CustomPaint>(find.byType(CustomPaint))
            .painter! as AvatarPainter;
        final pose = painter.frame.value.pose;
        final reference = await renderAvatarImage(
          definition: definition,
          pose: pose,
          color: painter.color,
          size: 96,
          depth: depth,
        );
        try {
          final expected = (await reference.toByteData())!.buffer.asUint8List();
          final deadline = DateTime.now().add(const Duration(seconds: 3));
          var missing = 0;
          do {
            await tester.pump();
            final actual = await boundary.toImage();
            try {
              final bytes = (await actual.toByteData())!.buffer.asUint8List();
              missing = 0;
              for (var i = 3; i < expected.length; i += 4) {
                if (bytes[i] != expected[i]) missing++;
              }
              if (missing == 0) return bytes;
            } finally {
              actual.dispose();
            }
            await Future<void>.delayed(const Duration(milliseconds: 10));
          } while (DateTime.now().isBefore(deadline));
          fail('Widget has $missing pixels with unexpected coverage.');
        } finally {
          reference.dispose();
        }
      }

      final front = await tester.runAsync(capture);
      controller.view = (yaw: -1.15, pitch: .6);
      await tester.pump();
      final turned = await tester.runAsync(capture);
      expect(front, isNotNull);
      expect(turned, isNot(front));
      await tester.pumpWidget(const SizedBox());
    }, skip: !kIsWeb);
  }

  test('live Web canvas reuses the texture during root motion', () async {
    final definition = getAvatarExample('mug')!;
    final pose = AvatarPose(yaw: .65);
    final frame = ValueNotifier(AvatarFrame(pose, 0, false));
    final browser = FlatCanvasLive();
    addTearDown(frame.dispose);
    addTearDown(browser.dispose);
    final painter = AvatarPainter(
      geometry: AvatarGeometry(definition),
      frame: frame,
      depth: 6,
      material: AvatarMaterial.flat,
      color: avatarGalleryColors[definition.id]!,
      eyeColor: avatarDefaultEyeColor,
      retainLiveView: true,
      flatCanvasLive: browser,
    );

    Future<List<int>> capture() async {
      final recorder = ui.PictureRecorder();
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

    var uploads = 0;
    browser.addListener(() => uploads++);
    final reference = await renderAvatarImage(
        definition: definition, pose: pose, color: painter.color);
    addTearDown(reference.dispose);
    final expected = (await reference.toByteData())!.buffer.asUint8List();
    await capture();
    final deadline = DateTime.now().add(const Duration(seconds: 3));
    while (uploads == 0 && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final initial = await capture();
    for (var i = 3; i < expected.length; i += 4) {
      expect(initial[i], expected[i], reason: 'Alpha at pixel ${i ~/ 4}');
    }
    expect(uploads, 1);
    frame.value = AvatarFrame(AvatarPose(yaw: .651, lift: 5), 1, false);
    final moved = await capture();
    const rowBytes = 100 * 4;
    expect(moved.sublist(5 * rowBytes), initial.sublist(0, 95 * rowBytes));
    expect(uploads, 1);
  }, skip: !kIsWeb);

  test('live Web canvas holds a fluffy texture until its replacement is ready',
      () async {
    final geometry = AvatarGeometry(getAvatarExample('mug')!);
    final frame = ValueNotifier(AvatarFrame(AvatarPose(), 0, false));
    final browser = FlatCanvasLive();
    addTearDown(frame.dispose);
    addTearDown(browser.dispose);

    final coatRecorder = ui.PictureRecorder();
    Canvas(coatRecorder).drawColor(const Color(0xff773399), BlendMode.src);
    final coatPicture = coatRecorder.endRecording();
    final coat = await coatPicture.toImage(16, 16);
    coatPicture.dispose();
    addTearDown(coat.dispose);
    var preparing = false;
    var hasCoat = true;
    final painter = AvatarPainter(
      geometry: geometry,
      frame: frame,
      depth: 6,
      material: AvatarMaterial.fluffy,
      color: avatarDefaultColor,
      eyeColor: avatarDefaultEyeColor,
      liveBodyImage: () => hasCoat
          ? (image: coat, bounds: const Rect.fromLTWH(40, 40, 20, 20))
          : null,
      liveCoatPending: () => preparing,
      flatCanvasLive: browser,
    );
    final recorder = ui.PictureRecorder();
    painter.paint(Canvas(recorder), const Size.square(96));
    recorder.endRecording().dispose();
    final deadline = DateTime.now().add(_coatTimeout);
    while (!browser.hasTexture && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(browser.hasTexture, isTrue);

    hasCoat = false;
    preparing = true;
    final composedRecorder = ui.PictureRecorder();
    painter.paint(Canvas(composedRecorder), const Size.square(96));
    final composed = composedRecorder.endRecording();
    final image = await composed.toImage(96, 96);
    addTearDown(composed.dispose);
    addTearDown(image.dispose);
    final rgba = (await image.toByteData())!;
    final center = 4 * (48 * 96 + 48);
    expect(List.generate(4, (i) => rgba.getUint8(center + i)),
        [0x77, 0x33, 0x99, 0xff]);

    preparing = false;
    final fallback = ui.PictureRecorder();
    painter.paint(Canvas(fallback), const Size.square(96));
    fallback.endRecording().dispose();
    expect(browser.hasTexture, isFalse);
  }, skip: !kIsWeb);

  testWidgets('native flat widget resolves the eye edge once', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    final definition = getAvatarExample('mug')!;
    final pose = computeAvatarPose(
        avatarId: definition.id,
        state: AvatarState.idle,
        view: (yaw: .65, pitch: .26),
        time: .5,
        stateAge: .5);
    final controller = AvatarController(
        state: AvatarStateDefinition(id: 'flat-eye', builder: (_) => pose));
    addTearDown(controller.dispose);
    final host = GlobalKey();
    await tester.pumpWidget(Center(
      child: TickerMode(
        enabled: false,
        child: RepaintBoundary(
          key: host,
          child: OpenBotAvatar(
            definition: definition,
            controller: controller,
            size: 96,
            color: avatarGalleryColors[definition.id]!,
            reducedMotion: false,
          ),
        ),
      ),
    ));
    await tester.runAsync(() async {
      AvatarPainter painter() =>
          tester.widget<CustomPaint>(find.byType(CustomPaint)).painter!
              as AvatarPainter;
      final clock = Stopwatch()..start();
      while (painter().flatResolver == null && clock.elapsed < _coatTimeout) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
      }
      expect(painter().flatResolver, isNotNull);
      final boundary =
          host.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage();
      try {
        final bytes = (await image.toByteData())!;
        const pixel = 4 * (25 * 96 + 45);
        // Canvas2D at DPR 1 after applying the upstream CSS root transform.
        expect(bytes.getUint8(pixel), closeTo(191, 3));
        expect(bytes.getUint8(pixel + 3), 255);
      } finally {
        image.dispose();
      }
    });
  }, skip: kIsWeb);

  testWidgets('native fluffy widget reuses the fitted Canvas2D coat',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    final definition =
        avatarGallery.firstWhere((avatar) => avatar.id == 'shield');
    final pose = computeAvatarPose(
        avatarId: definition.id,
        state: AvatarState.working,
        view: (yaw: .65, pitch: .26),
        time: .5,
        stateAge: .5);
    final controller = AvatarController(
        state: AvatarStateDefinition(id: 'fitted-coat', builder: (_) => pose));
    addTearDown(controller.dispose);
    final host = GlobalKey();
    await tester.pumpWidget(Center(
      child: RepaintBoundary(
        key: host,
        child: OpenBotAvatar(
          definition: definition,
          controller: controller,
          size: 96,
          material: AvatarMaterial.fluffy,
          color: avatarGalleryColors[definition.id]!,
          reducedMotion: false,
        ),
      ),
    ));
    await tester.runAsync(() async {
      AvatarPainter painter() =>
          tester.widget<CustomPaint>(find.byType(CustomPaint)).painter!
              as AvatarPainter;
      final clock = Stopwatch()..start();
      while (painter().liveBodyImage?.call() == null &&
          clock.elapsed < _coatTimeout) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(painter().liveBodyImage?.call(), isNotNull);
      final boundary =
          host.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage();
      try {
        final bytes = (await image.toByteData())!;
        const pixel = 4 * (84 * 96 + 44);
        // Upstream e10afe4 at DPR 1, after the CSS root transform.
        const expected = [4, 20, 40, 60];
        for (var channel = 0; channel < expected.length; channel++) {
          expect(bytes.getUint8(pixel + channel), closeTo(expected[channel], 3),
              reason: 'channel $channel');
        }
      } finally {
        image.dispose();
      }
    });
  }, skip: kIsWeb);

  for (final (ratio, renderOverlay, x, y, reference) in [
    (1.0, false, 43, 80, [100, 129, 160, 188]),
    (2.0, false, 74, 154, [35, 45, 57, 71]),
    (1.0, true, 22, 13, [145, 153, 156, 156]),
  ]) {
    testWidgets(
        'native glass widget samples its fitted frame at ${ratio}x '
        'with overlay $renderOverlay', (tester) async {
      tester.view.devicePixelRatio = ratio;
      addTearDown(tester.view.resetDevicePixelRatio);
      final definition =
          avatarGallery.firstWhere((avatar) => avatar.id == 'shield');
      final pose = computeAvatarPose(
          avatarId: definition.id,
          state: AvatarState.working,
          view: (yaw: .65, pitch: .26),
          time: .5,
          stateAge: .5);
      if (renderOverlay) {
        // Enter the overlay branch without drawing a ribbon over the sample.
        pose
          ..ribbons = .75
          ..sweep = 0;
      }
      final controller = AvatarController(
          state: AvatarStateDefinition(
              id: 'glass-sampling', builder: (_) => pose));
      addTearDown(controller.dispose);
      final host = GlobalKey();
      await tester.pumpWidget(Center(
        child: TickerMode(
          enabled: false,
          child: RepaintBoundary(
            key: host,
            child: OpenBotAvatar(
              definition: definition,
              controller: controller,
              size: 96,
              material: AvatarMaterial.glass,
              color: avatarGalleryColors[definition.id]!,
              reducedMotion: false,
            ),
          ),
        ),
      ));
      await tester.runAsync(() async {
        AvatarPainter painter() =>
            tester.widget<CustomPaint>(find.byType(CustomPaint)).painter!
                as AvatarPainter;
        final clock = Stopwatch()..start();
        while (painter().surface == null && clock.elapsed < _coatTimeout) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump();
        }
        expect(painter().surface, isNotNull);
        final boundary =
            host.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: ratio);
        try {
          final bytes = (await image.toByteData())!;
          final pixel = 4 * (y * image.width + x);
          // Upstream e10afe4, using the retained or unretained Canvas2D pose.
          for (var channel = 0; channel < reference.length; channel++) {
            expect(
                bytes.getUint8(pixel + channel), closeTo(reference[channel], 2),
                reason: 'channel $channel');
          }
        } finally {
          image.dispose();
        }
      });
    }, skip: kIsWeb);
  }

  for (final material in [AvatarMaterial.glass, AvatarMaterial.fluffy]) {
    testWidgets('the Web ${material.name} widget composes current ribbons',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      final definition = getAvatarExample('mug')!;
      final effect = AvatarStateDefinition(
        id: 'test-ribbons',
        builder: (_) => AvatarPose(
          yaw: .65,
          pitch: .26,
          ribbons: 1,
          cage: 1,
          sweep: 36,
        ),
      );
      final controller = AvatarController(state: effect);
      addTearDown(controller.dispose);
      final host = GlobalKey();
      await tester.pumpWidget(Center(
        child: RepaintBoundary(
          key: host,
          child: OpenBotAvatar(
            definition: definition,
            controller: controller,
            size: 96,
            material: material,
            color: avatarGalleryColors[definition.id]!,
            reducedMotion: false,
          ),
        ),
      ));

      AvatarPainter currentPainter() =>
          tester.widget<CustomPaint>(find.byType(CustomPaint)).painter!
              as AvatarPainter;
      final boundary =
          host.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final matched = await tester.runAsync(() async {
        // A cold WebGL shader compile can exceed the usual coat deadline
        // when Chrome runs the older JS engine with SwiftShader.
        final deadline = DateTime.now().add(const Duration(seconds: 90));
        while (!currentPainter().flatCanvasLive!.hasTexture &&
            DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump(const Duration(milliseconds: 16));
        }
        final painter = currentPainter();
        final browser = painter.flatCanvasLive!;
        expect(browser.hasTexture, isTrue);
        final old = painter.frame.value;
        final expected = await renderAvatarImage(
          definition: definition,
          pose: old.pose,
          time: old.time,
          material: material,
          color: painter.color,
          size: 96,
        );
        await tester.pump();
        final observed = await boundary.toImage();
        try {
          final a = (await observed.toByteData())!.buffer.asUint8List();
          final b = (await expected.toByteData())!.buffer.asUint8List();
          var partialEdges = 0;
          for (var y = 0; y < 96; y++) {
            for (final x in [0, 1, 2, 3, 92, 93, 94, 95]) {
              final offset = 4 * (y * 96 + x) + 3;
              expect(a[offset], b[offset], reason: 'alpha at ($x, $y)');
              if (a[offset] > 0 && a[offset] < 255) partialEdges++;
            }
          }
          expect(partialEdges, greaterThan(0));
        } finally {
          observed.dispose();
          expected.dispose();
        }

        final current = painter.frame as ValueNotifier<AvatarFrame>;
        current.value = AvatarFrame(
          AvatarPose(yaw: .65, pitch: .26, ribbons: 1, cage: 1, sweep: -36),
          old.time,
          false,
        );
        final movedRecorder = ui.PictureRecorder();
        final reused = browser.paint(
            painter, Canvas(movedRecorder), const Size.square(96));
        movedRecorder.endRecording().dispose();
        expect(reused, isFalse, reason: 'The saved ribbons face the other way');

        current.value = AvatarFrame(AvatarPose(), old.time, false);
        final recorder = ui.PictureRecorder();
        painter.paint(Canvas(recorder), const Size.square(96));
        final withoutRibbons = recorder.endRecording();
        try {
          expect(browser.hasTexture, isFalse);
          final image = await withoutRibbons.toImage(96, 96);
          try {
            final data = (await image.toByteData())!;
            for (var y = 0; y < 96; y++) {
              expect(data.getUint8(4 * (y * 96) + 3), 0);
            }
          } finally {
            image.dispose();
          }
        } finally {
          withoutRibbons.dispose();
        }
        return true;
      });
      expect(matched, isTrue);
      await tester.pumpWidget(const SizedBox());
    }, skip: !kIsWeb);
  }

  testWidgets('the scene renderer keeps the controller and uses flat layers',
      (tester) async {
    final controller = AvatarController();
    addTearDown(controller.dispose);
    Future<void> mount(AvatarRenderer renderer) => tester.pumpWidget(Center(
          child: OpenBotAvatar(
            definition: getAvatarExample('mug')!,
            controller: controller,
            material: AvatarMaterial.glass,
            renderer: renderer,
            still: true,
          ),
        ));
    AvatarPainter painter() =>
        tester.widget<CustomPaint>(find.byType(CustomPaint)).painter!
            as AvatarPainter;

    await mount(AvatarRenderer.scene);
    expect(painter().renderer, AvatarRenderer.scene);
    expect(painter().flatThumbnail, isTrue);
    expect(painter().material, AvatarMaterial.flat);
    expect(painter().surface, isNull);
    final idle = painter().frame.value;
    controller.state = AvatarState.waiting;
    expect(painter().frame.value, isNot(same(idle)));
    expect(painter().frame.value.pose.slit, greaterThan(0));

    await mount(AvatarRenderer.canvas);
    expect(painter().flatThumbnail, isFalse);
    expect(painter().material, AvatarMaterial.glass);
    expect(painter().frame.value.pose.slit, greaterThan(0));
    await mount(AvatarRenderer.scene);
    expect(painter().material, AvatarMaterial.flat);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('widget uses the reference half-unit depth steps',
      (tester) async {
    Future<void> mount(double depth) => tester.pumpWidget(Center(
          child: OpenBotAvatar(
            definition: getAvatarExample('mug')!,
            depth: depth,
            still: true,
            material: AvatarMaterial.glass,
          ),
        ));
    double effectiveDepth() {
      final paint = tester.widget<CustomPaint>(find.byType(CustomPaint));
      return (paint.painter! as AvatarPainter).depth;
    }

    for (final (depth, expected) in [
      (.24, 0.0),
      (.25, .5),
      (-2.0, 0.0),
      (19.0, 14.0),
      (double.nan, avatarDefaultDepth),
    ]) {
      await mount(depth);
      expect(effectiveDepth(), expected);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('legacy presets initialize widgets and controllers',
      (tester) async {
    final definition = getAvatarExample('mug')!;
    final controller = AvatarController(
      motion: AvatarMotion.happy,
      state: AvatarState.waiting,
    );
    addTearDown(controller.dispose);
    expect(controller.state, AvatarState.waiting);
    expect(controller.mood, AvatarMood.happy);

    Widget avatar(AvatarMotion motion, {AvatarController? controller}) =>
        Center(
          child: OpenBotAvatar(
            definition: definition,
            motion: motion,
            controller: controller,
            still: true,
          ),
        );

    AvatarPose pose() {
      final paint = tester.widget<CustomPaint>(find.byType(CustomPaint));
      return (paint.painter! as AvatarPainter).frame.value.pose;
    }

    await tester.pumpWidget(avatar(AvatarMotion.thinking));
    expect(pose().marks, isNotEmpty);
    await tester
        .pumpWidget(avatar(AvatarMotion.thinking, controller: controller));
    expect(pose().marks, isEmpty);
    expect(pose().arc, greaterThan(0));
    controller.state = AvatarState.thinking;
    expect(pose().marks, isNotEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('follows platform reduced motion without a MediaQuery',
      (tester) async {
    final dispatcher = tester.binding.platformDispatcher;
    addTearDown(dispatcher.clearAccessibilityFeaturesTestValue);
    dispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    final samples = <bool>[];
    final state = AvatarStateDefinition(
        id: 'track-motion',
        builder: (context) {
          samples.add(context.reducedMotion);
          return context.rest();
        });
    Widget avatar({bool? reducedMotion}) => Center(
          child: OpenBotAvatar(
            definition: getAvatarExample('mug')!,
            state: state,
            reducedMotion: reducedMotion,
          ),
        );

    await tester.pumpWidget(avatar());
    expect(samples, isNotEmpty);
    expect(samples, everyElement(isTrue));
    dispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures();
    await tester.pump();
    expect(samples.last, isFalse);
    await tester.pumpWidget(avatar(reducedMotion: false));
    dispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    await tester.pump();
    expect(samples.last, isFalse);
  });

  testWidgets('applies declarative gaze and view without a controller',
      (tester) async {
    final definition = getAvatarExample('mug')!;
    Widget avatar(Offset lookAt, double yaw, {bool holdGaze = false}) => Center(
          child: OpenBotAvatar(
            definition: definition,
            reducedMotion: true,
            lookAt: lookAt,
            holdGaze: holdGaze,
            view: (yaw: yaw, pitch: 0),
          ),
        );
    AvatarPose pose() =>
        (tester.widget<CustomPaint>(find.byType(CustomPaint)).painter
                as AvatarPainter)
            .frame
            .value
            .pose;
    await tester.pumpWidget(avatar(const Offset(.8, .3), .1));
    final initial = pose();
    expect(initial.gaze.dx, greaterThan(0));

    await tester.pumpWidget(avatar(const Offset(-.8, .3), .4, holdGaze: true));
    expect(pose().gaze, initial.gaze);
    expect(pose().yaw - initial.yaw, closeTo(.3, 1e-8));

    await tester.pumpWidget(avatar(const Offset(-.8, .3), .4));
    expect(pose().gaze.dx, lessThan(0));
  });

  testWidgets('shared controllers can be replaced and detached independently',
      (tester) async {
    final definition = getAvatarExample('mug')!;
    final shared = AvatarController();
    final replacement = AvatarController(state: AvatarState.blocked);
    addTearDown(shared.dispose);
    addTearDown(replacement.dispose);

    Widget avatar(String key, AvatarController controller) => OpenBotAvatar(
          key: ValueKey(key),
          definition: definition,
          controller: controller,
          reducedMotion: true,
        );
    Widget pair(AvatarController? first) => Column(
          children: [
            if (first != null) avatar('first', first),
            avatar('second', shared),
          ],
        );
    List<AvatarFrame> frames() => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((paint) => (paint.painter as AvatarPainter).frame.value)
        .toList();

    await tester.pumpWidget(pair(shared));
    shared.state = AvatarState.thinking;
    await tester.pump();
    expect(frames().map((frame) => frame.pose.marks.single.mark),
        [AvatarMark.dots, AvatarMark.dots]);

    await tester.pumpWidget(pair(replacement));
    final replacedFrame = frames().first;
    expect(replacedFrame.pose.marks.single.mark, AvatarMark.bang);
    shared.state = AvatarState.idle;
    await tester.pump();
    expect(frames().first, same(replacedFrame));
    expect(frames().last.pose.marks, isEmpty);

    await tester.pumpWidget(pair(null));
    final remainingFrame = frames().single;
    replacement.state = AvatarState.done;
    await tester.pump();
    expect(frames().single, same(remainingFrame));
    expect(tester.takeException(), isNull);
  });

  testWidgets('updates pixel density when the view metrics change',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(Center(
      child: OpenBotAvatar(
        definition: getAvatarExample('mug')!,
        still: true,
      ),
    ));
    double density() =>
        (tester.widget<CustomPaint>(find.byType(CustomPaint)).painter!
                as AvatarPainter)
            .devicePixelRatio;

    expect(find.bySemanticsLabel('Mug'), findsOneWidget);
    expect(density(), 1);
    tester.view.devicePixelRatio = 2;
    await tester.pump();
    expect(density(), 2);
  });

  test('bundled definitions round-trip through the JSON contract', () {
    expect(avatarExamples, hasLength(7));
    for (final definition in [...avatarExamples, ...avatarGallery]) {
      final result = validateAvatar(definition.toJson());
      expect(result.ok, isTrue, reason: '${definition.id}: ${result.errors}');
      expect(result.value?.toJson(), definition.toJson());
    }
  });

  test('invalid paths, unknown fields, and eyes outside the body fail', () {
    final box = getAvatarExample('mug')!.toJson();
    expect(validateAvatar({...box, 'extra': true}).ok, isFalse);
    expect(
        validateAvatar({
          ...box,
          'body': {'path': 'M 1 1 Z'}
        }).ok,
        isFalse);
    expect(
        validateAvatar({
          ...box,
          'eyes': {'x': 0, 'y': 0, 'scale': 1, 'spacing': 15}
        }).ok,
        isFalse);
    expect(validateAvatar('invalid').ok, isFalse);
  });

  test('controller updates fields atomically and can clear gaze', () {
    final controller = AvatarController();
    addTearDown(controller.dispose);
    var notifications = 0;
    controller.addListener(() => notifications++);
    controller.update(
        state: AvatarState.working,
        mood: AvatarMood.happy,
        lookAt: const Offset(-1, .5));
    expect(controller.state, AvatarState.working);
    expect(controller.mood, AvatarMood.happy);
    expect(controller.lookAt, const Offset(-1, .5));
    expect(notifications, 1);
    controller.state = AvatarState.working;
    expect(notifications, 1);
    controller.lookAt = null;
    expect(controller.lookAt, isNull);
    expect(notifications, 2);

    controller.update(motion: AvatarMotion.thinking, mood: AvatarMood.happy);
    expect(controller.state, AvatarState.thinking);
    expect(controller.mood, AvatarMood.happy);
    expect(notifications, 3);

    controller.update(motion: AvatarMotion.idle);
    expect(controller.state, AvatarState.idle);
    expect(controller.mood, AvatarMood.neutral);
    expect(notifications, 4);
  });

  testWidgets('Scene export matches a fractional-density widget capture',
      (tester) async {
    const pixelRatio = 2.335;
    const logicalSize = 60;
    const view = (yaw: .43, pitch: -.15);
    final definition = getAvatarExample('sprout')!;
    final key = GlobalKey();
    tester.view.devicePixelRatio = pixelRatio;
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(Center(
      child: RepaintBoundary(
        key: key,
        child: OpenBotAvatar(
          definition: definition,
          size: logicalSize.toDouble(),
          view: view,
          renderer: AvatarRenderer.scene,
          reducedMotion: true,
        ),
      ),
    ));
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final capture = await boundary.toImage(pixelRatio: pixelRatio);
      final exported = await renderAvatarImage(
        definition: definition,
        size: logicalSize,
        pixelRatio: pixelRatio,
        material: AvatarMaterial.glass,
        renderer: AvatarRenderer.scene,
        view: view,
        reducedMotion: true,
      );
      try {
        expect(
            (exported.width, exported.height), (capture.width, capture.height));
        final expected = (await capture.toByteData())!.buffer.asUint8List();
        final actual = (await exported.toByteData())!.buffer.asUint8List();
        var error = 0;
        var peak = 0;
        for (var i = 0; i < actual.length; i++) {
          final delta = (actual[i] - expected[i]).abs();
          error += delta;
          if (delta > peak) peak = delta;
        }
        expect(peak, lessThanOrEqualTo(6));
        expect(error / actual.length, lessThan(.005));
      } finally {
        capture.dispose();
        exported.dispose();
      }
    });
  });

  for (final (material, pixelRatio) in [
    for (final material in AvatarMaterial.values)
      for (final pixelRatio in [2.0, 2.335]) (material, pixelRatio),
  ]) {
    testWidgets(
        'high-density ${material.name} export matches capture at ${pixelRatio}x',
        (tester) async {
      const logicalSize = 60.0;
      const view = (yaw: .43, pitch: -.15);
      final definition = getAvatarExample('sprout')!;
      final key = GlobalKey();
      tester.view.devicePixelRatio = pixelRatio;
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(Center(
        child: RepaintBoundary(
          key: key,
          child: OpenBotAvatar(
              definition: definition,
              size: logicalSize,
              view: view,
              material: material,
              still: true),
        ),
      ));
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final matched = await tester.runAsync(() async {
        bool ready() {
          final paint = tester.widget<CustomPaint>(find.byType(CustomPaint));
          final painter = paint.painter! as AvatarPainter;
          return switch (material) {
            AvatarMaterial.flat => kIsWeb
                ? painter.flatCanvasLive?.hasTexture == true
                : painter.flatResolver != null,
            AvatarMaterial.fluffy => painter.liveBodyImage?.call() != null,
            AvatarMaterial.glass => painter.surface != null,
          };
        }

        final deadline = DateTime.now().add(_coatTimeout);
        while (!ready() && DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await tester.pump();
        }
        expect(ready(), isTrue);
        final live = await boundary.toImage(pixelRatio: pixelRatio);
        final exported = await renderAvatarImage(
            definition: definition,
            size: logicalSize.toInt(),
            pixelRatio: pixelRatio,
            material: material,
            view: view,
            still: true);
        try {
          expect(exported.width, live.width);
          expect(exported.height, live.height);
          final liveBytes = (await live.toByteData())!.buffer.asUint8List();
          final exportBytes =
              (await exported.toByteData())!.buffer.asUint8List();
          expect(
              liveBytes
                  .asMap()
                  .entries
                  .any((entry) => entry.key % 4 == 3 && entry.value > 0),
              isTrue);
          var peak = 0;
          var error = 0;
          for (var i = 0; i < liveBytes.length; i++) {
            final delta = (exportBytes[i] - liveBytes[i]).abs();
            error += delta;
            if (delta > peak) peak = delta;
          }
          // Flutter's scene capture and Picture.toImage can round coverage
          // differently when their transforms include fractional pixels.
          if (pixelRatio == 2) {
            expect(error, 0);
          } else {
            expect(peak, lessThanOrEqualTo(6));
            expect(error / liveBytes.length, lessThan(.005));
          }
          return true;
        } finally {
          live.dispose();
          exported.dispose();
        }
      });
      expect(matched, isTrue);
    });
  }

  for (final material in AvatarMaterial.values) {
    testWidgets('renders every state with ${material.name}', (tester) async {
      final controller = AvatarController();
      final boundary = GlobalKey();
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: RepaintBoundary(
            key: boundary,
            child: OpenBotAvatar(
              definition: getAvatarExample('mug')!,
              material: material,
              controller: controller,
              size: 100,
            ),
          ),
        ),
      ));
      final snapshots = <int>{};
      for (final state in AvatarState.values) {
        controller.update(state: state, mood: AvatarMood.happy);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 500));
        final layer = boundary.currentContext!.findRenderObject()!.debugLayer!
            as OffsetLayer;
        final pixels = await tester.runAsync(() async {
          final image =
              await layer.toImage(const Rect.fromLTWH(0, 0, 100, 100));
          try {
            final bytes =
                await image.toByteData(format: ui.ImageByteFormat.rawRgba);
            return bytes!.buffer.asUint8List();
          } finally {
            image.dispose();
          }
        });
        expect(pixels!.any((value) => value != 0), isTrue, reason: state.name);
        snapshots.add(Object.hashAll(pixels));
      }
      expect(snapshots, hasLength(AvatarState.values.length));
      controller.state = AvatarState.blocked;
      await tester.pump(const Duration(milliseconds: 100));
      controller.state = AvatarState.waiting;
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    });
  }

  testWidgets('follows a pointer outside the avatar and releases on removal',
      (tester) async {
    var sway = 1.0;
    Widget avatar(bool follow) => Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: OpenBotAvatar(
              definition: getAvatarExample('mug')!,
              followPointer: follow,
              reducedMotion: true,
              state: AvatarStateDefinition(
                  id: 'observer',
                  builder: (context) {
                    sway = context.sway;
                    return context.rest();
                  }),
            ),
          ),
        );
    await tester.pumpWidget(avatar(true));
    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(10, 10));
    expect(sway, 1);
    await mouse.moveTo(const Offset(20, 20));
    expect(sway, closeTo(.3, .001));
    await mouse.down(const Offset(20, 20));
    await mouse.cancel();
    expect(sway, closeTo(.3, .001));
    await mouse.removePointer();
    expect(sway, 1);
    final touch = await tester.startGesture(const Offset(20, 20));
    expect(sway, closeTo(.3, .001));
    await touch.cancel();
    expect(sway, 1);
    await mouse.addPointer(location: const Offset(30, 30));
    final otherTouch = await tester.startGesture(const Offset(40, 40));
    await mouse.moveTo(const Offset(50, 50));
    expect(sway, closeTo(.3, .001));
    // A finger lifting clears the window's gaze even if a mouse event
    // supplied the latest target.
    await otherTouch.up();
    expect(sway, 1);
    await mouse.moveTo(const Offset(60, 60));
    expect(sway, closeTo(.3, .001));

    final secondMouse = TestPointer(99, ui.PointerDeviceKind.mouse, 99);
    await tester.sendEventToBinding(
        secondMouse.addPointer(location: const Offset(70, 70)));
    await tester.sendEventToBinding(secondMouse.hover(const Offset(80, 80)));
    expect(sway, closeTo(.3, .001));
    // A pointer leaving the view clears the shared target, regardless of
    // which pointer supplied the last position.
    await mouse.removePointer();
    expect(sway, 1);
    await tester.sendEventToBinding(secondMouse.hover(const Offset(90, 90)));
    expect(sway, closeTo(.3, .001));
    await tester.sendEventToBinding(secondMouse.removePointer());
    await tester.pumpWidget(avatar(false));
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('releases pointer gaze when its view loses focus or is hidden',
      (tester) async {
    final controller = AvatarController();
    addTearDown(controller.dispose);
    addTearDown(() => tester.binding
        .handleAppLifecycleStateChanged(AppLifecycleState.resumed));
    await tester.pumpWidget(Center(
      child: OpenBotAvatar(
        definition: getAvatarExample('mug')!,
        controller: controller,
        followPointer: true,
        reducedMotion: true,
      ),
    ));
    double gazeX() =>
        (tester.widget<CustomPaint>(find.byType(CustomPaint)).painter
                as AvatarPainter)
            .frame
            .value
            .pose
            .gaze
            .dx;
    void unfocus(int viewId) =>
        tester.binding.handleViewFocusChanged(ui.ViewFocusEvent(
          viewId: viewId,
          state: ui.ViewFocusState.unfocused,
          direction: ui.ViewFocusDirection.undefined,
        ));

    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(600, 300));
    await mouse.moveTo(const Offset(610, 300));
    expect(gazeX(), greaterThan(0));
    unfocus(tester.view.viewId + 1);
    expect(gazeX(), greaterThan(0));
    unfocus(tester.view.viewId);
    expect(gazeX(), 0);

    await mouse.moveTo(const Offset(620, 300));
    expect(gazeX(), greaterThan(0));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    expect(gazeX(), 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    controller.lookAt = const Offset(-.5, 0);
    unfocus(tester.view.viewId);
    expect(gazeX(), lessThan(0));
    await mouse.removePointer();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('new followers use the current pointer in the same view',
      (tester) async {
    const first = ValueKey('first');
    const second = ValueKey('second');
    Widget avatar(Key key) => OpenBotAvatar(
          key: key,
          definition: getAvatarExample('mug')!,
          followPointer: true,
          reducedMotion: true,
        );
    Widget group(List<Key> keys) => Center(
          child: Row(
            textDirection: TextDirection.ltr,
            mainAxisSize: MainAxisSize.min,
            children: keys.map(avatar).toList(),
          ),
        );
    double gaze(Key key) {
      final paint = find.descendant(
          of: find.byKey(key), matching: find.byType(CustomPaint));
      final painter =
          tester.widget<CustomPaint>(paint).painter! as AvatarPainter;
      return painter.frame.value.pose.gaze.dx;
    }

    await tester.pumpWidget(group([first]));
    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(650, 300));
    await mouse.moveTo(const Offset(660, 300));
    expect(gaze(first), greaterThan(0));

    await tester.pumpWidget(group([first, second]));
    await tester.pumpAndSettle();
    expect(gaze(second), greaterThan(0));

    await tester.pumpWidget(group([]));
    await tester.pumpWidget(group([second]));
    await tester.pumpAndSettle();
    expect(gaze(second), 0);
    await mouse.removePointer();
  });

  testWidgets('still mode uses the explicit target instead of the pointer',
      (tester) async {
    final controller = AvatarController();
    addTearDown(controller.dispose);
    Widget avatar(bool still) => Center(
          child: OpenBotAvatar(
            definition: getAvatarExample('mug')!,
            controller: controller,
            still: still,
            reducedMotion: true,
            followPointer: true,
          ),
        );
    double gaze() {
      final paint = tester.widget<CustomPaint>(find.byType(CustomPaint));
      return (paint.painter! as AvatarPainter).frame.value.pose.gaze.dx;
    }

    await tester.pumpWidget(avatar(false));
    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(600, 300));
    await mouse.moveTo(const Offset(610, 300));
    expect(gaze(), greaterThan(0));
    controller.holdGaze = true;
    final heldGaze = gaze();

    await tester.pumpWidget(avatar(true));
    expect(gaze(), 0);
    await mouse.moveTo(const Offset(620, 300));
    expect(gaze(), 0);
    controller.lookAt = const Offset(-.5, 0);
    expect(gaze(), lessThan(0));
    controller.lookAt = null;

    await tester.pumpWidget(avatar(false));
    expect(gaze(), heldGaze);
    controller.holdGaze = false;
    await mouse.moveTo(const Offset(630, 300));
    expect(gaze(), greaterThan(0));
    await mouse.removePointer();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('maps pointer gaze through the visible transformed bounds',
      (tester) async {
    final definition = getAvatarExample('mug')!;
    Offset gaze(double scale) => avatarPointerGaze(
        const Offset(545, 300),
        Rect.fromCenter(
            center: const Offset(400, 300),
            width: 100 * scale,
            height: 100 * scale),
        origin: Offset(definition.eyes.x / 100, definition.eyes.y / 100));
    final avatar = OpenBotAvatar(
      definition: definition,
      followPointer: true,
      reducedMotion: true,
    );
    Future<void> mount(double scale) => tester.pumpWidget(
        Center(child: Transform.scale(scale: scale, child: avatar)));
    Offset paintedGaze() {
      final paint = tester.widget<CustomPaint>(find.byType(CustomPaint));
      return (paint.painter! as AvatarPainter).frame.value.pose.gaze;
    }

    await mount(1);
    final pointer =
        await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await pointer.addPointer(location: const Offset(540, 300));
    await pointer.moveTo(const Offset(545, 300));
    expect((paintedGaze() - gaze(1)).distance, lessThan(1e-9));
    await mount(2);
    await tester.pumpAndSettle();
    expect((paintedGaze() - gaze(2)).distance, lessThan(1e-9));
    await pointer.removePointer();
  });

  testWidgets('tracks layout changes under a stationary pointer',
      (tester) async {
    final avatar = OpenBotAvatar(
      definition: getAvatarExample('mug')!,
      followPointer: true,
      reducedMotion: true,
    );
    double gazeX() =>
        (tester.widget<CustomPaint>(find.byType(CustomPaint)).painter
                as AvatarPainter)
            .frame
            .value
            .pose
            .gaze
            .dx;
    await tester
        .pumpWidget(Align(alignment: Alignment.centerLeft, child: avatar));
    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(390, 300));
    await mouse.moveTo(const Offset(400, 300));
    await tester.pumpAndSettle();
    expect(gazeX(), greaterThan(0));

    await tester
        .pumpWidget(Align(alignment: Alignment.centerRight, child: avatar));
    await tester.pumpAndSettle();
    expect(gazeX(), lessThan(0));
    await mouse.removePointer();
  });

  testWidgets('still fluffy renders a mesh again after rotation',
      (tester) async {
    final controller = AvatarController();
    await tester.runAsync(() async {
      Widget avatar(Color color) => Center(
            child: OpenBotAvatar(
              definition: getAvatarExample('mug')!,
              material: AvatarMaterial.fluffy,
              controller: controller,
              size: 64,
              still: true,
              color: color,
            ),
          );
      await tester.pumpWidget(avatar(const Color(0xffff6a1a)));
      AvatarPainter painter() =>
          tester.widget<CustomPaint>(find.byType(CustomPaint)).painter
              as AvatarPainter;
      ui.Image? coat() => painter().liveBodyImage?.call()?.image;
      Future<ui.Image?> waitForCoat() async {
        final deadline = DateTime.now().add(_coatTimeout);
        while (coat() == null && DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await tester.pump();
        }
        return coat();
      }

      final front = await waitForCoat();
      expect(front, isNotNull);
      final attachedPainter = painter();
      controller.view = (yaw: 1, pitch: 0);
      await tester.pump();
      expect(coat(), isNull);
      controller.view = (yaw: 0, pitch: 0);
      expect(coat(), same(front));
      controller.view = (yaw: 1, pitch: 0);
      await tester.pump();
      final turned = await waitForCoat();
      expect(turned, isNotNull);
      expect(turned, isNot(same(front)));
      // The independent shader load may replace the painter once.
      if (painter().surface == attachedPainter.surface) {
        expect(painter(), same(attachedPainter));
      }
      await tester.pumpWidget(avatar(const Color(0x80ff6a1a)));
      expect(coat(), same(turned));
      expect(painter().color, const Color(0x80ff6a1a));
      if (kIsWeb) {
        webFluffyContextEpoch.value++;
        await tester.pump();
        final restored = await waitForCoat();
        expect(restored, isNotNull);
        expect(restored, isNot(same(turned)));
      }
      await tester.pumpWidget(const SizedBox());
    });
    controller.dispose();
  });

  testWidgets('animated fluffy reuses nearby meshes and refreshes after a turn',
      (tester) async {
    final mark = AvatarMarkDefinition(
      id: 'floating-mark',
      builder: (context) => [
        AvatarMarkPart.capsule(width: 6, height: 10),
      ],
    );
    final controller = AvatarController(
      state: AvatarStateDefinition(
          id: 'floating',
          builder: (context) {
            // Eye opening has reached its geometric minimum. A change in
            // blink can still affect the pose without moving the outline.
            return AvatarPose(
              lift: -context.time,
              yaw: -.3 + context.time * .002,
              gaze: Offset(context.time * .2, 0),
              blink: .9 + context.time,
              ribbons: .5,
            )..showMark(mark, (.46 + context.time * .05).clamp(.46, .50));
          }),
    );
    await tester.runAsync(() async {
      await tester.pumpWidget(Center(
        child: OpenBotAvatar(
          definition: getAvatarExample('mug')!,
          material: AvatarMaterial.fluffy,
          controller: controller,
          size: 64,
        ),
      ));
      AvatarPainter painter() =>
          tester.widget<CustomPaint>(find.byType(CustomPaint)).painter
              as AvatarPainter;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      final deadline = DateTime.now().add(_coatTimeout);
      ui.Image? coat;
      do {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
        coat = painter().liveBodyImage?.call()?.image;
      } while (coat == null && DateTime.now().isBefore(deadline));
      expect(coat, isNotNull);
      expect(painter().frame.value.pose.ribbons, greaterThan(.01));
      final markGrowth = painter().frame.value.placedMarks!.single.growth;
      expect(markGrowth, greaterThan(0));
      final lift = painter().frame.value.pose.lift;
      final blink = painter().frame.value.pose.blink;
      final gaze = painter().frame.value.pose.gaze;
      final eyeOffset = painter().geometry.eyeOffset(gaze);
      final scale = AvatarPainter.scaleForBody(painter().frame.value.pose);
      await tester.pump(const Duration(milliseconds: 250));
      expect(painter().frame.value.pose.lift, isNot(lift));
      expect(painter().frame.value.pose.blink, isNot(blink));
      expect(painter().frame.value.pose.gaze, isNot(gaze));
      expect(
          (painter().geometry.eyeOffset(painter().frame.value.pose.gaze) -
                  eyeOffset)
              .distance,
          greaterThan(.05));
      expect(
          painter().frame.value.placedMarks!.single.growth, isNot(markGrowth));
      expect(
          AvatarPainter.scaleForBody(painter().frame.value.pose), isNot(scale));
      expect(painter().liveBodyImage?.call()?.image, same(coat));
      controller.view = (yaw: .001, pitch: 0);
      await tester.pump();
      expect(painter().liveBodyImage?.call()?.image, same(coat));
      controller.view = (yaw: .8, pitch: 0);
      await tester.pump();
      if (kIsWeb) {
        expect(painter().liveBodyImage?.call(), isNull);
      } else {
        expect(painter().liveBodyImage?.call()?.image, same(coat));
        expect(painter().liveBodyPose?.call()?.yaw, lessThan(0));
      }
      // Move away from the in-flight pose and back within its tolerance
      // without letting a second raster job start.
      controller.view = (yaw: .001, pitch: 0);
      controller.view = (yaw: .801, pitch: 0);
      await tester.pump(const Duration(milliseconds: 100));
      final turnDeadline = DateTime.now().add(_coatTimeout);
      ui.Image? turnedCoat;
      do {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
        turnedCoat = painter().liveBodyImage?.call()?.image;
      } while ((turnedCoat == null || identical(turnedCoat, coat)) &&
          DateTime.now().isBefore(turnDeadline));
      expect(turnedCoat, isNotNull);
      expect(turnedCoat, isNot(same(coat)));
      await tester.pumpWidget(const SizedBox());
    });
    controller.dispose();
  });

  testWidgets('fluffy widget caches zero-depth state mark images',
      (tester) async {
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetDevicePixelRatio);
    var scale = .25;
    final mark = AvatarMarkDefinition(
        id: 'paired',
        builder: (_) => [
              AvatarMarkPart.capsule(
                  width: 10,
                  height: 18,
                  scale: scale,
                  offset: const Offset(-12, 0)),
              AvatarMarkPart.svg('M0 -8L8 0L0 8L-8 0Z',
                  scale: scale, offset: const Offset(12, 0)),
            ]);
    final state = AvatarStateDefinition(
      id: 'marks',
      builder: (context) => context.base..showMark(mark),
    );
    final controller = AvatarController(state: state);
    addTearDown(controller.dispose);
    await tester.runAsync(() async {
      await tester.pumpWidget(Center(
          child: OpenBotAvatar(
        definition: getAvatarExample('mug')!,
        material: AvatarMaterial.fluffy,
        depth: 0,
        controller: controller,
        still: true,
        size: 64,
      )));
      AvatarPainter painter() =>
          tester.widget<CustomPaint>(find.byType(CustomPaint)).painter
              as AvatarPainter;
      final deadline = DateTime.now().add(_coatTimeout);
      while (painter().markImages.length < 2 &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
      final images =
          painter().markImages.values.map((entry) => entry.image).toList();
      expect(images, hasLength(2));
      int capsuleWidth() => painter()
          .markImages[const Rect.fromLTWH(-5, -9, 10, 18)]!
          .image
          .width;
      expect(capsuleWidth(), 64);
      scale = 2;
      controller.mood = AvatarMood.happy;
      await tester.pump();
      expect(painter().frame.value.placedMarks!.first.part.scale, 2);
      expect(painter().markImages.values.map((entry) => entry.image),
          orderedEquals(images));
      tester.view.devicePixelRatio = 1;
      await tester.pump();
      final resizedDeadline = DateTime.now().add(_coatTimeout);
      while (capsuleWidth() != 32 && DateTime.now().isBefore(resizedDeadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
      expect(capsuleWidth(), 32);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('all visible fluffy mark parts retain their material',
      (tester) async {
    final mark = AvatarMarkDefinition(
      id: 'many-capsules',
      builder: (_) => [
        for (var i = 0; i < 13; i++)
          AvatarMarkPart.capsule(width: 3 + i / 2, height: 10),
      ],
    );
    final state = AvatarStateDefinition(
      id: 'many-mark-parts',
      builder: (context) => context.base..showMark(mark),
    );
    final controller = AvatarController(state: state);
    addTearDown(controller.dispose);
    await tester.runAsync(() async {
      await tester.pumpWidget(Center(
        child: OpenBotAvatar(
          definition: getAvatarExample('mug')!,
          material: AvatarMaterial.fluffy,
          controller: controller,
          depth: 0,
          size: 64,
          still: true,
        ),
      ));
      int ready() {
        final paint = tester.widget<CustomPaint>(find.byType(CustomPaint));
        return (paint.painter! as AvatarPainter).markImages.length;
      }

      final deadline = DateTime.now().add(_coatTimeout);
      while (ready() < 13 && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
      expect(ready(), 13);
      controller.state = AvatarState.idle;
      await tester.pump();
      expect(ready(), lessThanOrEqualTo(12));
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('glass prepares the capsule before the hidden body atlas',
      (tester) async {
    final controller = AvatarController(state: AvatarState.blocked);
    addTearDown(controller.dispose);
    await tester.runAsync(() async {
      await tester.pumpWidget(Center(
        child: OpenBotAvatar(
          definition: getAvatarExample('mug')!,
          controller: controller,
          material: AvatarMaterial.glass,
          size: 64,
          still: true,
        ),
      ));
      AvatarPainter painter() =>
          tester.widget<CustomPaint>(find.byType(CustomPaint)).painter
              as AvatarPainter;
      Future<void> waitFor(bool Function() ready) async {
        final deadline = DateTime.now().add(_coatTimeout);
        while (!ready() && DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await tester.pump();
        }
        expect(ready(), isTrue);
      }

      await waitFor(() => painter().capsuleSurface != null);
      expect(painter().surface, isNull);

      controller.state = AvatarState.idle;
      await tester.pump();
      await waitFor(() => painter().surface != null);
      expect(painter().capsuleSurface, isNotNull);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('zero-depth glass marks follow pixel density in both directions',
      (tester) async {
    const outline = 'M-30 -30H30V30H-30Z';
    final mark = AvatarMarkDefinition(
      id: 'square',
      builder: (_) => [
        AvatarMarkPart.svg(outline),
        AvatarMarkPart.capsule(width: 10, height: 15),
      ],
    );
    final state = AvatarStateDefinition(
      id: 'glass-mark',
      builder: (context) => context.base..showMark(mark),
    );
    final controller = AvatarController();
    addTearDown(controller.dispose);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(() async {
      tester.view.devicePixelRatio = 2;
      await tester.pumpWidget(Center(
        child: OpenBotAvatar(
          definition: getAvatarExample('mug')!,
          material: AvatarMaterial.glass,
          depth: 0,
          size: 64,
          controller: controller,
          still: true,
        ),
      ));
      AvatarPainter painter() =>
          tester.widget<CustomPaint>(find.byType(CustomPaint)).painter
              as AvatarPainter;
      expect(painter().surface, isNull);
      controller.state = state;
      await tester.pump();
      final outlineKey = AvatarMarkPart.svg(outline).outlineKey;
      bool? quality() => painter().markSurfaces[outlineKey]?.highQuality;
      Future<void> expectQuality(bool expected) async {
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while ((quality() != expected || painter().surface == null) &&
            DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await tester.pump();
        }
        expect(quality(), expected);
        expect(painter().surface, isNotNull);
      }

      await expectQuality(true);
      tester.view.devicePixelRatio = 1;
      await tester.pump();
      await expectQuality(false);
      tester.view.devicePixelRatio = 2;
      await tester.pump();
      await expectQuality(true);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('still mode uses static custom poses and updates from controller',
      (tester) async {
    final controller = AvatarController();
    var frames = 0;
    controller.state = AvatarStateDefinition(
        id: 'resting',
        builder: (context) {
          frames++;
          return context.base..showMark(AvatarMark.dots);
        });
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: OpenBotAvatar(
          definition: avatarExamples.first,
          controller: controller,
          still: true),
    ));
    final initial = frames;
    await tester.pump(const Duration(seconds: 5));
    expect(frames, initial);
    controller.mood = AvatarMood.happy;
    await tester.pump();
    expect(frames, greaterThan(initial));
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('switching to still mode samples the initial custom pose',
      (tester) async {
    final samples = <(double, double)>[];
    final state = AvatarStateDefinition(
      id: 'sample-clock',
      startAge: .4,
      builder: (context) {
        samples.add((context.time, context.stateAge));
        return context.base;
      },
    );
    Widget avatar(bool still) => Center(
          child: OpenBotAvatar(
            definition: getAvatarExample('mug')!,
            state: state,
            still: still,
          ),
        );

    await tester.pumpWidget(avatar(false));
    await tester.pump(const Duration(seconds: 1));
    expect(samples.last.$2, greaterThan(.4));
    final before = samples.last.$1;
    await tester.pumpWidget(avatar(true));
    expect(samples.last, (0.0, .4));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(avatar(false));
    expect(samples.last.$2, greaterThan(.4));
    expect(samples.last.$1, closeTo(before + 1, 1e-8));
  });

  testWidgets('still controller updates do not consume the initial live age',
      (tester) async {
    final controller = AvatarController();
    final sampled = <double?>[];
    final liveState = AvatarStateDefinition(
      id: 'live-start',
      startAge: .75,
      builder: (context) {
        sampled.add(context.explicitStateAge);
        return context.base;
      },
    );
    Widget avatar(bool still) => Center(
          child: OpenBotAvatar(
            definition: avatarExamples.first,
            controller: controller,
            still: still,
          ),
        );

    await tester.pumpWidget(avatar(true));
    controller.state = liveState;
    await tester.pump();
    expect(sampled.last, isNull);
    await tester.pumpWidget(avatar(false));
    expect(sampled.last, .75);

    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });
}
