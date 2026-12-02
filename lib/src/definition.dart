import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui';

import 'package:path_parsing/path_parsing.dart';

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
  try {
    final Object? json = input is String ? jsonDecode(input) : input;
    final root =
        _object(json, 'avatar', {'version', 'id', 'name', 'body', 'eyes'});
    final id = root['id'];
    final name = root['name'];
    if (root['version'] != 1)
      throw const FormatException('Expected version 1.');
    if (id is! String ||
        !RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,38}[a-z0-9])?$').hasMatch(id)) {
      throw const FormatException('id must be a lowercase slug.');
    }
    if (name is! String ||
        name.trim().isEmpty ||
        name.trim().length > 40 ||
        RegExp(r'[\x00-\x1f<>]').hasMatch(name.trim())) {
      throw const FormatException(
          'name must be 1–40 printable characters without angle brackets.');
    }
    final body = _object(root['body'], 'body', {'path'});
    final data = body['path'];
    if (data is! String)
      throw const FormatException('body.path must be a string.');
    final path = parseAvatarPath(data);
    final bounds = _outlineBounds(path);
    if (!bounds.isFinite ||
        bounds.left < 6 ||
        bounds.top < 6 ||
        bounds.right > 94 ||
        bounds.bottom > 94) {
      throw const FormatException(
          'The silhouette must fit in the 6–94 safe area.');
    }
    if (bounds.longestSide < 40 || bounds.shortestSide < 14) {
      throw const FormatException(
          'The silhouette must be at least 40 by 14 units.');
    }
    var area = 0;
    for (var y = bounds.top.floor(); y < bounds.bottom && area < 600; y++) {
      for (var x = bounds.left.floor(); x < bounds.right; x++) {
        if (path.contains(Offset(x + .5, y + .5))) area++;
      }
    }
    if (area < 600)
      throw const FormatException(
          'The silhouette needs at least 600 square units of fill.');
    final eye = _object(root['eyes'], 'eyes', {'x', 'y', 'spacing', 'scale'});
    final eyes = AvatarEyes(
        x: _number(eye, 'x'),
        y: _number(eye, 'y'),
        spacing: _number(eye, 'spacing'),
        scale: _number(eye, 'scale'));
    if (eyes.scale < .6 || eyes.scale > 1.8) {
      throw const FormatException('Eye scale must be between 0.6 and 1.8.');
    }
    if (eyes.spacing < 7 * eyes.scale || eyes.spacing > 40) {
      throw const FormatException(
          'Eye spacing must be between seven times the scale and 40.');
    }
    if (!eyeOutlinesFit(path, eyes, eyes.scale, Offset.zero, 1.2)) {
      throw const FormatException(
          'Both eyes need 1.2 units of margin inside the silhouette.');
    }
    return AvatarValidation._(
        AvatarDefinition(id: id, name: name.trim(), path: data, eyes: eyes),
        const []);
  } on FormatException catch (error) {
    return AvatarValidation._(null, [error.message]);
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

Map<Object?, Object?> _object(Object? value, String field, Set<String> keys) {
  if (value is! Map<Object?, Object?> ||
      value.keys.any((key) => !keys.contains(key))) {
    throw FormatException('Invalid fields in $field.');
  }
  return value;
}

double _number(Map<Object?, Object?> fields, String key) {
  final value = fields[key];
  if (value is! num || !value.isFinite)
    throw FormatException('eyes.$key must be a finite number.');
  return value.toDouble();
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

Path parseAvatarPath(String data, {bool centered = false}) {
  if (data.length > 6000 || RegExp('[Mm]').allMatches(data).length > 16) {
    throw const FormatException('The outline exceeds the v1 SVG path limits.');
  }
  if (!RegExp(r'^\s*[Mm][MmZzLlHhVvCcSsQqTtAa0-9eE+.,\s-]+[Zz]\s*$')
      .hasMatch(data)) {
    throw const FormatException('Expected a closed SVG path.');
  }
  final proxy = _PathBuilder(centered ? -120 : -20);
  try {
    writeSvgPathDataToPath(data, proxy);
  } catch (_) {
    throw const FormatException('Malformed SVG path.');
  }
  if (proxy.open || proxy.invalid)
    throw const FormatException('Expected finite, closed contours.');
  return proxy.path;
}

class _PathBuilder implements PathProxy {
  _PathBuilder(this.minimum);

  final double minimum;
  final path = Path();
  bool open = false;
  bool invalid = false;
  int _commands = 0;

  void _check(List<double> values) {
    _commands++;
    if (_commands > 400 ||
        values.any(
            (value) => !value.isFinite || value < minimum || value > 120)) {
      throw const FormatException(
          'The outline exceeds the v1 SVG path limits.');
    }
  }

  @override
  void moveTo(double x, double y) {
    invalid |= open;
    open = true;
    _check([x, y]);
    path.moveTo(x, y);
  }

  @override
  void lineTo(double x, double y) {
    _check([x, y]);
    path.lineTo(x, y);
  }

  @override
  void cubicTo(
      double x1, double y1, double x2, double y2, double x3, double y3) {
    _check([x1, y1, x2, y2, x3, y3]);
    path.cubicTo(x1, y1, x2, y2, x3, y3);
  }

  @override
  void close() {
    open = false;
    path.close();
  }
}
