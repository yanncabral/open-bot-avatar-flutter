import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/widgets.dart' hide Image;
import 'package:flutter_test/flutter_test.dart';
import 'package:open_bot_avatar/open_bot_avatar.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final definition = getAvatarExample('mug')!;

  testWidgets('material receives the live body view, pose and display density',
      (tester) async {
    final requests = <AvatarMaterialRequest>[];
    final finish = AvatarCustomMaterial(
        id: 'test',
        render: (request) {
          requests.add(request);
          return null;
        });
    final controller = AvatarController();
    addTearDown(controller.dispose);
    tester.view.devicePixelRatio = 6;
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(Center(
      child: OpenBotAvatar(
        definition: definition,
        size: 20,
        controller: controller,
        customMaterial: finish,
        still: true,
      ),
    ));
    final body = requests.last;
    expect(body.shape, isA<AvatarMaterialVolume>());
    expect(body.eyes, hasLength(2));
    expect(body.eyes.first.outline.getBounds().isEmpty, isFalse);
    // Reference uses size / 100 * DPR, just above the 1.2 mesh threshold.
    expect(body.pixelsPerUnit, 20 / 100 * 6);

    controller.view = (yaw: .5, pitch: -.2);
    await tester.pump();
    expect(requests.last.view.cosYaw, closeTo(math.cos(.2), 1e-10));
    expect(requests.last.view.sinPitch, closeTo(0, 1e-10));
    expect(requests.last.shape.bounds, body.shape.bounds);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('custom mark sprites outlive the callback image handle',
      (tester) async {
    final stamp = (await tester.runAsync(_solidImage))!;
    final controller = AvatarController(state: AvatarState.thinking);
    addTearDown(controller.dispose);
    var markRenders = 0;
    final material = AvatarCustomMaterial(
      id: 'test-sprites',
      render: (request) {
        if (request.shape is! AvatarMaterialCapsule) return null;
        markRenders++;
        return (image: stamp, bounds: request.shape.bounds);
      },
    );

    await tester.pumpWidget(Center(
      child: OpenBotAvatar(
        definition: definition,
        controller: controller,
        customMaterial: material,
        still: true,
      ),
    ));
    expect(markRenders, 1);
    stamp.dispose();

    controller.mood = AvatarMood.happy;
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(markRenders, 1);
    await tester.pumpWidget(const SizedBox());
  });

  test('high-density exports keep the logical size and scale material density',
      () async {
    final requests = <AvatarMaterialRequest>[];
    final finish = AvatarCustomMaterial(
        id: 'density',
        render: (request) {
          requests.add(request);
          return null;
        });
    final image = await renderAvatarImage(
        definition: definition,
        size: 20,
        pixelRatio: 6,
        reducedMotion: true,
        customMaterial: finish);
    addTearDown(image.dispose);

    expect(image.width, 120);
    expect(image.height, 120);
    expect(requests.single.pixelsPerUnit, 20 / 100 * 6);
    await expectLater(
        renderAvatarImage(definition: definition, pixelRatio: double.nan),
        throwsArgumentError);
  });

  test('image export composites custom bodies and both kinds of mark',
      () async {
    final stamp = await _solidImage();
    addTearDown(stamp.dispose);
    final requests = <AvatarMaterialRequest>[];
    final finish = AvatarCustomMaterial(
      id: 'stamp',
      margin: 7,
      render: (request) {
        requests.add(request);
        return (image: stamp, bounds: request.shape.bounds);
      },
    );
    final extent = avatarExtent(definition);
    expect(avatarExtent(definition, customMaterial: finish), extent.inflate(7));

    final body = await renderAvatarImage(
        definition: definition, reducedMotion: true, customMaterial: finish);
    addTearDown(body.dispose);
    expect(await _center(body), 0x00ff00ff);
    expect(requests.single.eyes, hasLength(2));

    final mark = AvatarMarkDefinition(
        id: 'mixed',
        builder: (_) => [
              AvatarMarkPart.svg('M-14 -14H14V14H-14Z'),
              AvatarMarkPart.capsule(width: 10, height: 15),
            ]);
    requests.clear();
    final marked = await renderAvatarImage(
      definition: definition,
      customMaterial: finish,
      depth: 0,
      reducedMotion: true,
      pose: AvatarPose()..showMark(mark),
    );
    addTearDown(marked.dispose);
    expect(await _center(marked), 0x00ff00ff);
    expect(requests.map((request) => request.shape), [
      isA<AvatarMaterialVolume>(),
      isA<AvatarMaterialCapsule>(),
    ]);
    for (final request in requests) {
      expect(request.eyes, isEmpty);
      expect(request.view.sinYaw, 0);
      expect(request.color, request.eyeColor);
    }
  });

  test('SVG marks with identical paths use their authored model bounds',
      () async {
    const path = 'M-10 -10H10V10H-10Z';
    const firstBounds = Rect.fromLTWH(-10, -10, 20, 20);
    const secondBounds = Rect.fromLTWH(-30, -20, 50, 50);
    final mark = AvatarMarkDefinition(
      id: 'authored-bounds',
      builder: (_) => [
        AvatarMarkPart.svg(path, bounds: firstBounds),
        AvatarMarkPart.svg(path, bounds: secondBounds),
        AvatarMarkPart.svg(path, bounds: firstBounds),
      ],
    );
    final models = <AvatarVolume>[];
    final finish = AvatarCustomMaterial(
      id: 'capture-mark-bounds',
      render: (request) {
        final shape = request.shape as AvatarMaterialVolume;
        models.add(shape.volume);
        return null;
      },
    );
    final image = await renderAvatarImage(
        definition: getAvatarExample('mug')!,
        customMaterial: finish,
        reducedMotion: true,
        pose: AvatarPose()..showMark(mark));
    addTearDown(image.dispose);
    expect(models.map((model) => model.markPlacement!.center),
        [firstBounds.center, secondBounds.center, firstBounds.center]);
    expect(models[0], same(models[2]));
    // Model scales and extents from upstream e10afe4 outlineModel.
    expect(models[0].markPlacement!.scale, closeTo(2.4, 1e-9));
    expect(models[0].bounds, const Rect.fromLTRB(26, 26, 74, 74));
    expect(models[1].markPlacement!.scale, closeTo(1.68, 1e-9));
    expect(models[1].bounds.left, closeTo(41.6, 1e-9));
    expect(models[1].bounds.top, closeTo(24.8, 1e-9));
  });

  test('null images fall back to the flat finish', () async {
    final finish = AvatarCustomMaterial(id: 'unavailable', render: (_) => null);
    for (final state in [AvatarState.idle, AvatarState.blocked]) {
      final fallback = await renderAvatarImage(
        definition: definition,
        state: state,
        material: AvatarMaterial.glass,
        customMaterial: finish,
        reducedMotion: true,
      );
      addTearDown(fallback.dispose);
      final flat = await renderAvatarImage(
          definition: definition, state: state, reducedMotion: true);
      addTearDown(flat.dispose);
      expect((await fallback.toByteData())!.buffer.asUint8List(),
          (await flat.toByteData())!.buffer.asUint8List());
    }
  });
}

Future<Image> _solidImage() async {
  final recorder = PictureRecorder();
  Canvas(recorder).drawColor(const Color(0xff00ff00), BlendMode.src);
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(2, 2);
  } finally {
    picture.dispose();
  }
}

Future<int> _center(Image image) async {
  final data = (await image.toByteData())!;
  return data
      .getUint32(4 * (image.width * (image.height ~/ 2) + image.width ~/ 2));
}
