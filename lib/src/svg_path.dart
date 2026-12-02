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
Path parseAvatarPath(String data, {bool centered = false}) {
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
        open = true;
        command = command == 'M' ? 'L' : 'l';
      case 'L':
        current = point(0);
        path.lineTo(current.dx, current.dy);
      case 'H':
        final x = origin.dx + args[0];
        check(x);
        current = Offset(x, current.dy);
        path.lineTo(current.dx, current.dy);
      case 'V':
        final y = origin.dy + args[0];
        check(y);
        current = Offset(current.dx, y);
        path.lineTo(current.dx, current.dy);
      case 'C':
      case 'S':
        final control =
            upper == 'C' ? point(0) : current * 2 - (cubicControl ?? current);
        check(control.dx);
        check(control.dy);
        final i = upper == 'C' ? 2 : 0;
        nextCubic = point(i);
        current = point(i + 2);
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
        current = point(upper == 'Q' ? 2 : 0);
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
        if (rx == 0 || ry == 0) {
          path.lineTo(end.dx, end.dy);
        } else if (end != current) {
          path.arcToPoint(end,
              radius: Radius.elliptical(rx, ry),
              rotation: rotation,
              largeArc: large == 1,
              clockwise: sweep == 1);
        }
        current = end;
    }
    cubicControl = nextCubic;
    quadraticControl = nextQuadratic;
  }
  if (open) path.close();
  return path;
}
