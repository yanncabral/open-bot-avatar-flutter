import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui';

part 'svg_path.dart';

/// Eye placement in the 100 × 100 coordinate space.
class AvatarEyes {
  const AvatarEyes(
      {required this.x,
      required this.y,
      required this.spacing,
      required this.scale});

  final double x, y, spacing, scale;

  Map<String, double> toJson() =>
      {'x': x, 'y': y, 'spacing': spacing, 'scale': scale};
}

/// A version 1 Open Bot Avatar silhouette.
class AvatarDefinition {
  const AvatarDefinition(
      {required this.id,
      required this.name,
      required this.path,
      required this.eyes});

  factory AvatarDefinition.fromJson(Object? json,
      {bool normalizePath = false}) {
    final result = validateAvatar(json, normalizePath: normalizePath);
    return result.value ?? (throw FormatException(result.errors.join('\n')));
  }

  final String id, name, path;
  final AvatarEyes eyes;
  int get version => 1;

  Map<String, Object> toJson() => {
        'version': version,
        'id': id,
        'name': name,
        'body': {'path': path},
        'eyes': eyes.toJson(),
      };
}

/// Result of checking an imported definition.
class AvatarValidation {
  const AvatarValidation._(this.value, this.errors, [this._normalizedPath]);

  final AvatarDefinition? value;
  final List<String> errors;
  final String? _normalizedPath;
  bool get ok => value != null;
}

final _typedDefinitions = Expando<AvatarValidation>();

/// Validates an immutable typed definition once for the rendering entry points.
AvatarValidation validateTypedAvatar(AvatarDefinition definition) =>
    _typedDefinitions[definition] ??= validateAvatar(definition.toJson());

/// Canonical path already computed when the definition was validated.
String? validatedAvatarPath(AvatarDefinition definition) =>
    _typedDefinitions[definition]?._normalizedPath;

// Use the reference's ECMAScript whitespace set. Dart's String.trim also
// strips U+0085, which counts toward the upstream name length.
final _nameContent = RegExp(r'\S(?:.*\S)?', dotAll: true);

/// Checks a definition and optionally returns its path in canonical SVG form.
AvatarValidation validateAvatar(Object? input, {bool normalizePath = false}) {
  final Object? json;
  try {
    json = input is String ? jsonDecode(input) : input;
  } on FormatException catch (error) {
    return AvatarValidation._(null, [error.message]);
  }
  if (json is! Map<Object?, Object?>) {
    return const AvatarValidation._(null, ['definition must be a JSON object']);
  }
  final errors = <String>[];
  _checkFields(
      json, '', const ['version', 'id', 'name', 'body', 'eyes'], errors);
  if (json['version'] != 1) errors.add('version must be 1');
  final id = json['id'];
  if (id is! String ||
      !RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,38}[a-z0-9])?$').hasMatch(id)) {
    errors.add('id must be a lowercase slug of 1-40 chars [a-z0-9-]');
  }
  final rawName = json['name'];
  final name = rawName is String ? _nameContent.stringMatch(rawName) ?? '' : '';
  if (name.isEmpty ||
      name.length > 40 ||
      RegExp(r'[\x00-\x1f<>]').hasMatch(name)) {
    errors.add('name must be 1-40 printable characters without < or >');
  }

  final body = json['body'];
  String? data;
  if (body is Map<Object?, Object?>) {
    for (final key in body.keys) {
      if (key != 'path') {
        errors.add('unknown field "body.$key" (only "path" is allowed)');
      }
    }
    final path = body['path'];
    if (path is String) {
      data = path;
    } else {
      errors.add('body.path must be a string');
    }
  } else {
    errors.add('body must be an object { "path": "..." }');
  }

  final eyeFields = json['eyes'];
  AvatarEyes? eyes;
  if (eyeFields is Map<Object?, Object?>) {
    const keys = ['x', 'y', 'spacing', 'scale'];
    _checkFields(eyeFields, 'eyes.', keys, errors);
    final bad = keys.where((key) {
      final value = eyeFields[key];
      return value is! num || !value.isFinite;
    }).toList();
    if (bad.isNotEmpty) {
      errors.add('eyes.${bad.join(', eyes.')} must be finite numbers');
    } else {
      eyes = AvatarEyes(
        x: (eyeFields['x'] as num).toDouble(),
        y: (eyeFields['y'] as num).toDouble(),
        spacing: (eyeFields['spacing'] as num).toDouble(),
        scale: (eyeFields['scale'] as num).toDouble(),
      );
      final scale = _validationNumber(eyes.scale);
      if (eyes.scale < .6 || eyes.scale > 1.8) {
        errors.add('eyes.scale $scale out of range 0.6..1.8');
      }
      final minSpacing = 7 * eyes.scale;
      if (eyes.spacing < minSpacing || eyes.spacing > 40) {
        errors
            .add('eyes.spacing ${_validationNumber(eyes.spacing)} out of range '
                '${_validationCoordinate(minSpacing)}..40 for scale $scale');
      }
    }
  } else {
    errors.add('eyes must be an object { x, y, spacing, scale }');
  }

  String? normalized;
  if (data != null) {
    try {
      final polygons = <List<Offset>>[];
      final canonical = StringBuffer();
      parseAvatarPath(data, canonical: canonical);
      normalized = canonical.toString();
      parseAvatarPath(normalized, polygons: polygons);
      if (normalizePath) data = normalized;
      _validateOutline(
          polygons.where((polygon) => polygon.length >= 3).toList(),
          eyes,
          errors);
    } on FormatException catch (error) {
      errors.add('body.path: ${error.message}');
    }
  }
  if (errors.isNotEmpty || id is! String || data == null || eyes == null) {
    return AvatarValidation._(null, List.unmodifiable(errors));
  }
  final definition =
      AvatarDefinition(id: id, name: name, path: data, eyes: eyes);
  final validation = AvatarValidation._(definition, const [], normalized);
  _typedDefinitions[definition] = validation;
  return validation;
}

void _checkFields(Map<Object?, Object?> object, String prefix,
    List<String> allowed, List<String> errors) {
  for (final key in object.keys) {
    if (!allowed.contains(key)) {
      errors
          .add('unknown field "$prefix$key" (allowed: ${allowed.join(', ')})');
    }
  }
}

void _validateOutline(
    List<List<Offset>> polygons, AvatarEyes? eyes, List<String> errors) {
  final bounds = _outlineBounds(polygons);
  final outside = [
    if (bounds.left < 6) 'left edge x=${_validationCoordinate(bounds.left)}',
    if (bounds.top < 6) 'top edge y=${_validationCoordinate(bounds.top)}',
    if (bounds.right > 94)
      'right edge x=${_validationCoordinate(bounds.right)}',
    if (bounds.bottom > 94)
      'bottom edge y=${_validationCoordinate(bounds.bottom)}',
  ];
  if (outside.isNotEmpty) {
    errors.add('body.path leaves the safe area (${outside.join(', ')}); '
        'keep geometry within 8..92');
  }
  if (math.max(bounds.width, bounds.height) < 40 ||
      math.min(bounds.width, bounds.height) < 14) {
    errors.add('body is too small (${_validationCoordinate(bounds.width)}'
        'x${_validationCoordinate(bounds.height)}); use at least 40 units on '
        'the long side and 14 on the short side');
  }
  final area = sampledAvatarFillArea(polygons, limit: 600);
  if (area < 600) {
    errors.add('body fill area $area is too thin to carry eyes; '
        'must be at least 600 units²');
  }

  if (eyes != null) {
    final miss = _firstEyeOutside(polygons, eyes, eyes.scale, Offset.zero, 1.2);
    if (miss != null) {
      errors.add('eyes must sit inside the body with 1.2 units margin; '
          'point (${_validationCoordinate(miss.dx)}, ${_validationCoordinate(miss.dy)}) '
          'is outside '
          'or in a hole. Move eyes.x/y toward the widest solid area, reduce '
          'spacing or scale.');
    }
  }
}

String _validationCoordinate(double value) =>
    _validationNumber(roundSvgNumber(value * 10) / 10);

/// Matches the reference renderer's Math.round.
double roundSvgNumber(double value) {
  final lower = value.floorToDouble();
  // Compare the fraction before rounding. Adding 0.5 can itself round the
  // double to an integer when the input sits one step below a half.
  return value - lower >= .5 ? lower + 1 : lower;
}

String _validationNumber(double value) =>
    value == 0 ? '0' : value.toString().replaceFirst(RegExp(r'\.0$'), '');

/// Estimates nonzero fill on the reference's one-unit sample grid.
int sampledAvatarFillArea(List<List<Offset>> polygons, {int? limit}) {
  final bounds = _outlineBounds(polygons);
  if (!bounds.isFinite) return 0;
  var area = 0;
  for (var y = bounds.top.floor() + .5;
      y < bounds.bottom && (limit == null || area < limit);
      y++) {
    final edges = _crossingsAt(polygons, y).toList()
      ..sort((a, b) => a.x.compareTo(b.x));
    var winding = 0, edge = 0;
    for (var x = bounds.left.floor() + .5; x < bounds.right; x++) {
      while (edge < edges.length && edges[edge].x < x) {
        winding += edges[edge++].direction;
      }
      if (winding != 0) area++;
    }
  }
  return area;
}

Iterable<({double x, int direction})> _crossingsAt(
    List<List<Offset>> polygons, double y) sync* {
  for (final polygon in polygons) {
    var a = polygon.last;
    for (final b in polygon) {
      if ((a.dy <= y) != (b.dy <= y)) {
        yield (
          x: a.dx + (y - a.dy) * (b.dx - a.dx) / (b.dy - a.dy),
          direction: b.dy > a.dy ? 1 : -1,
        );
      }
      a = b;
    }
  }
}

bool _containsEyePoint(List<List<Offset>> polygons, Offset point) {
  var winding = 0;
  // The reference tests eye points against crossings strictly to their
  // right. Filled area uses a separate scan from the left.
  for (final polygon in polygons) {
    if (polygon.length < 3) continue;
    var previous = polygon.last;
    for (final next in polygon) {
      final rises = previous.dy <= point.dy;
      if (rises != (next.dy <= point.dy)) {
        final cross = (next.dx - previous.dx) * (point.dy - previous.dy) -
            (point.dx - previous.dx) * (next.dy - previous.dy);
        if (rises ? cross > 0 : cross < 0) winding += rises ? 1 : -1;
      }
      previous = next;
    }
  }
  return winding != 0;
}

/// Test the stadium perimeter including its straight sides, and optionally
/// the wider happy arc that can be displayed at the same eye settings.
bool eyeOutlinesFit(List<List<Offset>> polygons, AvatarEyes eyes, double scale,
        Offset gaze, double margin, {bool includeArc = false}) =>
    _firstEyeOutside(polygons, eyes, scale, gaze, margin,
        includeArc: includeArc) ==
    null;

Offset? _firstEyeOutside(List<List<Offset>> polygons, AvatarEyes eyes,
    double scale, Offset gaze, double margin,
    {bool includeArc = false}) {
  final radius = 2 * scale + margin;
  final flank = (11 * scale / 2 + margin) - radius;
  final arcWidth = .72 * (4 * scale);
  final arcRadius = .6 * (4 * scale) / 2 + margin;
  for (final side in [-1, 1]) {
    final center = Offset(eyes.x + side * eyes.spacing / 2, eyes.y) + gaze;
    for (var i = 0; i < 16; i++) {
      final angle = i * math.pi / 8;
      final sine = math.sin(angle);
      final point = center +
          Offset(math.cos(angle) * radius,
              sine * radius + sine.sign * math.max(0, flank));
      if (!_containsEyePoint(polygons, point)) return point;
    }
    for (final y in [-flank / 2, 0.0, flank / 2]) {
      final left = center + Offset(-radius, y);
      final right = center + Offset(radius, y);
      if (!_containsEyePoint(polygons, left)) return left;
      if (!_containsEyePoint(polygons, right)) return right;
    }
    if (!_containsEyePoint(polygons, center)) return center;
    if (includeArc) {
      final left = center.dx - arcWidth;
      final right = center.dx + arcWidth;
      final base = center.dy + .1 * (11 * scale);
      final peak = center.dy - .42 * (11 * scale);
      for (var i = 0; i <= 8; i++) {
        final t = i / 8, m = 1 - t;
        final x = m * m * left + 2 * m * t * center.dx + t * t * right;
        final y = (m * m + t * t) * base + 2 * m * t * peak;
        for (var k = 0; k < 8; k++) {
          final sample =
              Offset(x, y) + Offset.fromDirection(k * math.pi / 4, arcRadius);
          if (!_containsEyePoint(polygons, sample)) return sample;
        }
      }
    }
  }
  return null;
}

Rect _outlineBounds(List<List<Offset>> polygons) {
  var left = double.infinity;
  var right = double.negativeInfinity;
  var top = double.infinity;
  var bottom = double.negativeInfinity;
  for (final contour in polygons) {
    for (final point in contour) {
      left = math.min(left, point.dx);
      right = math.max(right, point.dx);
      top = math.min(top, point.dy);
      bottom = math.max(bottom, point.dy);
    }
  }
  return Rect.fromLTRB(left, top, right, bottom);
}
