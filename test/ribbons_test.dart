import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_bot_avatar/open_bot_avatar.dart';
import 'package:open_bot_avatar/src/definition.dart';
import 'package:open_bot_avatar/src/motion.dart' show avatarSeed;
import 'package:open_bot_avatar/src/ribbons.dart';
import 'package:open_bot_avatar/src/painter.dart';

import 'support/color_bits.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('working and celebration ribbons match the upstream piece layout', () {
    // Reference values come from ribbonPieces at upstream e10afe4.
    const fixtures = [
      (
        id: 'mug',
        strength: .9,
        sweep: 4.0,
        cage: 0.0,
        count: 24,
        front: 4,
        lanes: 5,
        start: Offset(91.176, 47.493)
      ),
      (
        id: 'controller',
        strength: 1.0,
        sweep: 10.0,
        cage: 1.0,
        count: 43,
        front: 17,
        lanes: 8,
        start: Offset(85.161, 41.224)
      ),
      (
        id: 'sprout',
        strength: .65,
        sweep: -16.0,
        cage: 1.0,
        count: 45,
        front: 30,
        lanes: 9,
        start: Offset(76.589, 67.227)
      ),
    ];
    for (final fixture in fixtures) {
      final avatar = getAvatarExample(fixture.id)!;
      final polygons = <List<Offset>>[];
      final outline = parseAvatarPath(avatar.path, polygons: polygons);
      final volume = AvatarVolume(outline, avatar.eyes, 0, polygons: polygons);
      final rim = RibbonRim(polygons, volume.bounds, avatarSeed(avatar.id));
      final pieces = rim.pieces(AvatarPose(
        ribbons: fixture.strength,
        sweep: fixture.sweep,
        cage: fixture.cage,
        lift: -1.3,
        sy: 1.02,
      ));
      expect(pieces, hasLength(fixture.count), reason: fixture.id);
      expect(pieces.where((p) => p.front), hasLength(fixture.front));
      expect(pieces.map((p) => p.lane).toSet(), hasLength(fixture.lanes));
      expect((pieces.first.start - fixture.start).distance, lessThan(.15));
      for (final piece in pieces) {
        expect(piece.points.length, greaterThanOrEqualTo(4));
        expect(piece.to, greaterThan(piece.from));
      }
      expect(rim.pieces(AvatarPose(ribbons: 1, sweep: 0)), isEmpty);
      expect(rim.pieces(AvatarPose(ribbons: .01, sweep: 10)), isEmpty);
    }
  });

  test('all animated ribbon vertices match the upstream live frames', () {
    final mug = getAvatarExample('mug')!;
    final geometry = AvatarGeometry(mug);
    final bounds = geometry.volume(6).bounds;

    // Counts and rolling digests of the ordered ribbonPointsOf from e10afe4.
    // Quantize at 1e-4 viewBox units to ignore floating-point noise.
    for (final (state, time, count, expectedDigest) in [
      (AvatarState.working, 2.6, 434, 458728109),
      (AvatarState.done, 1.1, 790, 590476297),
    ]) {
      final pose = computeAvatarPose(
          avatarId: mug.id,
          state: state,
          time: time,
          stateAge: time,
          view: (yaw: .65, pitch: 0));
      final ribbons = geometry.ribbons(pose, bounds);
      var digest = 0;
      var vertices = 0;
      void add(int value) => digest = (31 * digest + value) % 1000000007;
      for (final front in [false, true]) {
        for (final ribbon in ribbons.where((ribbon) => ribbon.front == front)) {
          add(ribbon.points.length);
          vertices += ribbon.points.length;
          for (final point in ribbon.points) {
            add((point.dx * 10000 + .5).floor());
            add((point.dy * 10000 + .5).floor());
          }
        }
      }
      expect(vertices, count, reason: state.name);
      expect(digest, expectedDigest, reason: state.name);
    }
  });

  for (final renderer in AvatarRenderer.values) {
    test('${renderer.name} paints orbiting ribbons outside the body', () async {
      final avatar = getAvatarExample('mug')!;
      final geometry = AvatarGeometry(avatar);
      final scene = ValueNotifier(AvatarFrame(AvatarPose(), 0, false));
      addTearDown(scene.dispose);
      final painter = AvatarPainter(
        geometry: geometry,
        frame: scene,
        color: const Color(0xffff6a1a),
        eyeColor: const Color(0xff151515),
        depth: 6,
        material: AvatarMaterial.flat,
        renderer: renderer,
      );
      Future<int> alphaAtRight() async {
        final recorder = PictureRecorder();
        painter.paint(Canvas(recorder), const Size.square(100));
        final picture = recorder.endRecording();
        final image = await picture.toImage(100, 100);
        try {
          final bytes = (await image.toByteData())!;
          var count = 0;
          for (var y = 10; y < 90; y++) {
            for (var x = 90; x < 100; x++) {
              if (bytes.getUint8((y * 100 + x) * 4 + 3) > 127) count++;
            }
          }
          return count;
        } finally {
          image.dispose();
          picture.dispose();
        }
      }

      final idle = await alphaAtRight();
      scene.value = AvatarFrame(AvatarPose(ribbons: .9, sweep: 4), 0, false);
      expect(await alphaAtRight(), greaterThan(idle + 10));
      scene.value = AvatarFrame(AvatarPose(ribbons: .9, sweep: 4), 0, true);
      expect(await alphaAtRight(), idle);
    });
  }

  test('ribbon palettes interpret Display P3 in sRGB coordinates', () {
    const p3 = Color.from(
        alpha: .6,
        red: .75,
        green: .2,
        blue: .5,
        colorSpace: ColorSpace.displayP3);
    // Equivalent sRGB channels after the linear Display P3 matrix.
    const srgb = Color.from(
        alpha: .6,
        red: 0.816751635887,
        green: 0.115062329491,
        blue: 0.508733677795);
    final seed = avatarSeed('mug');
    List<int> shades(Color color) => ribbonPalette(color, seed)
        .expand((lane) => lane)
        .map((stop) => stop.argbBits)
        .toList();

    expect(shades(p3), shades(srgb));
    expect(
        shades(p3),
        isNot(shades(
            Color.from(alpha: p3.a, red: p3.r, green: p3.g, blue: p3.b))));
  });

  test('ribbon gradients keep the source alpha across all lanes', () {
    final palette = ribbonPalette(const Color(0x80ff6a1a), avatarSeed('mug'));
    expect(palette, hasLength(9));
    for (final lane in palette) {
      expect(lane, hasLength(5));
      expect(
          lane.map((color) => color.a), everyElement(closeTo(128 / 255, .001)));
      expect(lane.first, isNot(lane.last));
    }
  });
}
