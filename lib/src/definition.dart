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

  factory AvatarDefinition.fromJson(Object? json) {
    final result = validateAvatar(json);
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
  const AvatarValidation._(this.value, this.errors);

  final AvatarDefinition? value;
  final List<String> errors;
  bool get ok => value != null;
}

AvatarValidation validateAvatar(Object? input) {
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
  final name = json['name'] is String ? (json['name'] as String).trim() : '';
  if (name.isEmpty ||
      name.length > 40 ||
      RegExp(r'[\x00-\x1f<>]').hasMatch(name)) {
    errors.add('name must be 1-40 printable characters without < or >');
  }

  final body = json['body'];
  String? data;
  if (body is Map<Object?, Object?>) {
    _checkFields(body, 'body.', const ['path'], errors);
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
      if (eyes.scale < .6 || eyes.scale > 1.8) {
        errors.add('Eye scale must be between 0.6 and 1.8.');
      }
      if (eyes.spacing < 7 * eyes.scale || eyes.spacing > 40) {
        errors.add('Eye spacing must be between seven times the scale and 40.');
      }
    }
  } else {
    errors.add('eyes must be an object { x, y, spacing, scale }');
  }

  if (data != null) {
    try {
      _validateOutline(parseAvatarPath(data), eyes, errors);
    } on FormatException catch (error) {
      errors.add('body.path: ${error.message}');
    }
  }
  if (errors.isNotEmpty || id is! String || data == null || eyes == null) {
    return AvatarValidation._(null, List.unmodifiable(errors));
  }
  return AvatarValidation._(
      AvatarDefinition(id: id, name: name, path: data, eyes: eyes), const []);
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

void _validateOutline(Path path, AvatarEyes? eyes, List<String> errors) {
  final bounds = _outlineBounds(path);
  if (!bounds.isFinite) {
    errors.add('The silhouette must fit in the 6–94 safe area.');
    return;
  }
  if (bounds.left < 6 ||
      bounds.top < 6 ||
      bounds.right > 94 ||
      bounds.bottom > 94) {
    errors.add('The silhouette must fit in the 6–94 safe area.');
  }
  if (bounds.longestSide < 40 || bounds.shortestSide < 14) {
    errors.add('The silhouette must be at least 40 by 14 units.');
  }
  var area = 0;
  for (var y = bounds.top.floor() + .5; y < bounds.bottom && area < 600; y++) {
    for (var x = bounds.left.floor() + .5; x < bounds.right; x++) {
      if (path.contains(Offset(x, y))) area++;
    }
  }
  if (area < 600) {
    errors.add('The silhouette needs at least 600 square units of fill.');
  }
  if (eyes != null &&
      !eyeOutlinesFit(path, eyes, eyes.scale, Offset.zero, 1.2)) {
    errors.add('Both eyes need 1.2 units of margin inside the silhouette.');
  }
}

/// Test the stadium perimeter including its straight sides, and optionally
/// the wider happy arc that can be displayed at the same eye settings.
bool eyeOutlinesFit(
    Path path, AvatarEyes eyes, double scale, Offset gaze, double margin,
    {bool includeArc = false}) {
  final radius = 2 * scale + margin;
  final flank = 3.5 * scale;
  final arcRadius = 1.2 * scale + margin;
  for (final side in [-1, 1]) {
    final center = Offset(eyes.x + side * eyes.spacing / 2, eyes.y) + gaze;
    bool outside(Offset point) => !path.contains(center + point);
    if (outside(Offset.zero)) return false;
    for (var i = 0; i < 16; i++) {
      final angle = i * math.pi / 8;
      final sine = math.sin(angle);
      if (outside(
          Offset(math.cos(angle) * radius, sine * radius + sine.sign * flank)))
        return false;
    }
    for (final y in [-flank / 2, 0.0, flank / 2]) {
      if (outside(Offset(-radius, y)) || outside(Offset(radius, y)))
        return false;
    }
    if (includeArc) {
      for (var i = 0; i <= 8; i++) {
        final t = i / 8, m = 1 - t;
        final point = Offset(2.88 * scale * (2 * t - 1),
            11 * scale * (.1 * (m * m + t * t) - .84 * m * t));
        for (var k = 0; k < 8; k++) {
          if (outside(point + Offset.fromDirection(k * math.pi / 4, arcRadius)))
            return false;
        }
      }
    }
  }
  return true;
}

Rect _outlineBounds(Path path) {
  var left = double.infinity;
  var right = double.negativeInfinity;
  var top = double.infinity;
  var bottom = double.negativeInfinity;
  for (final contour in path.computeMetrics()) {
    final count = (contour.length * 4).ceil().clamp(1, 4000);
    for (var i = 0; i <= count; i++) {
      final point =
          contour.getTangentForOffset(contour.length * i / count)!.position;
      left = math.min(left, point.dx);
      right = math.max(right, point.dx);
      top = math.min(top, point.dy);
      bottom = math.max(bottom, point.dy);
    }
  }
  return Rect.fromLTRB(left, top, right, bottom);
}
