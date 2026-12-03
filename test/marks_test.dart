import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_bot_avatar/open_bot_avatar.dart';
import 'package:open_bot_avatar/src/painter.dart';
import 'package:open_bot_avatar/src/surface_renderer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final diamond = AvatarMarkDefinition(
    id: 'diamond',
    builder: (context) => [
      AvatarMarkPart.svg('M0 -16L16 0L0 16L-16 0Z'),
    ],
  );
  final badge = AvatarStateDefinition(
    id: 'badge',
    builder: (context) => context.base..showMark(diamond),
  );

  test('bang uses the reference spacing and wraps negative animation time', () {
    // Sampled from the reference at e10afe4.
    const unit = 34.515151515151516;
    final still = AvatarMark.bang.parts((unit: unit, time: 0, still: true));
    expect(still.map((part) => part.offset.dy), [-5.695, 10.354545454545455]);

    final jumping =
        AvatarMark.bang.parts((unit: unit, time: -4.95, still: false));
    expect(jumping.first.offset.dy, closeTo(-8.320467747548316, 1e-12));
    expect(jumping.last.offset.dy, closeTo(9.173084968148714, 1e-12));
    for (final part in jumping) {
      expect(part.turn, closeTo(-.03252238514677079, 1e-12));
    }
  });

  test('diamond stroke scale matches the reference scanline convention', () {
    final outline =
        diamond.parts((unit: 50, time: 0, still: true)).single.outline!;
    final volume = AvatarVolume.forMark(outline)!;
    expect(volume.markPlacement!.scale, closeTo(2.12132034, .0001));
    expect(volume.bounds.left, closeTo(16.0589, .001));
    expect(volume.bounds.right, closeTo(83.9411, .001));
    expect(volume.bounds.top, closeTo(16.0589, .001));
    expect(volume.bounds.bottom, closeTo(83.9411, .001));
  });

  test('curved SVG marks match the reference model stroke and bounds', () {
    const source = 'M-20 0Q0 -20 20 0Q0 20 -20 0Z';
    final mark = AvatarMarkPart.svg(source);
    final volume = AvatarVolume.forMark(mark.outline!, svg: source)!;
    expect(volume.markPlacement!.scale, closeTo(2.079983168913918, 1e-9));
    expect(volume.bounds.left, closeTo(8.4, 1e-9));
    expect(volume.bounds.top, closeTo(29.219100091827364, 1e-9));
    expect(volume.bounds.right, closeTo(91.6, 1e-9));
    expect(volume.bounds.bottom, closeTo(70.78089990817263, 1e-9));
  });

  test('custom SVG marks accept compact arc flags in flat and SVG output', () {
    const compact = 'M-8 0A8 8 0 018 0 8 8 0 01-8 0Z';
    const spaced = 'M-8 0A8 8 0 0 1 8 0A8 8 0 0 1 -8 0Z';
    final part = AvatarMarkPart.svg(compact);
    final other = AvatarMarkPart.svg(spaced);
    expect(part.bounds, other.bounds);
    expect(part.outline!.contains(Offset.zero), isTrue);
    // The reference draws a flat path when its stricter material parser fails.
    expect(AvatarVolume.forMark(part.outline!, svg: compact), isNull);
    final mark = AvatarMarkDefinition(id: 'compact', builder: (_) => [part]);
    final svg = renderAvatarSvg(
        definition: getAvatarExample('mug')!,
        pose: AvatarPose()..showMark(mark));
    expect(svg, contains('d="$spaced"'));
  });

  test('joined flags keep all implicit arc commands in a custom mark', () {
    const compact = 'M0 0A1 1 0 01 1 0 1 1 0 01 1 1 1 1 0 01 0 1 1 1 0 01 0 0 '
        '1 1 0 01 1 0 1 1 0 01 1 1 1 1 0 01 0 0Z';
    const spaced = 'M0 0A1 1 0 0 1 1 0A1 1 0 0 1 1 1A1 1 0 0 1 0 1'
        'A1 1 0 0 1 0 0A1 1 0 0 1 1 0A1 1 0 0 1 1 1A1 1 0 0 1 0 0Z';
    final part = AvatarMarkPart.svg(compact);
    final mark = AvatarMarkDefinition(id: 'repeated', builder: (_) => [part]);
    final svg = renderAvatarSvg(
        definition: getAvatarExample('mug')!,
        pose: AvatarPose()..showMark(mark));
    expect(part.bounds, AvatarMarkPart.svg(spaced).bounds);
    expect(svg, contains('d="$spaced"'));
  });

  test('custom marks close contours that continue after an SVG close', () {
    const path = 'M0 0H8V8ZZv-8h-8z';
    const expanded = 'M0 0L8 0L8 8ZM0 0L0 -8L-8 -8Z';
    final part = AvatarMarkPart.svg(path);
    expect(part.outline!.contains(const Offset(6, 2)), isTrue);
    expect(part.outline!.contains(const Offset(-2, -6)), isTrue);
    final mark = AvatarMarkDefinition(id: 'closed', builder: (_) => [part]);
    expect(
        renderAvatarSvg(
            definition: getAvatarExample('mug')!,
            pose: AvatarPose()..showMark(mark)),
        contains('d="$expanded"'));
  });

  test('marks discard authored boxes with overflowing dimensions', () {
    const path = 'M-2 -2H2V2H-2Z';
    final valid = AvatarMarkPart.svg(path);
    final mark = AvatarMarkDefinition(
        id: 'bounds',
        builder: (_) => [
              AvatarMarkPart.svg(path,
                  bounds: const Rect.fromLTRB(-1e308, -2, 1e308, 2)),
              valid,
              AvatarMarkPart.svg(path,
                  bounds: const Rect.fromLTRB(-2, -1e308, 2, 1e308)),
            ]);
    final frame = AvatarFrame(AvatarPose()..showMark(mark), 0, true);
    expect(
        frame
            .layoutMarks(const Rect.fromLTWH(20, 20, 60, 60), 0)
            .map((entry) => entry.part),
        [valid]);
  });

  test('blend orders marks by ID and uses the destination definition', () {
    final other = AvatarMarkDefinition(id: 'diamond', builder: (_) => []);
    final first = AvatarPose()
      ..showMark(diamond)
      ..showMark(AvatarMark.dots);
    final next = AvatarPose()
      ..showMark(other, .5)
      ..showMark(AvatarMark.bang);
    final mixed = AvatarPose.blend(first, next, .5);
    expect(mixed.marks.map((m) => m.mark.id), ['bang', 'diamond', 'dots']);
    expect(mixed.marks[1].mark, same(other));
    expect(mixed.marks[1].weight, .75);
    expect(mixed.dots, .5);
    expect(mixed.bang, .5);
  });

  test('positive infinite weights reach full growth like upstream', () {
    final state = AvatarStateDefinition(
      id: 'mark-weights',
      builder: (_) => AvatarPose(dots: double.infinity)
        ..showMark(diamond, double.infinity)
        ..showMark(AvatarMark.bang, double.nan),
    );
    final pose = computeAvatarPose(avatarId: 'mug', state: state);
    expect(pose.marks, [
      (mark: diamond, weight: 1.0),
      (mark: AvatarMark.dots, weight: 1.0),
    ]);
    pose.showMark(diamond, double.negativeInfinity);
    expect(pose.marks.single.mark, AvatarMark.dots);
  });

  test('setting a mark replaces or clears any previous mark with its ID', () {
    final custom = AvatarMarkDefinition(id: 'dots', builder: (_) => []);
    final pose = AvatarPose(dots: 1)..showMark(custom, .75);
    expect(pose.marks.single, (mark: custom, weight: .75));

    pose.showMark(AvatarMark.dots, .5);
    expect(pose.marks.single, (mark: AvatarMark.dots, weight: .5));

    pose
      ..showMark(custom)
      ..showMark(custom, 0);
    expect(pose.marks, isEmpty);

    pose
      ..showMark(custom)
      ..showMark(AvatarMark.dots, 0);
    expect(pose.marks, isEmpty);
  });

  test('mark layout skips zero-area parts and keeps drawable siblings', () {
    final line = AvatarMarkPart.svg('M0 0L10 0Z');
    final dot = AvatarMarkPart.capsule(width: 4, height: 4);
    final mark =
        AvatarMarkDefinition(id: 'mixed-outline', builder: (_) => [line, dot]);
    final frame = AvatarFrame(AvatarPose()..showMark(mark), 0, true);
    final placed = frame.layoutMarks(const Rect.fromLTWH(0, 0, 100, 100), 0);

    expect(placed, hasLength(1));
    expect(placed.single.part, same(dot));
    expect(placed.single.growth, 1);
  });

  test('flat mark outlines use the reference rounded arc coordinates', () {
    final frame = buildAvatarFrame(
      definition: getAvatarExample('controller')!,
      state: AvatarState.blocked,
      reducedMotion: true,
    );

    // Controller's bar and dot paths from avatarFrame at e10afe4.
    final bounds = frame.commands
        .whereType<AvatarPathCommand>()
        .map((command) => command.path.getBounds())
        .toList();
    expect(bounds, hasLength(2));
    expect(bounds.first.width, closeTo(12.52, 1e-5));
    expect(bounds.first.height, closeTo(29.80, 1e-5));
    expect(bounds.last.width, closeTo(13.70, 1e-5));
    expect(bounds.last.height, closeTo(13.70, 1e-5));
  });

  test('marks retain tiny nonzero scales in captured vector frames', () {
    final mark = AvatarMarkDefinition(
      id: 'scaled',
      builder: (_) => [
        for (final scale in [0.0, .00009, -.00009])
          AvatarMarkPart.capsule(width: 20, height: 20, scale: scale),
      ],
    );
    final frame = buildAvatarFrame(
      definition: getAvatarExample('mug')!,
      pose: AvatarPose()..showMark(mark),
      reducedMotion: true,
    );

    final scales = frame.commands
        .whereType<AvatarPathCommand>()
        .map((command) => command.transform.a);
    expect(scales, [.00009, -.00009]);
  });

  test('mark placement keeps the finite axis when an offset is invalid', () {
    AvatarAffineTransform placement(Offset offset) {
      final mark = AvatarMarkDefinition(
        id: 'partial-offset',
        builder: (_) => [
          AvatarMarkPart.capsule(
            width: 20,
            height: 20,
            offset: offset,
            turn: .35,
          ),
        ],
      );
      return buildAvatarFrame(
        definition: getAvatarExample('mug')!,
        pose: AvatarPose()..showMark(mark, .8),
        reducedMotion: true,
      ).commands.whereType<AvatarPathCommand>().last.transform;
    }

    for (final (given, expected) in [
      (const Offset(double.nan, 12), const Offset(0, 12)),
      (const Offset(-9, double.infinity), const Offset(-9, 0)),
    ]) {
      final actual = placement(given);
      final reference = placement(expected);
      expect(actual, reference);
    }
  });

  testWidgets('controller switches the body to a custom SVG mark',
      (tester) async {
    final controller = AvatarController();
    final boundary = GlobalKey();
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: Center(
          child: RepaintBoundary(
        key: boundary,
        child: OpenBotAvatar(
            definition: getAvatarExample('controller')!,
            controller: controller,
            still: true),
      )),
    ));
    controller.state = badge;
    await tester.pump();
    final render =
        boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final samples = await tester.runAsync(() async {
      final image = await render.toImage();
      try {
        final data =
            (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        return [
          for (final x in [25, 49, 75]) data.getUint8((50 * 100 + x) * 4 + 3)
        ];
      } finally {
        image.dispose();
      }
    });
    expect(samples, [0, 255, 0]);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  for (final material in [AvatarMaterial.fluffy, AvatarMaterial.glass]) {
    test('custom SVG mark uses ${material.name} lighting', () async {
      final definition = getAvatarExample('controller')!;
      final geometry = AvatarGeometry(definition);
      final part = diamond.parts((unit: 50, time: 0, still: true)).single;
      final renderer = await SurfaceRenderer.load(
        AvatarVolume.forMark(part.outline!)!,
        highQuality: false,
        fluffy: material == AvatarMaterial.fluffy,
      );
      addTearDown(renderer.dispose);
      final frame =
          ValueNotifier(AvatarFrame(AvatarPose()..showMark(diamond), 0, true));
      addTearDown(frame.dispose);
      final recorder = ui.PictureRecorder();
      AvatarPainter(
        geometry: geometry,
        frame: frame,
        depth: 6,
        material: material,
        color: const Color(0xffff6a1a),
        eyeColor: const Color(0xff151515),
        markSurfaces: {part.outlineKey!: renderer},
      ).paint(Canvas(recorder), const Size(100, 100));
      final picture = recorder.endRecording();
      final image = await picture.toImage(100, 100);
      try {
        final data =
            (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        int channel(int x, int y, int index) =>
            data.getUint8((y * 100 + x) * 4 + index);
        expect(channel(20, 50, 3), 0);
        expect(channel(50, 50, 3),
            material == AvatarMaterial.glass ? inInclusiveRange(30, 245) : 255);
        expect([channel(50, 50, 0), channel(50, 50, 1), channel(50, 50, 2)],
            isNot([255, 106, 26]));
      } finally {
        image.dispose();
        picture.dispose();
      }
    });
  }
}
