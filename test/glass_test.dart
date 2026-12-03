import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter_test/flutter_test.dart';
import 'package:open_bot_avatar/open_bot_avatar.dart';
import 'package:open_bot_avatar/src/definition.dart';
import 'package:open_bot_avatar/src/painter.dart'
    show AvatarFrame, AvatarGeometry, AvatarPainter;
import 'package:open_bot_avatar/src/surface_renderer.dart';
import 'package:open_bot_avatar/src/volume.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a superseded glass request skips the distance atlas upload', () async {
    final volume = AvatarGeometry(getAvatarExample('mug')!).volume(6);
    var images = 0;
    var checks = 0;
    final previous = Image.onCreate;
    Image.onCreate = (image) {
      images++;
      previous?.call(image);
    };
    try {
      await expectLater(
          SurfaceRenderer.load(volume,
              highQuality: true, isObsolete: () => ++checks > 1),
          throwsA(isA<Exception>()));
      expect(checks, 2);
      expect(images, 0);
    } finally {
      Image.onCreate = previous;
    }
  });

  test('glass raster keeps the reference size at an integer pixel boundary',
      () async {
    final volume = AvatarGeometry(getAvatarExample('mug')!).volume(6);
    final renderer = await SurfaceRenderer.load(volume, highQuality: false);
    addTearDown(renderer.dispose);
    final recorder = PictureRecorder();
    final widths = <int>[];
    final previous = Image.onCreate;
    Image.onCreate = (image) {
      widths.add(image.width);
      previous?.call(image);
    };
    try {
      renderer.body(
        Canvas(recorder),
        eyes: const [],
        eyeScale: 1,
        color: avatarDefaultColor,
        ink: const Color(0),
        // Upstream Mug has a 124-unit square at depth 6. Multiplication
        // yields 44 here, while 124 / (1 / (44 / 124)) rounds above it.
        pixelsPerUnit: 44 / 124,
        cy: 1,
        sy: 0,
        cp: 1,
        sp: 0,
      );
      expect(widths, [44]);
    } finally {
      Image.onCreate = previous;
      recorder.endRecording().dispose();
    }
  });

  test('glass capsules reject aspects beyond the shader range', () async {
    final volume = AvatarGeometry(getAvatarExample('mug')!).volume(0);
    final renderer = await SurfaceRenderer.load(volume, highQuality: false);
    addTearDown(renderer.dispose);
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    try {
      expect(
        renderer.capsule(canvas, const Rect.fromLTWH(0, 0, 1e-310, 10),
            avatarDefaultColor, 1),
        isFalse,
      );
      expect(
        renderer.capsule(
            canvas, const Rect.fromLTWH(0, 0, 4, 12), avatarDefaultColor, 1),
        isTrue,
      );
    } finally {
      recorder.endRecording().dispose();
    }
  });

  test('glass capsules reuse a sprite across renderers and mark sizes',
      () async {
    final mug = getAvatarExample('mug')!;
    final volume = AvatarVolume(parseAvatarPath(mug.path), mug.eyes, 6);
    final first = await SurfaceRenderer.load(volume, highQuality: false);
    final second = await SurfaceRenderer.load(volume, highQuality: true);
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    const color = Color(0xff8cd9e7);
    const short = Rect.fromLTWH(0, 0, 10, 18);
    const tall = Rect.fromLTWH(20, 0, 10, 26);
    var allocations = 0;
    final previous = Image.onCreate;
    Image.onCreate = (image) {
      allocations++;
      previous?.call(image);
    };
    try {
      first.capsule(canvas, short, color, 1);
      first.capsule(canvas, tall, color, 1);
      second.capsule(canvas, short, color.withValues(alpha: .5), 1);
      expect(allocations, 2);
    } finally {
      Image.onCreate = previous;
      recorder.endRecording().dispose();
    }
  });

  test('glass atlas keeps the reflected ghost plane and a hollow handle', () {
    final mug = getAvatarExample('mug')!;
    final volume = AvatarVolume(parseAvatarPath(mug.path), mug.eyes, 6);
    final field = SurfaceField.bake(volume, highQuality: false);
    double sample(double x, double y, int z) {
      final i = ((x - field.origin.dx) / field.stepXY).round();
      final j = ((y - field.origin.dy) / field.stepXY).round();
      return _atlasDistance(field, i, j, z);
    }

    expect(sample(42, 49, 1), greaterThan(0));
    expect(sample(75, 53, 1), lessThan(0));
    expect(sample(42, 49, 0), sample(42, 49, 2));
  });

  test(
      'glass atlas preserves reference distances near and far from the surface',
      () {
    // High-resolution binary16 samples from the upstream atlas at depth six.
    final fields = <String, SurfaceField>{};
    for (final (id, x, y, z, distance) in [
      ('lightbulb', 87, 50, 1, -0.039764404296875),
      ('sprout', 56, 20, 3, -0.035614013671875),
      ('watering-can', 82, 48, 2, -0.031463623046875),
      ('lightbulb', 0, 103, 12, -33.6875),
      ('sprout', 0, 0, 35, -36.0),
      ('watering-can', 100, 0, 32, -38.6875),
    ]) {
      final field = fields.putIfAbsent(id, () {
        final geometry = AvatarGeometry(getAvatarExample(id)!);
        return SurfaceField.bake(geometry.volume(6), highQuality: true);
      });
      expect(_atlasDistance(field, x, y, z), closeTo(distance, 1 / 262144),
          reason: id);
    }
  });

  test('runtime glass shader renders transmissive body and solid eyes',
      () async {
    final mug = getAvatarExample('mug')!;
    final volume = AvatarVolume(parseAvatarPath(mug.path), mug.eyes, 6);
    final renderer = await SurfaceRenderer.load(volume, highQuality: false);
    addTearDown(renderer.dispose);
    final eyes = [
      for (final plane in volume.eyePlanes)
        Path()
          ..addRRect(RRect.fromRectAndRadius(
            Rect.fromCenter(center: plane.center, width: 5.8, height: 15.9),
            const Radius.circular(2.9),
          )),
    ];
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder)..scale(.48);
    renderer.body(canvas,
        eyes: eyes,
        eyeScale: 1.45,
        color: const Color(0xffff6a1a),
        ink: const Color(0xff151515),
        pixelsPerUnit: .48,
        cy: 1,
        sy: 0,
        cp: 1,
        sp: 0);
    final picture = recorder.endRecording();
    final image = await picture.toImage(48, 48);
    final data = (await image.toByteData(format: ImageByteFormat.rawRgba))!;
    int alpha(double x, double y) =>
        data.getUint8(((y * .48).floor() * 48 + (x * .48).floor()) * 4 + 3);
    expect(alpha(2, 2), 0);
    expect(alpha(42, 48), inInclusiveRange(30, 245));
    expect(alpha(34, 49), greaterThan(230));
    expect(alpha(50, 49), greaterThan(230));
    image.dispose();
    picture.dispose();
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('glass reuses eye tiles across gaze and rasters across subpixel turns',
      () async {
    final mug = getAvatarExample('mug')!;
    final volume = AvatarGeometry(mug).volume(6);
    final renderer = await SurfaceRenderer.load(volume, highQuality: false);
    addTearDown(renderer.dispose);

    Future<ByteData> paintEyes(double dx, double height,
        {double yaw = 0}) async {
      final recorder = PictureRecorder();
      renderer.body(Canvas(recorder),
          eyes: [
            for (final plane in volume.eyePlanes)
              Path()
                ..addRRect(RRect.fromRectAndRadius(
                    Rect.fromCenter(
                        center: plane.center, width: 6, height: height),
                    const Radius.circular(3))),
          ],
          socketOffset: Offset(dx, 0),
          eyeScale: 1.45,
          color: const Color(0xffff6a1a),
          ink: const Color(0xff151515),
          pixelsPerUnit: .5,
          cy: math.cos(yaw),
          sy: math.sin(yaw),
          cp: 1,
          sp: 0);
      final picture = recorder.endRecording();
      final image = await picture.toImage(100, 100);
      try {
        return (await image.toByteData(format: ImageByteFormat.rawRgba))!;
      } finally {
        image.dispose();
        picture.dispose();
      }
    }

    var atlases = 0;
    var rasters = 0;
    final previous = Image.onCreate;
    Image.onCreate = (image) {
      if (image.width == 192 && image.height == 96) atlases++;
      if (image.width == image.height && image.width < 100) rasters++;
      previous?.call(image);
    };
    try {
      final centered = await paintEyes(0, 14);
      expect(atlases, 1);
      expect(rasters, 1);
      await paintEyes(.0000001, 14);
      expect(rasters, 1);
      await paintEyes(0, 14, yaw: .0001);
      expect(rasters, 1);
      await paintEyes(0, 14, yaw: .02);
      expect(rasters, 2);
      final moved = await paintEyes(1, 14);
      expect(atlases, 1);
      expect(moved.buffer.asUint8List(),
          isNot(orderedEquals(centered.buffer.asUint8List())));
      await paintEyes(1, 5);
      expect(atlases, 2);
    } finally {
      Image.onCreate = previous;
    }
  });

  test('glass keeps individual socket tiles across asymmetric blinks',
      () async {
    final volume = AvatarGeometry(getAvatarExample('mug')!).volume(6);
    final renderer = await SurfaceRenderer.load(volume, highQuality: false);
    addTearDown(renderer.dispose);
    _MeasuredEye eye(int slot, double height) => _MeasuredEye(
          Path()
            ..addRRect(RRect.fromRectAndRadius(
                Rect.fromCenter(
                    center: volume.eyePlanes[slot].center,
                    width: 6,
                    height: height),
                const Radius.circular(3))),
        );
    final left = eye(0, 13);
    final right = eye(1, 14);
    final blink = eye(1, 5);
    void paint(Path rightEye) {
      final recorder = PictureRecorder();
      renderer.body(Canvas(recorder),
          eyes: [left, rightEye],
          eyeScale: 1.45,
          color: const Color(0xffff6a1a),
          ink: const Color(0xff151515),
          pixelsPerUnit: .5,
          cy: 1,
          sy: 0,
          cp: 1,
          sp: 0);
      recorder.endRecording().dispose();
    }

    // The first read keys the shape, and rasterizing a new tile reads it again.
    paint(right);
    expect((left.reads, right.reads), (2, 2));
    paint(blink);
    expect((left.reads, blink.reads), (3, 2));
    paint(right);
    expect((left.reads, right.reads), (4, 3));
  });

  test('live glass keeps the full avatar view across subpixel turns', () async {
    final geometry = AvatarGeometry(getAvatarExample('mug')!);
    final surface =
        await SurfaceRenderer.load(geometry.volume(6), highQuality: false);
    addTearDown(surface.dispose);
    final frame = ValueNotifier(AvatarFrame(AvatarPose(), 0, false));
    addTearDown(frame.dispose);
    final painter = AvatarPainter(
      geometry: geometry,
      frame: frame,
      color: const Color(0xffff6a1a),
      eyeColor: const Color(0xff151515),
      depth: 6,
      material: AvatarMaterial.glass,
      surface: surface,
      retainLiveView: true,
    );

    Future<Uint8List> paint(double yaw) async {
      frame.value = AvatarFrame(AvatarPose(yaw: yaw), 0, false);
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

    final initial = await paint(.4);
    expect(await paint(.41), orderedEquals(initial));
    expect(await paint(.7), isNot(orderedEquals(initial)));
  });

  test('glass state marks keep separate centers in a recorded frame', () async {
    final mug = getAvatarExample('mug')!;
    final volume = AvatarVolume(parseAvatarPath(mug.path), mug.eyes, 6);
    final renderer = await SurfaceRenderer.load(volume, highQuality: false);
    addTearDown(renderer.dispose);
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder)..scale(.5);
    for (final x in [20.0, 50.0, 80.0]) {
      renderer.capsule(
          canvas,
          Rect.fromCircle(center: Offset(x, 50), radius: 6),
          const Color(0xffff6a1a),
          2);
    }
    final picture = recorder.endRecording();
    final image = await picture.toImage(50, 50);
    try {
      final data = (await image.toByteData(format: ImageByteFormat.rawRgba))!;
      int alpha(int x) => data.getUint8((25 * 50 + x) * 4 + 3);
      expect([alpha(10), alpha(25), alpha(40)], everyElement(greaterThan(25)));
      expect([alpha(3), alpha(17), alpha(33), alpha(48)], everyElement(0));
      List<int> markAt(int center) => [
            for (var y = 22; y <= 28; y++)
              for (var x = center - 3; x <= center + 3; x++)
                for (var c = 0; c < 4; c++) data.getUint8((y * 50 + x) * 4 + c),
          ];
      expect(markAt(10), markAt(25));
      expect(markAt(25), markAt(40));
    } finally {
      image.dispose();
      picture.dispose();
    }
  });

  test('releasing one glass renderer keeps the other and permits reacquiring',
      () async {
    final mug = getAvatarExample('mug')!;
    final volume = AvatarVolume(parseAvatarPath(mug.path), mug.eyes, 6);
    final renderers = await Future.wait([
      SurfaceRenderer.load(volume, highQuality: false),
      SurfaceRenderer.load(volume, highQuality: false),
    ]);
    Future<void> verify(SurfaceRenderer renderer) async {
      final recorder = PictureRecorder();
      renderer.capsule(Canvas(recorder), const Rect.fromLTWH(2, 2, 12, 12),
          const Color(0xffff6a1a), 1);
      final picture = recorder.endRecording();
      final image = await picture.toImage(16, 16);
      try {
        final data = (await image.toByteData())!;
        expect(data.getUint8((8 * 16 + 8) * 4 + 3), greaterThan(30));
      } finally {
        image.dispose();
        picture.dispose();
      }
    }

    renderers.first.dispose();
    try {
      await verify(renderers.last);
    } finally {
      renderers.last.dispose();
    }
    final reopened = await SurfaceRenderer.load(volume, highQuality: false);
    addTearDown(reopened.dispose);
    await verify(reopened);
  });
}

double _atlasDistance(SurfaceField field, int x, int y, int z) {
  final side = field.gridX;
  final offset = ((z ~/ field.columns * side + y) * field.textureWidth +
          z % field.columns * side +
          x) *
      4;
  final code = (field.bytes[offset] << 16) |
      (field.bytes[offset + 1] << 8) |
      field.bytes[offset + 2];
  final distance = code / 262144 - 32;
  final near = distance.clamp(-31.0, 31.0);
  return near + (distance - near) * 256;
}

class _MeasuredEye implements Path {
  _MeasuredEye(this.path);

  final Path path;
  int reads = 0;

  @override
  Rect getBounds() => path.getBounds();

  @override
  PathMetrics computeMetrics({bool forceClosed = false}) {
    reads++;
    return path.computeMetrics(forceClosed: forceClosed);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
