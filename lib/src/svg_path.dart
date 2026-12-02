part of 'definition.dart';

const _argumentCount = {
  'M': 2,
  'L': 2,
  'H': 1,
  'V': 1,
  'C': 6,
  'S': 4,
  'Q': 4,
  'T': 2,
  'A': 7,
};
final _pathToken = RegExp(
  r'([MmLlHhVvCcSsQqTtAaZz])|([+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?)|[\s,]+',
);

/// Reads the v1 SVG subset into a nonzero-fill Flutter path. Open contours are
/// closed implicitly, as they are in the upstream definition renderer.
Path parseAvatarPath(String data,
    {bool centered = false, List<List<Offset>>? polygons}) {
  if (data.length > 6000) {
    throw const FormatException(
        'An avatar path can have at most 6000 characters.');
  }
  final tokens = <Object>[];
  var cursor = 0;
  while (cursor < data.length) {
    final token = _pathToken.matchAsPrefix(data, cursor);
    if (token == null) {
      throw FormatException('Invalid SVG path token.', data, cursor);
    }
    if (token.group(1) case final command?) {
      tokens.add(command);
    } else if (token.group(2) case final digits?) {
      final value = double.parse(digits);
      if (!value.isFinite)
        throw const FormatException('Path numbers must be finite.');
      tokens.add(value);
    }
    cursor = token.end;
  }
  if (tokens.isEmpty) throw const FormatException('The SVG path is empty.');

  final path = Path();
  var command = '';
  var current = Offset.zero;
  var start = Offset.zero;
  Offset? cubicControl, quadraticControl;
  var open = false;
  List<Offset>? polygon;
  var subpaths = 0, segments = 0;

  void countSegment() {
    if (++segments > 400) {
      throw const FormatException(
          'An avatar path can have at most 400 segments.');
    }
  }

  void check(double coordinate) {
    if (!coordinate.isFinite ||
        (!centered && (coordinate < -20 || coordinate > 120))) {
      throw const FormatException(
          'Path coordinate falls outside the supported range.');
    }
  }

  var i = 0;
  while (i < tokens.length) {
    final token = tokens[i];
    if (token is String) {
      command = token;
      i++;
    }
    final upper = command.toUpperCase();
    if (segments == 0 && upper != 'M') {
      throw const FormatException('The SVG path must begin with M.');
    }
    if (upper == 'Z') {
      if (token is! String || !open) {
        throw const FormatException('Z must close an open contour.');
      }
      countSegment();
      path.close();
      current = start;
      cubicControl = quadraticControl = null;
      open = false;
      continue;
    }

    final count = _argumentCount[upper]!;
    final args = <double>[];
    for (var n = 0; n < count; n++) {
      if (i >= tokens.length || tokens[i] is! double) {
        throw FormatException('$command expects $count numeric arguments.');
      }
      args.add(tokens[i++] as double);
    }
    final origin = upper == command ? Offset.zero : current;
    Offset point(int n) {
      final p = origin + Offset(args[n], args[n + 1]);
      check(p.dx);
      check(p.dy);
      return p;
    }

    countSegment();
    Offset? nextCubic, nextQuadratic;
    switch (upper) {
      case 'M':
        if (open) {
          countSegment();
          path.close();
        }
        if (++subpaths > 16) {
          throw const FormatException(
              'An avatar path can have at most 16 contours.');
        }
        current = start = point(0);
        path.moveTo(current.dx, current.dy);
        if (polygons != null) polygons.add(polygon = [current]);
        open = true;
        command = command == 'M' ? 'L' : 'l';
      case 'L':
        current = point(0);
        path.lineTo(current.dx, current.dy);
        polygon?.add(current);
      case 'H':
        final x = origin.dx + args[0];
        check(x);
        current = Offset(x, current.dy);
        path.lineTo(current.dx, current.dy);
        polygon?.add(current);
      case 'V':
        final y = origin.dy + args[0];
        check(y);
        current = Offset(current.dx, y);
        path.lineTo(current.dx, current.dy);
        polygon?.add(current);
      case 'C':
      case 'S':
        final control =
            upper == 'C' ? point(0) : current * 2 - (cubicControl ?? current);
        check(control.dx);
        check(control.dy);
        final i = upper == 'C' ? 2 : 0;
        nextCubic = point(i);
        final previous = current;
        current = point(i + 2);
        if (polygon != null) {
          final curvature = math.max(
              (previous - control * 2 + nextCubic).distance,
              (control - nextCubic * 2 + current).distance);
          final count = math.sqrt(.75 * curvature / .02).ceil().clamp(2, 128);
          for (var k = 1; k <= count; k++) {
            final t = k / count, u = 1 - t;
            polygon.add(previous * (u * u * u) +
                control * (3 * u * u * t) +
                nextCubic * (3 * u * t * t) +
                current * (t * t * t));
          }
        }
        path.cubicTo(control.dx, control.dy, nextCubic.dx, nextCubic.dy,
            current.dx, current.dy);
      case 'Q':
      case 'T':
        final control = upper == 'Q'
            ? point(0)
            : current * 2 - (quadraticControl ?? current);
        check(control.dx);
        check(control.dy);
        nextQuadratic = control;
        final previous = current;
        current = point(upper == 'Q' ? 2 : 0);
        if (polygon != null) {
          final curvature = (previous - control * 2 + current).distance;
          final count = math.sqrt(.25 * curvature / .02).ceil().clamp(2, 128);
          for (var k = 1; k <= count; k++) {
            final t = k / count, u = 1 - t;
            polygon.add(
                previous * (u * u) + control * (2 * u * t) + current * (t * t));
          }
        }
        path.quadraticBezierTo(control.dx, control.dy, current.dx, current.dy);
      case 'A':
        final [rx, ry, rotation, large, sweep, _, _] = args;
        if (rx < 0 || ry < 0) {
          throw const FormatException('Arc radii must be non-negative.');
        }
        if ((large != 0 && large != 1) || (sweep != 0 && sweep != 1)) {
          throw const FormatException(
              'Arc flags must be separate numbers, 0 or 1.');
        }
        check(rx);
        check(ry);
        final end = point(5);
        _appendArc(path, polygon, current, end, rx, ry, rotation, large == 1,
            sweep == 1);
        current = end;
    }
    cubicControl = nextCubic;
    quadraticControl = nextQuadratic;
  }
  if (open) path.close();
  return path;
}

void _appendArc(Path path, List<Offset>? polygon, Offset a, Offset b, double rx,
    double ry, double rotation, bool large, bool sweep) {
  void line() {
    if (a != b) path.lineTo(b.dx, b.dy);
    polygon?.add(b);
  }

  if (rx == 0 || ry == 0 || a == b) {
    line();
    return;
  }
  final phi = (rotation % 360) * math.pi / 180;
  final cos = math.cos(phi), sin = math.sin(phi);
  final delta = (a - b) / 2;
  final x = cos * delta.dx + sin * delta.dy;
  final y = -sin * delta.dx + cos * delta.dy;
  final fit = x * x / (rx * rx) + y * y / (ry * ry);
  if (!fit.isFinite) {
    line();
    return;
  }
  if (fit > 1) {
    final k = math.sqrt(fit);
    rx *= k;
    ry *= k;
  }
  final xTerm = ry * ry * x * x, yTerm = rx * rx * y * y;
  if (xTerm + yTerm == 0) {
    line();
    return;
  }
  final coef = (large == sweep ? -1 : 1) *
      math.sqrt(
          math.max(0, (rx * rx * ry * ry - xTerm - yTerm) / (xTerm + yTerm)));
  final cx = coef * rx * y / ry, cy = -coef * ry * x / rx;
  final center = Offset(cos * cx - sin * cy, sin * cx + cos * cy) + (a + b) / 2;
  final start = Offset((x - cx) / rx, (y - cy) / ry);
  final end = Offset((-x - cx) / rx, (-y - cy) / ry);
  final initial = math.atan2(start.dy, start.dx);
  var travel = math.atan2(start.dx * end.dy - start.dy * end.dx,
      start.dx * end.dx + start.dy * end.dy);
  if (!sweep && travel > 0) travel -= 2 * math.pi;
  if (sweep && travel < 0) travel += 2 * math.pi;

  Offset offsetAt(double t) {
    final x = rx * math.cos(t), y = ry * math.sin(t);
    return Offset(cos * x - sin * y, sin * x + cos * y);
  }

  // Use the same ellipse for the path and the volume. Each arc of at most
  // 90 degrees is an exact rational quadratic.
  final segments = (travel.abs() / (math.pi / 2)).ceil().clamp(1, 4);
  final span = travel / segments;
  final weight = math.cos(span / 2);
  for (var i = 0; i < segments; i++) {
    final control = center + offsetAt(initial + span * (i + .5)) / weight;
    final end =
        i + 1 == segments ? b : center + offsetAt(initial + span * (i + 1));
    path.conicTo(control.dx, control.dy, end.dx, end.dy, weight);
  }

  if (polygon == null) return;
  // The reference volume tessellates elliptical arcs by their sagitta.
  final step = 2 * math.acos(math.max(-1, 1 - .02 / math.max(rx, ry)));
  final count = (travel.abs() / step).ceil().clamp(4, 256);
  for (var i = 1; i <= count; i++) {
    final t = initial + travel * i / count;
    polygon.add(center + offsetAt(t));
  }
}
