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
final _unsupportedPathChar = RegExp(r'[^MmLlHhVvCcSsQqTtAaZz0-9.,eE+\-\s]');
final _emptyPath = RegExp(r'^\s*$');

/// Reads the v1 SVG subset into a nonzero-fill Flutter path. Open contours are
/// closed implicitly, as they are in the upstream definition renderer.
/// When requested, [reversedContours] receives each contour with its original
/// curves and the opposite winding.
Path parseAvatarPath(String data,
    {bool centered = false,
    List<List<Offset>>? polygons,
    StringBuffer? canonical,
    bool preserveCanonicalPrecision = false,
    bool splitContinuations = false,
    bool markSvgSyntax = false,
    bool generated = false,
    ({Offset center, double scale})? canonicalModel,
    List<Path>? reversedContours}) {
  if (_emptyPath.hasMatch(data)) {
    throw const FormatException('path is empty');
  }
  if (!generated && data.length > 6000) {
    throw const FormatException('path longer than 6000 characters');
  }
  final unsupported = _unsupportedPathChar.stringMatch(data);
  if (unsupported != null) {
    throw FormatException('unsupported character ${jsonEncode(unsupported)} '
        '(allowed commands: M L H V C S Q T A Z)');
  }
  final tokens = <Object>[];
  var cursor = 0;
  var inArc = false;
  var arcArgument = 0;
  while (cursor < data.length) {
    if (inArc && (arcArgument == 3 || arcArgument == 4)) {
      final digit = data.codeUnitAt(cursor);
      if (digit == 48 || digit == 49) {
        tokens.add((digit - 48).toDouble());
        cursor++;
        arcArgument++;
        continue;
      }
    }
    final token = _pathToken.matchAsPrefix(data, cursor);
    if (token == null) {
      final near = data.substring(cursor, math.min(cursor + 12, data.length));
      throw FormatException('cannot parse path near ${jsonEncode(near)}');
    }
    if (token.group(1) case final command?) {
      tokens.add(command);
      inArc = markSvgSyntax && command.toUpperCase() == 'A';
      arcArgument = 0;
    } else if (token.group(2) case final digits?) {
      tokens.add(double.parse(digits));
      if (inArc) arcArgument = (arcArgument + 1) % 7;
    }
    cursor = token.end;
  }
  if (tokens.isEmpty) throw const FormatException('path is empty');

  String number(double value) {
    if (!preserveCanonicalPrecision) return _pathNumber(value);
    if (value == 0) return '0';
    final text = value.toString();
    return text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
  }

  String coordinates(Offset point) {
    if (canonicalModel case final model?) {
      point = (point - model.center) * model.scale + const Offset(50, 50);
    }
    return '${number(point.dx)} ${number(point.dy)}';
  }

  final path = Path();
  var command = '';
  var current = Offset.zero;
  var start = Offset.zero;
  Offset? cubicControl, quadraticControl;
  var open = false;
  var continuation = false;
  List<Offset>? polygon;
  var subpaths = 0, segments = 0;
  final reverse = <void Function(Path)>[];

  void recordLine(Offset previous) {
    if (reversedContours != null) {
      reverse.add((path) => path.lineTo(previous.dx, previous.dy));
    }
  }

  void closeContour() {
    path.close();
    if (open || splitContinuations) canonical?.write('Z');
    continuation = false;
    if (reversedContours == null) return;
    final reversed = Path()..moveTo(current.dx, current.dy);
    for (final draw in reverse.reversed) {
      draw(reversed);
    }
    reversedContours.add(reversed..close());
    reverse.clear();
  }

  void countSegment() {
    if (++segments > 400) {
      throw const FormatException('more than 400 segments');
    }
  }

  void check(double coordinate) {
    if (!coordinate.isFinite ||
        (!centered && (coordinate < -20 || coordinate > 120))) {
      throw FormatException(
          'coordinate ${_validationNumber(coordinate)} far outside the 0..100 viewBox');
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
    if (upper == 'Z') {
      if (token is! String) throw const FormatException('numbers after Z');
      if (!open && !(markSvgSyntax && continuation)) {
        if (markSvgSyntax && segments > 0) continue;
        throw const FormatException('Z without an open subpath');
      }
      // As with an implicit final close, allow Z at the segment limit.
      // Count it when checking any following drawing command.
      segments++;
      closeContour();
      current = start;
      cubicControl = quadraticControl = null;
      open = false;
      continue;
    }
    if (segments == 0 && upper != 'M') {
      throw const FormatException('path must start with M');
    }

    final count = _argumentCount[upper]!;
    final args = <double>[];
    for (var n = 0; n < count; n++) {
      if (i >= tokens.length || tokens[i] is! double) {
        throw FormatException('command $command expects $count numbers');
      }
      final value = tokens[i++] as double;
      if (!value.isFinite) throw const FormatException('non-finite number');
      args.add(value);
    }
    final origin = upper == command ? Offset.zero : current;
    Offset point(int n) {
      final p = origin + Offset(args[n], args[n + 1]);
      check(p.dx);
      check(p.dy);
      return p;
    }

    countSegment();
    if (!open && !continuation && upper != 'M') {
      // Explicit commands after Z continue from the previous start point.
      // The reference polygon begins at the first new sampled point.
      path.moveTo(current.dx, current.dy);
      if (splitContinuations) canonical?.write('M${coordinates(current)}');
      if (polygons != null) polygons.add(polygon = []);
      continuation = true;
    }
    Offset? nextCubic, nextQuadratic;
    switch (upper) {
      case 'M':
        if (open) countSegment();
        if (open || continuation) closeContour();
        if (++subpaths > 16) {
          throw const FormatException('more than 16 subpaths');
        }
        current = start = point(0);
        path.moveTo(current.dx, current.dy);
        canonical?.write('M${coordinates(current)}');
        if (polygons != null) polygons.add(polygon = [current]);
        open = true;
        command = command == 'M' ? 'L' : 'l';
      case 'L':
        recordLine(current);
        current = point(0);
        path.lineTo(current.dx, current.dy);
        canonical?.write('L${coordinates(current)}');
        polygon?.add(current);
      case 'H':
        recordLine(current);
        final x = origin.dx + args[0];
        check(x);
        current = Offset(x, current.dy);
        path.lineTo(current.dx, current.dy);
        canonical?.write('L${coordinates(current)}');
        polygon?.add(current);
      case 'V':
        recordLine(current);
        final y = origin.dy + args[0];
        check(y);
        current = Offset(current.dx, y);
        path.lineTo(current.dx, current.dy);
        canonical?.write('L${coordinates(current)}');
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
        if (reversedContours != null) {
          final secondControl = nextCubic;
          reverse.add((path) => path.cubicTo(secondControl.dx, secondControl.dy,
              control.dx, control.dy, previous.dx, previous.dy));
        }
        path.cubicTo(control.dx, control.dy, nextCubic.dx, nextCubic.dy,
            current.dx, current.dy);
        canonical?.write(
            'C${coordinates(control)} ${coordinates(nextCubic)} ${coordinates(current)}');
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
        if (reversedContours != null) {
          reverse.add((path) => path.quadraticBezierTo(
              control.dx, control.dy, previous.dx, previous.dy));
        }
        path.quadraticBezierTo(control.dx, control.dy, current.dx, current.dy);
        canonical?.write('Q${coordinates(control)} ${coordinates(current)}');
      case 'A':
        final [rx, ry, rotation, large, sweep, _, _] = args;
        if (rx < 0 || ry < 0) {
          throw const FormatException('arc radii must be non-negative');
        }
        if ((large != 0 && large != 1) || (sweep != 0 && sweep != 1)) {
          throw const FormatException(
              'arc flags must be 0 or 1, written as separate numbers');
        }
        check(rx);
        check(ry);
        final end = point(5);
        _appendArc(path, polygon, current, end, rx, ry, rotation, large == 1,
            sweep == 1, reversedContours == null ? null : reverse);
        current = end;
        final scale = canonicalModel?.scale ?? 1;
        canonical?.write('A${number(rx * scale)} ${number(ry * scale)} '
            '${number(rotation)} '
            '${large.toInt()} ${sweep.toInt()} ${coordinates(end)}');
    }
    cubicControl = nextCubic;
    quadraticControl = nextQuadratic;
  }
  if (open || continuation) closeContour();
  return path;
}

String _pathNumber(double value) {
  final scaled = value * 100;
  if (!scaled.isFinite) {
    throw const FormatException('Path number cannot be normalized.');
  }
  final rounded = _roundSvgNumber(scaled) / 100;
  if (rounded == 0) return '0';
  if (rounded.abs() >= 1e21) return rounded.toString();
  return rounded.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
}

void _appendArc(
    Path path,
    List<Offset>? polygon,
    Offset a,
    Offset b,
    double rx,
    double ry,
    double rotation,
    bool large,
    bool sweep,
    List<void Function(Path)>? reverse) {
  void line() {
    if (a != b) {
      path.lineTo(b.dx, b.dy);
      reverse?.add((path) => path.lineTo(a.dx, a.dy));
    }
    polygon?.add(b);
  }

  if (rx == 0 || ry == 0 || a == b) {
    line();
    return;
  }
  final radians = rotation * math.pi / 180;
  final phi = radians.isFinite ? radians : (rotation % 360) * math.pi / 180;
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
  final yTerm = rx * rx * y * y, xTerm = ry * ry * x * x;
  final denominator = yTerm + xTerm;
  if (denominator == 0) {
    line();
    return;
  }
  // Preserve the operation order at the near-zero discriminant of an
  // arc whose radii were just expanded to fit its endpoints.
  final coef = (large == sweep ? -1 : 1) *
      math.sqrt(math.max(0, (rx * rx * ry * ry - yTerm - xTerm) / denominator));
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
  var previous = a;
  for (var i = 0; i < segments; i++) {
    final control = center + offsetAt(initial + span * (i + .5)) / weight;
    final end =
        i + 1 == segments ? b : center + offsetAt(initial + span * (i + 1));
    path.conicTo(control.dx, control.dy, end.dx, end.dy, weight);
    final start = previous;
    reverse?.add((path) =>
        path.conicTo(control.dx, control.dy, start.dx, start.dy, weight));
    previous = end;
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
