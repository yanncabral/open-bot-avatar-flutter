import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_bot_avatar/open_bot_avatar.dart';
import 'package:open_bot_avatar/src/definition.dart' show parseAvatarPath;

void main() {
  test('reversing SVG contours retains the exact curved outline', () {
    final reversed = <Path>[];
    final outline = parseAvatarPath(
        'M10 55C10 18 48 18 48 55S10 92 10 55Z '
        'M57 45Q65 25 73 45T89 45A16 20 0 0 1 57 45',
        reversedContours: reversed);
    expect(reversed, hasLength(2));
    for (final (index, contour) in outline.computeMetrics().indexed) {
      final backward = reversed[index].computeMetrics().single;
      expect(backward.length, closeTo(contour.length, .02));
      for (final fraction in [.12, .25, .53, .82]) {
        final forward = contour.getTangentForOffset(contour.length * fraction)!;
        // The backward path starts at the final explicit endpoint, before
        // traversing the reversed curve segments and the implicit close.
        final end = backward.getTangentForOffset(0)!.position;
        final start = contour.getTangentForOffset(0)!.position;
        final closingLength = (end - start).distance;
        final offset = (backward.length * (1 - fraction) - closingLength) %
            backward.length;
        final reverse = backward.getTangentForOffset(offset)!;
        expect((forward.position - reverse.position).distance, lessThan(.12));
      }
    }
  });

  test('explicit draws after close start a separate sampled contour', () {
    final polygons = <List<Offset>>[];
    final reversed = <Path>[];
    final canonical = StringBuffer();
    final path = parseAvatarPath('M20 20H50V50H20Z L70 40 L80 70 L60 70',
        polygons: polygons, canonical: canonical, reversedContours: reversed);
    expect(canonical.toString(), 'M20 20L50 20L50 50L20 50ZL70 40L80 70L60 70');
    expect(polygons.map((poly) => poly.length), [4, 3]);
    expect(polygons.last, [
      const Offset(70, 40),
      const Offset(80, 70),
      const Offset(60, 70),
    ]);
    expect(path.computeMetrics(), hasLength(2));
    expect(reversed, hasLength(2));
    expect(path.contains(const Offset(68, 62)), isTrue);
  });

  test('optional JSON normalization follows the reference path syntax', () {
    final input = {
      'version': 1,
      'id': 'rounded',
      'name': ' Rounded ',
      'body': {'path': 'm20.004 20 h40 q10 0 10 10 t0 20 v20 h-50'},
      'eyes': {'x': 45, 'y': 45, 'spacing': 15, 'scale': 1},
    };
    final normalized = AvatarDefinition.fromJson(input, normalizePath: true);
    expect(normalized.name, 'Rounded');
    expect(
        normalized.path, 'M20 20L60 20Q70 20 70 30Q70 40 70 50L70 70L20 70Z');
    expect(validateAvatar(normalized.toJson(), normalizePath: true).value?.path,
        normalized.path);
    expect(validateAvatar(input).value?.path, (input['body'] as Map)['path']);
  });

  test('JSON path normalization rounds from the original fraction', () {
    final input = {
      'version': 1,
      'id': 'rounding-midpoint',
      'name': 'Rounding midpoint',
      'body': {
        'path': 'M16.005 15 Q0.004999999999999999 40 16.005 85H94V15Z',
      },
      'eyes': {'x': 50, 'y': 50, 'spacing': 14, 'scale': 1},
    };
    expect(validateAvatar(input, normalizePath: true).value?.path,
        'M16.01 15Q0 40 16.01 85L94 85L94 15Z');
    expect(
      validateAvatar({
        ...input,
        'body': {'path': ' ' * 6001}
      }).errors,
      ['body.path: path is empty'],
    );
  });

  test('JSON name normalization preserves upstream whitespace semantics', () {
    final input = {
      'version': 1,
      'id': 'name-space',
      'name': '\uFEFF \u0085Avatar\u0085 \u00A0',
      'body': {'path': 'M20 20H80V80H20Z'},
      'eyes': {'x': 50, 'y': 50, 'spacing': 15, 'scale': 1},
    };
    expect(validateAvatar(input).value?.name, '\u0085Avatar\u0085');
    expect(validateAvatar({...input, 'name': '\uFEFF \u00A0'}).ok, isFalse);
  });

  test('accepts a closing command after the maximum number of segments', () {
    AvatarValidation validate(String path) => validateAvatar({
          'version': 1,
          'id': 'limit',
          'name': 'Limit',
          'body': {'path': path},
          'eyes': {'x': 50, 'y': 50, 'spacing': 15, 'scale': 1},
        }, normalizePath: true);

    final limit = 'M20 20H80V80H20${'L20 80' * 396}';
    final implicit = validate(limit);
    final explicit = validate('${limit}Z');
    expect(implicit.ok, isTrue);
    expect(explicit.ok, isTrue);
    expect(implicit.value!.path, explicit.value!.path);
    expect(validate('${limit}L20 80Z').errors.single, contains('400 segments'));
  });

  test('JSON fill sampling uses the reference boundary at 600 units', () {
    AvatarValidation rectangle(double left) => validateAvatar({
          'version': 1,
          'id': 'threshold',
          'name': 'Threshold',
          'body': {'path': 'M$left 30H60.5V45H$left'},
          'eyes': {'x': 40.5, 'y': 37.5, 'spacing': 14, 'scale': 1},
        });
    expect(rectangle(20.4).ok, isTrue);
    expect(rectangle(20.5).errors, [
      'body fill area 585 is too thin to carry eyes; must be at least 600 units²'
    ]);
  });

  test('eye clearance follows the reference tie rule on an outline', () {
    AvatarValidation rectangle(double eyeX) => validateAvatar({
          'version': 1,
          'id': 'touch',
          'name': 'Touch',
          'body': {'path': 'M20 20H80V80H20Z'},
          'eyes': {'x': eyeX, 'y': 50, 'spacing': 16, 'scale': 1},
        });
    expect(rectangle(31.2).ok, isTrue);
    expect(
        rectangle(68.8).errors.single,
        'eyes must sit inside the body with 1.2 units margin; '
        'point (80, 50) is outside or in a hole. '
        'Move eyes.x/y toward the widest solid area, reduce spacing or scale.');
  });

  test('validation reports overflowing edges, measured size and fill', () {
    final input = {
      'version': 1,
      'id': 'check',
      'name': 'Check',
      'eyes': {'x': 40, 'y': 36.5, 'spacing': 14, 'scale': 1},
    };
    final overflow = validateAvatar({
      ...input,
      'body': {'path': 'M5.5 20H94.5V94.25H5.5Z'},
    });
    expect(overflow.errors.single,
        contains('left edge x=5.5, right edge x=94.5, bottom edge y=94.3'));

    final thin = validateAvatar({
      ...input,
      'body': {'path': 'M20 30H60V43H20Z'},
      'eyes': {'x': 40, 'y': 36.5, 'spacing': 4, 'scale': .5},
    });
    expect(thin.errors, [
      'eyes.scale 0.5 out of range 0.6..1.8',
      startsWith('body is too small (40x13)'),
      startsWith('body fill area 520'),
    ]);
    final spacing = validateAvatar({
      ...input,
      'body': {'path': 'M20 20H80V80H20Z'},
      'eyes': {'x': 50, 'y': 50, 'spacing': 6.99999, 'scale': 1},
    });
    expect(spacing.errors, [
      'eyes.spacing 6.99999 out of range 7..40 for scale 1',
    ]);
  });

  test('JSON validation reports independent fields and path errors together',
      () {
    final result = validateAvatar({
      'version': 2,
      'id': 'invalid slug',
      'name': 'Example',
      'body': {'path': 'M20 20R80 80', 'extra': true},
      'eyes': {'x': 50, 'y': 50, 'spacing': 'wide'},
    });
    expect(result.ok, isFalse);
    expect(result.errors, [
      'version must be 1',
      startsWith('id must be a lowercase slug'),
      'unknown field "body.extra" (only "path" is allowed)',
      'eyes.spacing, eyes.scale must be finite numbers',
      'body.path: unsupported character "R" (allowed commands: M L H V C S Q T A Z)',
    ]);
  });

  test(
      'JSON import validates the rounded geometry and reports the missed eye point',
      () {
    const path = 'M5.999 20H80V80H5.999Z';
    final input = {
      'version': 1,
      'id': 'boundary',
      'name': 'Boundary',
      'body': {'path': path},
      'eyes': {'x': 40, 'y': 50, 'spacing': 15, 'scale': 1},
    };
    expect(validateAvatar(input).value?.path, path);
    expect(validateAvatar(input, normalizePath: true).value?.path,
        'M6 20L80 20L80 80L6 80Z');
    for (final (x, point) in [(5.0, '0.7, 50'), (16.7, '6, 53.5')]) {
      final outside = validateAvatar({
        ...input,
        'eyes': {'x': x, 'y': 50, 'spacing': 15, 'scale': 1},
      });
      expect(outside.errors.single,
          contains('point ($point) is outside or in a hole'));
    }
  });

  test('empty contours report the reference size, area and eye errors', () {
    final result = validateAvatar({
      'version': 1,
      'id': 'test',
      'name': 'Test',
      'body': {'path': 'M20 20L30 30Z'},
      'eyes': {'x': 50, 'y': 50, 'spacing': 12, 'scale': 1},
    });
    expect(result.errors, [
      'body is too small (-Infinityx-Infinity); use at least 40 units on '
          'the long side and 14 on the short side',
      'body fill area 0 is too thin to carry eyes; must be at least 600 units²',
      'eyes must sit inside the body with 1.2 units margin; point (47.2, 50) '
          'is outside or in a hole. Move eyes.x/y toward the widest solid area, '
          'reduce spacing or scale.',
    ]);
  });

  test('JSON import closes contours and preserves nonzero holes', () {
    final definition = AvatarDefinition.fromJson({
      'version': 1,
      'id': 'frame',
      'name': 'Frame',
      'body': {'path': 'm15 15 h70 v70 h-70 M30 33 v45 h40 v-45'},
      'eyes': {'x': 50, 'y': 23.5, 'spacing': 15, 'scale': 1},
    });
    final outline = parseAvatarPath(definition.path);
    expect(outline.contains(const Offset(20, 50)), isTrue);
    expect(outline.contains(const Offset(50, 50)), isFalse);
    expect(outline.computeMetrics().every((metric) => metric.isClosed), isTrue);
  });

  test('volume contours retain vertices and sample curved SVG segments', () {
    final polygons = <List<Offset>>[];
    parseAvatarPath(
        'M20 50 A30 30 0 0 1 80 50 Q80 80 50 80 C34 80 20 68 20 50Z',
        polygons: polygons);
    final contour = polygons.single;
    expect(contour.first, const Offset(20, 50));
    expect(contour.last, const Offset(20, 50));
    expect(contour, contains(const Offset(50, 80)));
    expect(contour.map((point) => point.dy),
        everyElement(inInclusiveRange(20, 80)));
    expect(contour.any((point) => point.dy < 20.05), isTrue);
  });

  test('the rotated watering can rim matches its SVG ellipse', () {
    final rim = parseAvatarPath('M78.7 43A7 4.5 25 0 1 91.3 49'
        'A7 4.5 25 0 1 78.7 43Z');
    expect(rim.contains(const Offset(85, 46)), isTrue);
    expect(rim.contains(const Offset(85, 40)), isFalse);
    expect(rim.contains(const Offset(85, 52)), isFalse);
  });

  test('quadratic, smooth cubic, relative and explicit curve commands agree',
      () {
    final short = parseAvatarPath(
        'M20 50 q-5-30 30-30 t30 30 c0 14-13 30-30 30 s-30-16-30-30z');
    final long = parseAvatarPath(
        'M20 50 Q15 20 50 20 Q85 20 80 50 C80 64 67 80 50 80 C33 80 20 64 20 50Z');
    expect(short.getBounds(), long.getBounds());
    expect(short.computeMetrics().single.length,
        closeTo(long.computeMetrics().single.length, 1e-8));
  });

  test('expanded rotated arcs follow the reference contour samples', () {
    final polygons = <List<Offset>>[];
    parseAvatarPath(
      'M20 25A30 17 -407 1 1 80 65Z',
      polygons: polygons,
    );
    final contour = polygons.single;
    expect(contour, hasLength(64));
    for (final (index, x, y) in [
      (1, 22.05130681759033, 22.62351799404703),
      (7, 35.628486581051845, 9.729203393729257),
      (32, 91.1401907984895, -2.6617742897262673),
      (62, 81.97672210698478, 62.57379485364331),
    ]) {
      expect(contour[index].dx, closeTo(x, 1e-9));
      expect(contour[index].dy, closeTo(y, 1e-9));
    }
  });

  test('v1 arcs require separate valid flags and bounded nonnegative radii',
      () {
    for (final (data, message) in [
      ('M20 50A30 30 0 011 80 50Z', 'command A expects 7 numbers'),
      ('M20 50A-30 30 0 0 1 80 50Z', 'arc radii must be non-negative'),
      (
        'M20 50A121 30 0 0 1 80 50Z',
        'coordinate 121 far outside the 0..100 viewBox'
      ),
      (
        'M20 50A30 30 0 2 1 80 50Z',
        'arc flags must be 0 or 1, written as separate numbers'
      ),
      ('M20 50 L1e999 70Z', 'non-finite number'),
      ('M20 50 Z 80 80', 'numbers after Z'),
      ('M20 50 L2e 70Z', 'cannot parse path near "e 70Z"'),
      ('Z', 'Z without an open subpath'),
    ]) {
      expect(
          () => parseAvatarPath(data),
          throwsA(isA<FormatException>()
              .having((error) => error.message, 'message', message)),
          reason: data);
    }
    final circle =
        parseAvatarPath('M20 50A30 30 0 0 1 80 50A30 30 0 0 1 20 50Z');
    expect(circle.contains(const Offset(50, 22)), isTrue);
    expect(circle.contains(const Offset(50, 18)), isFalse);
    expect(() => parseAvatarPath('M-60 -60H60V60H-60Z'), throwsFormatException);
    expect(
        parseAvatarPath('M-60 -60H60V60H-60Z', centered: true)
            .contains(Offset.zero),
        isTrue);
  });
}
