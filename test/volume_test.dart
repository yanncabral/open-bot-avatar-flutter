import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_bot_avatar/open_bot_avatar.dart';
import 'package:open_bot_avatar/src/definition.dart';
import 'package:open_bot_avatar/src/volume.dart';

AvatarVolume volume(String id, [double depth = 6]) {
  final avatar = getAvatarExample(id)!;
  return AvatarVolume(parseAvatarPath(avatar.path), avatar.eyes, depth);
}

void main() {
  test('rounded slice paths omit midpoints between straight corners', () {
    final path = svgSliceContours(const [
      [Offset.zero, Offset(10, 0), Offset(10, 10), Offset(0, 10)],
    ]);
    // Absolute commands equivalent to the reference's relative path.
    expect(path, 'M5 0L10 0L10 10L0 10L0 0Z');
  });

  test('only volume-owned contours retain their serialization and bounds', () {
    final slice = volume('controller')
        .depthSlices
        .firstWhere((slice) => slice.contours != null);
    final generated = slice.contours!;
    expect(() => generated.first[0] = Offset.zero, throwsUnsupportedError);
    expect(() => generated.clear(), throwsUnsupportedError);

    final editable = [
      [
        Offset.zero,
        const Offset(10, 0),
        const Offset(10, 10),
        const Offset(0, 10)
      ]
    ];
    final before = svgSliceContours(editable);
    expect(sliceContourBounds(editable).right, 10);
    editable.first[1] = const Offset(15, 0);
    expect(svgSliceContours(editable), isNot(before));
    expect(sliceContourBounds(editable).right, 15);
  });

  test('compact SVG slice curves retain the Canvas contour geometry', () {
    final controller = volume('controller');
    for (final stack in [controller.depthSlices, controller.horizontalSlices]) {
      final slice = stack.firstWhere((slice) =>
          slice.contours != null &&
          svgSliceContours(slice.contours!).contains('T'));
      final source = svgSliceContours(slice.contours!);
      final actual = parseAvatarPath(source, centered: true).computeMetrics();
      final expected = slice.outline.computeMetrics();
      final lengths = actual.map((path) => path.length).toList();
      final reference = expected.map((path) => path.length).toList();
      expect(lengths, hasLength(reference.length));
      for (final (i, length) in lengths.indexed) {
        expect(length, closeTo(reference[i], .001));
      }
    }
  });

  test('split eyes use the first part when neither part hosts both', () {
    const left = 'M15 30H45V70H15Z';
    const right = 'M55 30H85V70H55Z';
    for (final (path, heights) in [
      ('$left $right', [20, 0]),
      ('$right $left', [0, 20]),
    ]) {
      final definition = AvatarDefinition.fromJson({
        'version': 1,
        'id': 'split',
        'name': 'Split',
        'body': {'path': path},
        'eyes': {'x': 50, 'y': 50, 'spacing': 40, 'scale': 1},
      });
      final polygons = <List<Offset>>[];
      final outline = parseAvatarPath(definition.path, polygons: polygons);
      final volume =
          AvatarVolume(outline, definition.eyes, 6, polygons: polygons);
      expect(volume.eyePlanes.map((plane) => plane.height), heights);
      expect(
          volume.eyePlanes.map((plane) => volume.socketDepth(plane.center, 1)),
          heights);
    }
  });

  test('volume boundaries follow the sampled outline used for distances', () {
    const center = Offset(50, 50);
    final polygons = <List<Offset>>[];
    final outline = parseAvatarPath(
      'M20 50A30 30 0 1 1 80 50A30 30 0 1 1 20 50Z',
      polygons: polygons,
    );
    final points = polygons.single;
    final edge = (points[3] + points[4]) / 2;
    final betweenCurveAndChord = center + (edge - center) * 1.0003;
    expect(outline.contains(betweenCurveAndChord), isTrue);
    final volume = AvatarVolume(
      outline,
      const AvatarEyes(x: 50, y: 50, spacing: 10, scale: 1),
      6,
      polygons: polygons,
    );
    expect(volume.socketDepth(center, 0), greaterThan(0));
    expect(volume.socketDepth(betweenCurveAndChord, 0), 0);
  });

  test('flat composition preserves curves on a counter-wound body', () {
    final polygons = <List<Offset>>[];
    final reversed = <Path>[];
    final outline = parseAvatarPath(
      'M20 50A30 30 0 1 0 80 50A30 30 0 1 0 20 50Z',
      polygons: polygons,
      reversedContours: reversed,
    );
    final volume = AvatarVolume(
      outline,
      const AvatarEyes(x: 50, y: 50, spacing: 10, scale: 1),
      6,
      polygons: polygons,
      reversedContours: reversed,
    );
    final core = volume.depthSlices.singleWhere((slice) => slice.at == 0);
    for (var index = 0; index < 180; index++) {
      final angle = index * math.pi / 90;
      final direction = Offset(math.cos(angle), math.sin(angle));
      final point = const Offset(50, 50) + direction * 29.99;
      expect(core.windingOutline!.contains(point), outline.contains(point));
    }
  });

  test('sets the eye plane on the rounded slab', () {
    final controller = volume('controller');
    expect(controller.eyePlanes.map((plane) => plane.height), [15, 15]);
    expect(controller.eyePlanes.every((plane) => plane.slope.distance == 0),
        isTrue);
    expect(controller.horizontalSlices, isNotEmpty);
  });

  test('projects the eyes on the mug face with opposing surface slopes', () {
    final mug = volume('mug');
    // Open Bot Avatar buildVolume at e10afe4, with its default volume factor.
    expect(mug.eyePlanes.first.height, closeTo(26.8328, .08));
    expect(mug.eyePlanes.last.height, closeTo(26.8328, .08));
    expect(mug.eyePlanes.first.slope.dx, closeTo(.29827, .01));
    expect(mug.eyePlanes.last.slope.dx, closeTo(-.29827, .01));
  });

  test('turns the barbell about the shared horizontal axis', () {
    final barbell = volume('barbell');
    expect(barbell.eyePlanes.first.height, closeTo(17, .08));
    final largest = barbell.horizontalSlices
        .map((slice) => slice.outline.getBounds().width)
        .reduce((a, b) => a > b ? a : b);
    expect(largest, closeTo(66, .08));
  });

  test('multipart symmetry matches reference scanlines at fractional edges',
      () {
    const eyes = AvatarEyes(x: 28, y: 50, spacing: 16, scale: 1);
    const right = 'M62.5 43H89.5V57H62.5Z';
    for (final (top, expectedDepth) in [(33.25, 33.25), (33.5, 36.0)]) {
      final polygons = <List<Offset>>[];
      final outline = parseAvatarPath('M10.5 $top H46.5V66.5H10.5Z $right',
          polygons: polygons);
      final avatar = AvatarVolume(outline, eyes, 6, polygons: polygons);
      expect(avatar.maxDepth, closeTo(expectedDepth, 1e-9));
    }
  });

  test('overlapping contours follow the reference cutout threshold', () {
    const eyes = AvatarEyes(x: 38, y: 50, spacing: 16, scale: 1);
    const body = 'M20.25 20.25H74.25V79.75H20.25Z';
    for (final (right, parts) in [(80, 1), (81, 2)]) {
      final polygons = <List<Offset>>[];
      final outline = parseAvatarPath('$body M65 39.25V59.75H$right V39.25Z',
          polygons: polygons);
      final avatar = AvatarVolume(outline, eyes, 0, polygons: polygons);
      expect(avatar.depthSlices, hasLength(parts));
    }
  });

  test('a symmetric cutout prevents a part from revolving', () {
    const body = 'M5 35H55V65H5Z M65 45H95V55H65Z';
    const eyes = AvatarEyes(x: 30, y: 40, spacing: 10, scale: 1);
    final solid = AvatarVolume(parseAvatarPath(body), eyes, 6);
    final cutout = AvatarVolume(
      parseAvatarPath('$body M15 42V58H45V42Z'),
      eyes,
      6,
    );

    expect(solid.maxDepth, closeTo(30, .01));
    expect(cutout.maxDepth, lessThan(22));
  });

  test('subpixel cutout participates in solid classification', () {
    const body = 'M5 40H55V60H5Z M65 45H95V55H65Z';
    const eyes = AvatarEyes(x: 30, y: 45, spacing: 10, scale: 1);
    final solid = AvatarVolume(parseAvatarPath(body), eyes, 6);
    final cutout = AvatarVolume(
      parseAvatarPath('$body M15 49.6V50.4H45V49.6Z'),
      eyes,
      6,
    );

    expect(solid.maxDepth, closeTo(20, .01));
    expect(cutout.maxDepth, lessThan(19));
  });

  test('zero depth keeps the silhouette in the source plane', () {
    final flat = volume('mug', 0);
    expect(flat.horizontalSlices, isEmpty);
    expect(flat.depthSlices, hasLength(2));
    expect(flat.depthSlices.every((slice) => slice.at == 0), isTrue);
    final handle = flat.depthSlices.last.outline;
    expect(handle.contains(const Offset(75, 53)), isFalse);
    expect(handle.contains(const Offset(83, 53)), isTrue);
    expect(flat.eyePlanes.every((plane) => plane.height == 0), isTrue);
  });

  test(
      'small frames retain the core and outer slices while dropping subpixel cuts',
      () {
    final controller = volume('controller');
    final slices = controller
        .projectedSlices(
          axis: VolumeAxis.depth,
          sweep: .5,
          insetScale: .85,
          logicalSize: 24,
        )
        .toList();
    expect(slices.length, lessThan(controller.depthSlices.length / 2));
    expect(slices.any((slice) => slice.at == 0), isTrue);
    expect(
        slices.every((slice) =>
            slice.inset == 0 || slice.at.abs() * .5 > slice.inset * .85),
        isTrue);
    final front = controller.projectedSlices(
      axis: VolumeAxis.depth,
      sweep: 0,
      insetScale: 1,
      logicalSize: 100,
    );
    expect(front.every((slice) => slice.inset == 0), isTrue);
    final noDepth = volume('controller', 0).projectedSlices(
      axis: VolumeAxis.depth,
      sweep: 1,
      insetScale: 0,
      logicalSize: 24,
    );
    expect(noDepth.single.at, 0);
  });

  test('thin chat tail receives local depth slices', () {
    final chat = volume('chat');
    final refined = chat.depthSlices.where((slice) {
      final box = slice.outline.getBounds();
      return slice.at > 0 && box.width < 30 && box.bottom > 80;
    }).toList();
    expect(refined, isNotEmpty);
    expect(
        refined.every((slice) => slice.outline.getBounds().left < 35), isTrue);
    expect(chat.depthSlices.first.at, lessThan(-10));
    expect(chat.depthSlices.last.at, greaterThan(10));
  });

  test('side profile of the revolved mug reaches the source rim', () {
    final definition = getAvatarExample('mug')!;
    final polygons = <List<Offset>>[];
    final path = parseAvatarPath(definition.path, polygons: polygons);
    final mug = AvatarVolume(path, definition.eyes, 6, polygons: polygons);
    final center = mug.horizontalSlices
        .reduce((a, b) => (a.at - 42).abs() <= (b.at - 42).abs() ? a : b);
    final bounds = center.outline.getBounds();
    // Side slice of the mug's revolved body at x=41.8, upstream e10afe4.
    expect(center.at, closeTo(41.8, .05));
    expect(bounds.top, closeTo(20, .03));
    expect(bounds.bottom, closeTo(86, .03));
    expect(bounds.width, closeTo(55.99857, .03));
  });
}
