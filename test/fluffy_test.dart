import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_bot_avatar/open_bot_avatar.dart';
import 'package:open_bot_avatar/src/definition.dart';
import 'package:open_bot_avatar/src/surface_renderer.dart';
import 'package:open_bot_avatar/src/fiber_texture.dart';
import 'package:open_bot_avatar/src/fluffy_strands.dart';
import 'package:open_bot_avatar/src/fluffy_body.dart';
import 'package:open_bot_avatar/src/fluffy_detail.dart';
import 'package:open_bot_avatar/src/fluffy_raster.dart';
import 'package:open_bot_avatar/src/fluffy_lighting.dart';
import 'package:open_bot_avatar/src/fluffy_frame.dart';
import 'package:open_bot_avatar/src/fluffy_socket.dart';
import 'package:open_bot_avatar/src/dye_ramp.dart';
import 'package:open_bot_avatar/src/volume.dart';
import 'package:open_bot_avatar/src/painter.dart' show AvatarGeometry;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('very narrow sockets use the reference minimum width for openness', () {
    const box = Rect.fromLTWH(0, 0, .005, .02);
    final socket = FluffySocket(Path()..addOval(box), 1, bounds: box);
    final t = (socket.height / .01 - .35) / 1.15;
    expect(socket.openness, closeTo(t * t * (3 - 2 * t), 1e-12));
    expect(socket.openness, lessThan(1));
  });

  test('coat detail matches the upstream on both sides of each threshold', () {
    // fluffyDetail from upstream e10afe4. Values are model pixels per unit.
    const cases = [
      (1.2, 3.0, 3, 2, 6, false, true),
      (1.200001, 2.0, 3, 2, 6, false, true),
      (1.28, 2.0, 3, 2, 6, false, true),
      (1.280001, 2.0, 3, 2, 6, false, false),
      (1.92, 2.0, 4, 3, 7, false, false),
      (1.920001, 2.0, 4, 3, 7, true, false),
      (2.56, 2.0, 5, 4, 8, true, false),
      (2.560001, 2.0, 5, 5, 8, true, false),
      (3.4, 2.0, 5, 5, 8, true, false),
      (3.400001, 1.05, 5, 5, 8, true, false),
    ];
    for (final (density, cell, shells, drawn, passes, fine, fewer) in cases) {
      expect(
        fluffyDetail(density),
        (
          cell: cell,
          shells: shells,
          drawnShells: drawn,
          strandPasses: passes,
          fineSockets: fine,
          fewerReads: fewer,
        ),
        reason: '$density pixels per model unit',
      );
    }
  });

  test('happy sockets use the padded quadratic hull and follow gaze', () {
    final geometry = AvatarGeometry(getAvatarExample('mug')!);
    final happy = AvatarPose(arc: 1, gaze: const Offset(.4, -.3));
    final reference = geometry.happySocketBounds(happy)!;
    final path = geometry.eyeShapes(happy, materialSockets: true).first;
    final socket = FluffySocket(path, 4, bounds: reference.first);

    expect(reference, hasLength(2));
    expect(reference.first.width, closeTo(10.56 * geometry.eyeScale, .01));
    expect(reference.first.height, closeTo(10.52 * geometry.eyeScale, .01));
    expect(socket.span, closeTo(reference.first.longestSide + 7.6, 1e-8));
    expect(socket.center, reference.first.center);
    expect(reference.first.height, greaterThan(path.getBounds().height));
    // Midpoint of the original quadratic less half its stroke width.
    expect(path.getBounds().top - geometry.eyeOffset(happy.gaze).dy,
        closeTo((50.83 + 41.30) / 2 - 2.001, .00001));
    expect(
        reference.first.center -
            geometry.happySocketBounds(AvatarPose(arc: 1))!.first.center,
        within(distance: 1e-8, from: geometry.eyeOffset(happy.gaze)));
    expect(geometry.happySocketBounds(AvatarPose(arc: .99)), isNull);
  });

  test('fluffy happy eye keeps the reference highlight on the rounded arc',
      () async {
    final mug = getAvatarExample('mug')!;
    final geometry = AvatarGeometry(mug);
    final pose = computeAvatarPose(
        avatarId: mug.id,
        mood: AvatarMood.happy,
        time: .5,
        stateAge: .5,
        view: (yaw: .65, pitch: .26));
    final coat = (await renderFluffyBody(geometry, geometry.volume(6), pose,
        avatarGalleryColors[mug.id]!, avatarDefaultEyeColor, .96))!;
    addTearDown(coat.image.dispose);
    expect(coat.image.width, 118);
    final rgba = (await coat.image.toByteData())!;
    const pixel = 4 * (44 * 118 + 67);
    // Upstream e10afe4 with SwiftShader, before compositing the coat.
    expect(rgba.getUint8(pixel), closeTo(149, 12));
    expect(rgba.getUint8(pixel + 3), 255);
  });

  test('morph socket hulls match the reference before gaze translation', () {
    final geometry = AvatarGeometry(getAvatarExample('mug')!);
    final pose = AvatarPose(
        arc: .43,
        slit: .29,
        blink: .37,
        squintRight: .45,
        gaze: const Offset(.4, -.3));
    final paths = geometry.eyeShapes(pose, materialSockets: true).toList();
    final gaze = geometry.eyeOffset(pose.gaze);

    // Upstream eyeBox applied to the serialized eyePath for each eye.
    const expected = [
      Rect.fromLTRB(28.35, 45.30, 39.65, 52.28),
      Rect.fromLTRB(44.35, 45.75, 55.65, 52.20),
    ];
    expect(paths, hasLength(expected.length));
    for (final (index, path) in paths.indexed) {
      final bounds = path.getBounds().shift(-gaze);
      expect(bounds.topLeft,
          within(distance: 1e-5, from: expected[index].topLeft));
      expect(bounds.bottomRight,
          within(distance: 1e-5, from: expected[index].bottomRight));
    }
  });

  test('fluffy gaze translates the socket without changing its distance tile',
      () {
    final geometry = AvatarGeometry(getAvatarExample('mug')!);
    final pose = AvatarPose(arc: .43, slit: .29, gaze: const Offset(.4, -.3));
    final path =
        geometry.eyeShapes(pose, materialSockets: true, applyGaze: false).first;
    final source = FluffySocket(path, 4);
    final gaze = geometry.eyeOffset(pose.gaze);
    final shifted = source.shift(gaze);
    final atlas = Uint8List(2 * FluffySocket.tileSide * FluffySocket.tileSide);
    source.copyTileTo(atlas, 0);
    shifted.copyTileTo(atlas, 1);
    final side = FluffySocket.tileSide;

    expect(shifted.center, source.center + gaze);
    expect(shifted.sample(shifted.center, 2, 1),
        source.sample(source.center, 2, 1));
    for (var row = 0; row < side; row++) {
      final start = row * 2 * side;
      expect(atlas.sublist(start, start + side),
          atlas.sublist(start + side, start + 2 * side));
    }
  });

  test('a nearly closed pill matches reference coverage on both eyelids', () {
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius(
          Rect.fromCenter(
              center: const Offset(40.5, 49.23), width: 4, height: 2.2),
          const Radius.circular(1.1)));
    final socket = FluffySocket(path, 4, plainPill: true);
    const side = FluffySocket.tileSide;
    final atlas = Uint8List(2 * side * side);
    socket.copyTileTo(atlas, 0);
    // The horizontally flat edges in the Chrome reference tile.
    expect(atlas[40 * 2 * side + 47], 129);
    expect(atlas[55 * 2 * side + 47], 129);
  });

  test('a shallow socket gradient keeps its subunit strength', () {
    final socket =
        FluffySocket(Path()..addOval(const Rect.fromLTWH(-3, -3, 6, 6)), 4);
    final strengths = [
      for (var i = 1; i < 500; i++)
        socket.sample(Offset(i / 1000, 0), 2, 1)!.outward.distance,
    ];

    // Very close to the center of the socket the normalized texture
    // difference is smaller than the shader's .001 gradient floor.
    expect(
        strengths.any((strength) => strength > .01 && strength < .5), isTrue);
  });

  test('capsule sprites stay at the lower density at an exact boundary',
      () async {
    const capsule = Rect.fromLTWH(-5.5, -5.5, 11, 11);
    const boundary = 1.9480519480519483;
    const color = Color(0xffff6a1a);
    final exact = await renderFluffyCapsule(capsule, color, boundary);
    addTearDown(exact.image.dispose);
    final above = await renderFluffyCapsule(capsule, color, boundary + 1e-9);
    addTearDown(above.image.dispose);
    expect(exact.image.width, 50);
    expect(above.image.width, 100);
  });

  test('an obsolete fluffy mark skips image upload after rasterization',
      () async {
    var checks = 0;
    var images = 0;
    final previous = Image.onCreate;
    Image.onCreate = (image) {
      images++;
      previous?.call(image);
    };
    try {
      await expectLater(
          renderFluffyCapsule(
            const Rect.fromLTWH(-5.5, -5.5, 11, 11),
            const Color(0xffff6a1a),
            1,
            isObsolete: () => ++checks > 1,
          ),
          throwsA(isA<Exception>()));
      expect(checks, 2);
      expect(images, 0);
    } finally {
      Image.onCreate = previous;
    }
  });

  test('a shallow fluffy coat uses the reference minimum extent', () async {
    final definition = getAvatarExample('mug')!;
    final volume = AvatarVolume(
        parseAvatarPath('M20 10H80V89.9934H20Z'), definition.eyes, .1);
    final coat = await renderFluffyBody(
      AvatarGeometry(definition),
      volume,
      AvatarPose(),
      avatarDefaultColor,
      const Color(0),
      1,
    );
    addTearDown(coat!.image.dispose);
    // The reference takes ceil(hypot(30, 39.9967, .5) + 4).
    expect(coat.bounds.width, 108);
    expect(coat.image.width, 108);
  });

  test('obsolete coat exits before rasterizing the prepared mesh', () async {
    final geometry = AvatarGeometry(getAvatarExample('mug')!);
    final volume = geometry.volume(6);
    var checks = 0;
    final coat = await renderFluffyBody(
      geometry,
      volume,
      AvatarPose(),
      const Color(0xffff6a1a),
      const Color(0xff151515),
      .64,
      isObsolete: () => ++checks > 1,
    );
    try {
      expect(coat, isNull);
      expect(checks, 2);
    } finally {
      coat?.image.dispose();
    }
  });

  test('pigment ramps match reference values across the color range', () async {
    const reference = {
      0xff000000: (
        0.0,
        [
          [0, 0, 0],
          [12, 12, 12],
          [81, 81, 81]
        ]
      ),
      0xffffffff: (
        0.0,
        [
          [62, 62, 62],
          [245, 245, 245],
          [255, 255, 255]
        ]
      ),
      0xffffe11e: (
        1.0,
        [
          [56, 48, 2],
          [254, 224, 30],
          [255, 243, 175]
        ]
      ),
      0xfffa9320: (
        58 / 255,
        [
          [34, 15, 1],
          [249, 146, 32],
          [255, 201, 156]
        ]
      ),
      0xff2563eb: (
        0.0,
        [
          [0, 1, 7],
          [37, 98, 233],
          [104, 155, 255]
        ]
      ),
    };
    for (final MapEntry(key: color, value: (yellow, samples))
        in reference.entries) {
      final ramp = DyeRamp(Color(color));
      final raw = ramp.rgbaBytes();
      try {
        final data =
            (await ramp.image.toByteData(format: ImageByteFormat.rawRgba))!;
        expect(ramp.yellow, yellow);
        for (final (index, texel) in [0, 39, 95].indexed) {
          final start = texel * 4;
          expect(raw.sublist(start, start + 4),
              [...samples[index], (yellow * 255).round()]);
          for (var channel = 0; channel < 3; channel++) {
            expect(data.getUint8(start + channel),
                closeTo(samples[index][channel], 1));
          }
        }
      } finally {
        ramp.image.dispose();
      }
    }
  });

  test('coat lighting retains directional rim sheen and strand glints', () {
    const color = Color(0xffc46320);
    final lighting = FluffyLighting(color, DyeRamp(color));
    final lit = lighting.shade(nx: .66, ny: -.75, nz: 0, height: .5);
    final unlit = lighting.shade(nx: -.66, ny: .75, nz: 0, height: .5);
    expect(
        lit.$1 + lit.$2 + lit.$3, greaterThan(unlit.$1 + unlit.$2 + unlit.$3));

    final root = lighting.shade(
        nx: 0,
        ny: 0,
        nz: 1,
        height: .5,
        strand: (tip: 0, across: 0, variation: .8));
    final tip = lighting.shade(
        nx: 0,
        ny: 0,
        nz: 1,
        height: .5,
        strand: (tip: .8, across: 0, variation: .8));
    expect(tip.$1 + tip.$2 + tip.$3, greaterThan(root.$1 + root.$2 + root.$3));
  });

  test('fiber atlas keeps the reference seed and mip reduction', () {
    final atlas = FiberTexture.atlas();
    int texel(int x, int y, int channel) =>
        atlas[(y * FiberTexture.side + x) * 4 + channel];
    expect([texel(0, 0, 0), texel(1, 0, 0), texel(2, 0, 0)], [137, 142, 230]);
    expect(texel(64, 0, 0), 99);
    expect(texel(511, 511, 0), 121);
    expect(texel(0, 0, 1), 95);
    // Values read from successive R8 layers generated by SwiftShader.
    expect(FiberTexture.rootMips[1][6], 156);
    expect(FiberTexture.rootMips[2][8], 149);
    expect(FiberTexture.rootMips[5], [128, 128, 128, 128, 126, 128, 127, 127]);
    expect(texel(511, 511, 3), 255);
  });

  test('fluffy volume samples a full rectangular grid at reference spacing',
      () {
    final definition = getAvatarExample('mug')!;
    final volume =
        AvatarVolume(parseAvatarPath(definition.path), definition.eyes, 6);
    final field = SurfaceField.bake(volume, highQuality: false, fluffy: true);
    expect(field.stepXY, 1.05);
    expect(field.stepZ, 1.05);
    expect(field.gridX, isNot(field.gridY));
    expect(field.z0, closeTo(-31.15, .08));

    double distance(int x, int y, int z) {
      final px = (z % field.columns) * field.gridX + x;
      final py = (z ~/ field.columns) * field.gridY + y;
      final index = (py * field.textureWidth + px) * 4;
      return (field.bytes[index] * 256 + field.bytes[index + 1]) * 64 / 65535 -
          32;
    }

    final x = ((42 - field.origin.dx) / field.stepXY).round();
    final y = ((49 - field.origin.dy) / field.stepXY).round();
    final equator = (-field.z0 / field.stepZ).round();
    expect(distance(x, y, 0), lessThan(0));
    expect(distance(x, y, equator), greaterThan(0));
    expect(distance(x, y, field.gridZ - 1), lessThan(0));
  });

  test('fluffy surface nets enclose the body and grow deterministic roots', () {
    final mug = getAvatarExample('mug')!;
    final volume = AvatarVolume(parseAvatarPath(mug.path), mug.eyes, 6);
    final mesh = FluffyMesh.bake(volume);
    final repeated = FluffyMesh.bake(volume);

    expect(mesh.vertices.length % 6, 0);
    expect(mesh.indices.length, greaterThan(0));
    expect(mesh.indices.length % 3, 0);
    expect(mesh.roots.length, greaterThan(mesh.vertices.length));
    expect(mesh.roots.length % 8, 0);
    expect(mesh.roots, orderedEquals(repeated.roots));
    final coarse = FluffyMesh.bake(volume, cell: 3);
    expect(coarse.indices.length, lessThan(mesh.indices.length ~/ 2));
    expect(coarse.roots, orderedEquals(mesh.roots));
    final refined = FluffyMesh.bake(volume, cell: 3, eyeScale: 1);
    expect(refined.indices, orderedEquals(coarse.indices));
    expect(refined.roots, orderedEquals(coarse.roots));
    expect(refined.bodyIndices.length, greaterThan(refined.indices.length));
    expect(refined.bodyIndices.length, lessThan(refined.indices.length * 16));
    expect(refined.bodyIndices.any((index) => index >= refined.coarseVertices),
        isTrue);
    final refinedFull = FluffyMesh.bake(volume, eyeScale: 1);
    expect(refinedFull.vertices.length, greaterThan(mesh.vertices.length));
    expect(FluffyMesh.bake(volume).vertices, orderedEquals(mesh.vertices));

    var outward = 0, inward = 0;
    for (var i = 0; i < mesh.indices.length; i += 3) {
      final a = mesh.indices[i] * 6;
      final b = mesh.indices[i + 1] * 6;
      final c = mesh.indices[i + 2] * 6;
      final v = mesh.vertices;
      final abx = v[b] - v[a],
          aby = v[b + 1] - v[a + 1],
          abz = v[b + 2] - v[a + 2];
      final acx = v[c] - v[a],
          acy = v[c + 1] - v[a + 1],
          acz = v[c + 2] - v[a + 2];
      final dot = (aby * acz - abz * acy) * v[a + 3] +
          (abz * acx - abx * acz) * v[a + 4] +
          (abx * acy - aby * acx) * v[a + 5];
      if (dot > 0) outward++;
      if (dot < 0) inward++;
    }
    expect(outward, greaterThan(0));
    expect(inward, 0);

    // Adjacent triangles traverse each shared edge in opposite directions.
    final edges = <(int, int), int>{};
    for (var i = 0; i < mesh.indices.length; i += 3) {
      for (var j = 0; j < 3; j++) {
        final a = mesh.indices[i + j], b = mesh.indices[i + (j + 1) % 3];
        final key = a < b ? (a, b) : (b, a);
        edges.update(key, (winding) => winding + (a < b ? 1 : -1),
            ifAbsent: () => a < b ? 1 : -1);
      }
    }
    expect(edges.values.where((winding) => winding != 0), isEmpty);
  });

  test('worker-built curved meshes match upstream surface and root counts',
      () async {
    const counts = {
      'controller': (15362, 30720, 42090),
      'mug': (18884, 37768, 52637),
      'sprout': (17526, 35048, 47299),
    };
    for (final MapEntry(key: id, value: (vertices, triangles, roots))
        in counts.entries) {
      final geometry = AvatarGeometry(getAvatarExample(id)!);
      final mesh =
          await FluffyMesh.bakeOffThread(geometry.volume(6), cell: 1.05);
      expect(mesh.vertices.length, vertices * 6, reason: id);
      expect(mesh.indices.length, triangles * 3, reason: id);
      expect(mesh.roots.length, roots * 8, reason: id);
    }
  });

  test('the atlas and mesh can use the same in-flight distance grid', () async {
    final mug = AvatarGeometry(getAvatarExample('mug')!);
    final volume = mug.volume(6);
    final pendingAtlas = SurfaceField.bakeFluffyOffThread(volume);
    final mesh = await FluffyMesh.bakeOffThread(volume, cell: 3);
    final atlas = await pendingAtlas;
    final direct = SurfaceField.bake(volume, highQuality: false, fluffy: true);
    expect(mesh.indices, isNotEmpty);
    expect(atlas.takeBytes(), orderedEquals(direct.takeBytes()));
  });

  test('capsule marks use the reference sphere and stem mesh', () {
    const counts = [(0.0, 2426, 4848, 5983), (12.0, 4438, 8872, 11936)];
    for (final (stem, vertices, triangles, roots) in counts) {
      final mesh = FluffyMesh.capsule(12, stem);
      expect(mesh.vertices.length, vertices * 6);
      expect(mesh.indices.length, triangles * 3);
      expect(mesh.roots.length, roots * 8);
    }
  });

  test('projected fluffy ribbons retain screen width and taper when turned',
      () {
    final mug = getAvatarExample('mug')!;
    final volume = AvatarVolume(parseAvatarPath(mug.path), mug.eyes, 6);
    final mesh = FluffyMesh.bake(volume);
    final projector = FluffyStrands(volume, mesh);
    final front = projector.project((yaw: 0, pitch: 0), 3);
    final turned = projector.project((yaw: .7, pitch: -.3), 3);
    expect(front.length, mesh.roots.length ~/ 8 * 24);
    expect(turned.length, front.length);
    expect(projector.project((yaw: 0, pitch: 0), .4).length,
        lessThan(front.length));

    double width(List<double> strip, int section) {
      final i = section * 6;
      expect(strip[i + 2], strip[i + 5]);
      return Offset(strip[i] - strip[i + 3], strip[i + 1] - strip[i + 4])
          .distance;
    }

    final seed = mesh.roots[7];
    final rootWidth = 2 * (.073 + .11 * seed);
    expect(width(front, 0), closeTo(rootWidth, .00002));
    expect(width(turned, 0), closeTo(rootWidth, .00002));
    expect(width(turned, 3), closeTo(.06 * rootWidth, .00002));
    expect(turned.take(24), isNot(orderedEquals(front.take(24))));

    final raster = FluffyRaster(96, 78)..addStrands(turned);
    expect(raster.triangle.where((id) => id >= 0).length, greaterThan(1000));
    expect(raster.triangle.first, -1);
  });

  test('a snapped shared edge owns a sample independent of draw order', () {
    final positions = Float32List.fromList([
      -.5,
      -.14,
      0,
      .5,
      -.14,
      0,
      -.5,
      -.5,
      0,
      -.5,
      .5,
      0,
    ]);
    int edgeOwner({required bool reverse}) {
      final raster = FluffyRaster(1, .5);
      for (final id in reverse ? [3, 2] : [2, 3]) {
        raster.addTriangle(positions, 0, 1, id, id);
      }
      return raster.triangle[2];
    }

    expect(edgeOwner(reverse: false), 2);
    expect(edgeOwner(reverse: true), 2);
  });

  test('fluffy raster resolves projected depth and partial pixel coverage', () {
    final raster = FluffyRaster(2, 1);
    final projected = Float32List.fromList([
      -1,
      -1,
      0,
      1,
      -1,
      0,
      -1,
      1,
      0,
      -1,
      -1,
      -1,
      1,
      -1,
      1,
      -1,
      1,
      1,
    ]);
    raster.addTriangle(projected, 0, 1, 2, 0);
    raster.addTriangle(projected, 3, 4, 5, 1);
    expect(raster.triangle.take(4), orderedEquals([1, 0, 1, 0]));
    expect(raster.triangle.skip(4).take(4), containsAll([-1, 1]));
    expect(raster.triangle.skip(12), everyElement(-1));
    final covered = raster.triangle.indexOf(1);
    final point = raster.samplePoint(covered);
    // The first covered sample is at x=.375, but its depth uses x=.625.
    expect(point.dx, -.625);
    expect(raster.depth[covered], closeTo(.625 + point.dy, .00001));
  });

  test('depth tiles only reject fibers fully behind the body', () {
    final raster = FluffyRaster(16, 8);
    final quad = Float32List.fromList([
      -4,
      -4,
      5,
      4,
      -4,
      5,
      -4,
      4,
      5,
      4,
      4,
      5,
    ]);
    raster.addTriangle(quad, 0, 1, 2, 0);
    raster.addTriangle(quad, 1, 3, 2, 1);
    final occluded = raster.occlusionTest();
    expect(occluded(0, 0, 0, 2), isTrue);
    expect(occluded(0, 0, 4, 2), isFalse);
    expect(occluded(3, 3, 0, 2), isFalse);
  });

  test('row bands reject only fibers whose entire bounds miss the band', () {
    final occluded =
        FluffyRaster(16, 8, startRow: 5, endRow: 9).occlusionTest();
    expect(occluded(0, -4, 0, .5), isTrue);
    expect(occluded(0, 2, 0, .5), isTrue);
    expect(occluded(0, -4, 0, 1.5), isFalse);
    expect(occluded(0, 2, 0, 1.5), isFalse);
  });

  test('the solid fluffy mesh occludes ribbons behind it at an angle', () {
    final mug = getAvatarExample('mug')!;
    final volume = AvatarVolume(parseAvatarPath(mug.path), mug.eyes, 6);
    final mesh = FluffyMesh.bake(volume);
    final projector = FluffyStrands(volume, mesh);
    const view = (yaw: .7, pitch: -.3);
    final ribbons = projector.project(view, 1.2);
    final isolated = FluffyRaster(96, 78)..addStrands(ribbons);
    final combined = FluffyRaster(96, 78)
      ..addSurface(projector.projectSurfaces(view, 1, 0).first, mesh.indices)
      ..addStrands(ribbons);

    var occluded = 0;
    var visible = 0;
    for (var i = 0; i < isolated.triangle.length; i++) {
      if (isolated.triangle[i] < 0) continue;
      if (combined.triangle[i] < -1) {
        expect(combined.depth[i], greaterThan(isolated.depth[i]));
        occluded++;
      } else if (combined.triangle[i] >= 0) {
        visible++;
      }
    }
    expect(occluded, greaterThan(100));
    expect(visible, greaterThan(100));
  });

  test('disjoint row bands reproduce the complete coat with eyes', () {
    final mug = getAvatarExample('mug')!;
    final volume = AvatarGeometry(mug).volume(6);
    final mesh = FluffyMesh.bake(volume, cell: 3);
    final frame = FluffyFrame(FluffyStrands(volume, mesh));
    final eye = volume.eyePlanes.first.center;
    final socket = FluffySocket(
        Path()..addOval(Rect.fromCenter(center: eye, width: 6, height: 12)),
        volume.socketDepth(eye, 1) + .8);
    Uint8List render([int start = 0, int? end]) =>
        frame.render((yaw: .25, pitch: -.2), const Color(0xffff6a1a),
            pixels: 67,
            radius: 62,
            scale: .54,
            socket: socket.sample,
            startRow: start,
            endRow: end);
    expect([...render(0, 24), ...render(24, 37), ...render(37)],
        orderedEquals(render()));
  });

  test('fluffy coverage premultiplies the color channels at the edge', () {
    final mesh = FluffyMesh.capsule(12, 0, cell: 3);
    final frame = FluffyFrame(FluffyStrands.capsule(12, 0, mesh));
    final pixels = frame.render((yaw: 0, pitch: 0), const Color(0xffff6a1a),
        pixels: 32, radius: 25, scale: .5);
    var partial = 0;
    for (var i = 0; i < pixels.length; i += 4) {
      final alpha = pixels[i + 3];
      if (alpha == 0 || alpha == 255) continue;
      partial++;
      for (var channel = 0; channel < 3; channel++) {
        expect(pixels[i + channel], lessThanOrEqualTo(alpha));
      }
    }
    expect(partial, greaterThan(0));
  });

  test('the refined socket mesh can draw the original coarse body', () async {
    final mug = getAvatarExample('mug')!;
    final geometry = AvatarGeometry(mug);
    final volume = geometry.volume(6);
    final coarse = FluffyMesh.bake(volume, cell: 2);
    final refined = await FluffyMesh.bakeOffThread(volume,
        cell: 2, eyeScale: geometry.eyeScale);
    final widerCells = FluffyMesh.bake(volume, cell: 3);
    // Upstream topology for the mug at cell 2, including samples on its rim.
    expect(coarse.indices, hasLength(30270));
    expect(refined.bodyIndices, hasLength(96690));
    expect(refined.roots, same(coarse.roots));
    expect(widerCells.roots, same(coarse.roots));
    expect(refined.vertices.length, greaterThan(coarse.vertices.length));
    final center = volume.eyePlanes.first.center;
    final eye = FluffySocket(
        Path()..addOval(Rect.fromCenter(center: center, width: 6, height: 12)),
        volume.socketDepth(center, geometry.eyeScale) + .8);
    Uint8List render(FluffyMesh mesh) =>
        FluffyFrame(FluffyStrands(volume, mesh)).render(
          (yaw: .4, pitch: -.2),
          const Color(0xffff6a1a),
          pixels: 96,
          radius: 62,
          scale: 1.5,
          socket: eye.sample,
          fineSockets: false,
        );
    expect(render(refined), orderedEquals(render(coarse)));
  });

  test('fluffy mesh shades a front eye and hides it on the back', () {
    final mug = getAvatarExample('mug')!;
    final volume = AvatarVolume(parseAvatarPath(mug.path), mug.eyes, 6);
    final mesh = FluffyMesh.bake(volume, cell: 2, eyeScale: 1);
    final frame = FluffyFrame(FluffyStrands(volume, mesh));
    final center = volume.eyePlanes.first.center;
    final opening = Path()
      ..addOval(Rect.fromCenter(center: center, width: 6, height: 12));
    final socket = FluffySocket(opening, volume.socketDepth(center, 1) + .8);
    expect(socket.sample(center, 0, 1)?.distance, lessThan(0));
    expect(socket.sample(center, 0, -1), isNull);

    const color = Color(0xffff6a1a);
    Uint8List image(double yaw, {bool eye = false}) =>
        frame.render((yaw: yaw, pitch: 0), color,
            pixels: 120,
            radius: 78,
            scale: .77,
            socket: eye ? socket.sample : null);
    final plain = image(0);
    final front = image(0, eye: true);
    final relative = center - volume.bounds.center;
    final x = ((relative.dx + 78) * 120 / 156).floor();
    final y = ((relative.dy + 78) * 120 / 156).floor();
    final pixel = (y * 120 + x) * 4;
    expect(front[pixel], lessThan(plain[pixel] - 40));
    expect(front[pixel + 3], 255);
    final back = image(math.pi, eye: true);
    expect(back, orderedEquals(image(math.pi)));
  });

  // Cold software shader compilation on Web can outlast the default timeout.
  test('fluffy strand coverage stays continuous at a density breakpoint',
      () async {
    final geometry = AvatarGeometry(getAvatarExample('mug')!);
    final renderer = await SurfaceRenderer.load(geometry.volume(6),
        highQuality: false, fluffy: true);
    addTearDown(renderer.dispose);

    Future<Uint8List> frame(double pixelSize) async {
      final recorder = PictureRecorder();
      renderer.body(Canvas(recorder),
          eyes: const [],
          eyeScale: 1,
          color: const Color(0xffff6a1a),
          ink: const Color(0),
          pixelsPerUnit: 1 / pixelSize,
          cy: math.cos(.6),
          sy: math.sin(.6),
          cp: math.cos(.2),
          sp: math.sin(.2));
      final picture = recorder.endRecording();
      final image = await picture.toImage(100, 100);
      try {
        return (await image.toByteData())!.buffer.asUint8List();
      } finally {
        image.dispose();
        picture.dispose();
      }
    }

    // Cross from six to seven root passes without changing raster dimensions.
    const boundary = 25 / 36;
    final before = await frame(boundary + .00001);
    final after = await frame(boundary - .00001);
    expect(before.any((channel) => channel > 0), isTrue);
    var difference = 0;
    for (var i = 0; i < before.length; i++) {
      difference += (before[i] - after[i]).abs();
    }
    expect(difference / before.length, lessThan(.02));
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('fluffy shades the turned volume and hides eyes from behind', () async {
    final mug = getAvatarExample('mug')!;
    final volume = AvatarVolume(parseAvatarPath(mug.path), mug.eyes, 6);
    final renderer =
        await SurfaceRenderer.load(volume, highQuality: false, fluffy: true);
    addTearDown(renderer.dispose);
    final eyes = [
      for (final plane in volume.eyePlanes)
        Path()
          ..addRRect(RRect.fromRectAndRadius(
            Rect.fromCenter(center: plane.center, width: 5.8, height: 15.9),
            const Radius.circular(2.9),
          )),
    ];
    Future<
            ({
              List<int> coat,
              List<int> face,
              int corner,
              int fringe,
              int dark,
              Uint8List pixels
            })>
        sample(double yawCos, double yawSin,
            {Color ink = const Color(0xff151515),
            Color pigment = const Color(0xffff6a1a),
            bool hideEyes = false}) async {
      final recorder = PictureRecorder();
      final canvas = Canvas(recorder)..scale(.8);
      renderer.body(canvas,
          eyes: hideEyes ? const [] : eyes,
          eyeScale: 1.45,
          color: pigment,
          ink: ink,
          pixelsPerUnit: .8,
          cy: yawCos,
          sy: yawSin,
          cp: 1,
          sp: 0);
      final picture = recorder.endRecording();
      final image = await picture.toImage(80, 80);
      try {
        final data = (await image.toByteData(format: ImageByteFormat.rawRgba))!;
        List<int> rgba(int x, int y) => [
              for (var channel = 0; channel < 4; channel++)
                data.getUint8((80 * y + x) * 4 + channel),
            ];
        var fringe = 0;
        var dark = 0;
        for (var i = 3; i < data.lengthInBytes; i += 4) {
          final alpha = data.getUint8(i);
          if (alpha >= 64 && alpha < 224) fringe++;
          if (alpha >= 224 && data.getUint8(i - 3) < 70) dark++;
        }
        return (
          coat: rgba(34, 39),
          face: rgba(27, 39),
          corner: rgba(1, 1)[3],
          fringe: fringe,
          dark: dark,
          pixels: data.buffer.asUint8List(),
        );
      } finally {
        image.dispose();
        picture.dispose();
      }
    }

    final front = await sample(1, 0);
    final side = await sample(0, 1);
    final back = await sample(-1, 0);
    expect(front.corner, 0);
    expect(front.fringe, greaterThan(100));
    expect(front.coat[3], 255);
    expect(front.coat[0], greaterThan(120));
    expect(front.face[0], lessThan(100));
    final translucent = await sample(1, 0, pigment: const Color(0x80ff6a1a));
    var largestOpacityError = 0.0;
    for (var i = 0; i < front.pixels.length; i++) {
      largestOpacityError = math.max(largestOpacityError,
          (translucent.pixels[i] - front.pixels[i] * 128 / 255).abs());
    }
    expect(largestOpacityError, lessThanOrEqualTo(2));
    expect(side.coat[3], 255);
    expect(front.dark, greaterThan(20));
    expect(side.dark, lessThan(front.dark));
    expect(back.dark, 0);
    expect(back.face[0], greaterThan(120));
    final transparent = await sample(1, 0, ink: const Color(0x00151515));
    final withoutEyes = await sample(1, 0, hideEyes: true);
    expect(transparent.face, withoutEyes.face);
    expect(transparent.dark, withoutEyes.dark);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
