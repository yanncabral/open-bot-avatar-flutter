import 'dart:math' as math;
import 'dart:ui';

import 'definition.dart' show roundSvgNumber;

double eyeOpening(double width, double height, double blink, double squint) {
  final opening = height * math.max(.09, (1 - blink) * (1 - .4 * squint));
  return math.max(width * .55, opening.isFinite ? opening : height);
}

// Sample all three outlines from the top, clockwise, so their contours
// interpolate even when the aspect ratios are very different.
Path eyeShape(double w, double h, double open, double arc, double slit,
    {StringBuffer? svg,
    Offset svgOrigin = Offset.zero,
    Offset? roundedOrigin,
    String Function(double)? svgCoordinate}) {
  String coordinates(Offset point) {
    final p = point + svgOrigin;
    return svgCoordinate == null
        ? '${p.dx} ${p.dy}'
        : '${svgCoordinate(p.dx)} ${svgCoordinate(p.dy)}';
  }

  if (arc == 0 && slit == 0) {
    final box = Rect.fromCenter(
        center: Offset(0, (h - open) * .18), width: w, height: open);
    final rect =
        RRect.fromRectAndRadius(box, Radius.circular(math.min(w, open) / 2));
    svg?.write(roundedRectSvgPath(rect.shift(svgOrigin)));
    return Path()..addRRect(rect);
  }

  // Match the precision of the reference path in its own coordinates.
  Offset roundedPoint(Offset point) {
    final origin = roundedOrigin;
    if (origin == null) return point;
    final absolute = point + origin;
    return Offset(
            eyePathCoordinate(absolute.dx), eyePathCoordinate(absolute.dy)) -
        origin;
  }

  final outline = eyeContour(w, h, open, arc, slit);
  final start = (outline.last + outline.first) / 2;
  final first = roundedPoint(start);
  final result = Path()..moveTo(first.dx, first.dy);
  svg?.write('M${coordinates(start)}');
  for (var i = 0; i < outline.length; i++) {
    final p = outline[i];
    final mid = (p + outline[(i + 1) % outline.length]) / 2;
    final control = roundedPoint(p);
    final end = roundedPoint(mid);
    result.quadraticBezierTo(control.dx, control.dy, end.dx, end.dy);
    svg?.write('Q${coordinates(p)} ${coordinates(mid)}');
  }
  svg?.write('Z');
  return result..close();
}

// Match the reference SVG coordinate precision and rounding.
double eyePathCoordinate(double value) => roundSvgNumber(value * 100) / 100;

/// The Scene pill starts as a rounded CSS box and scales with the eyelids.
RRect sceneEyePill(
    Offset center, double width, double height, double open, Offset gaze) {
  final left = eyePathCoordinate(center.dx - width / 2);
  final top = eyePathCoordinate(center.dy - height / 2);
  final w = eyePathCoordinate(width);
  final h = eyePathCoordinate(height);
  final scale = roundSvgNumber(10000 * open / height) / 10000;
  final shift = eyePathCoordinate((height - open) * .18);
  final radius = math.min(w, h) / 2;
  return RRect.fromRectAndRadius(
      Rect.fromCenter(
          center: Offset(left + w / 2, top + h / 2 + shift) + gaze,
          width: w,
          height: h * scale),
      Radius.elliptical(radius, radius * scale));
}

/// Writes the four corner arcs using the same scaled radii as Canvas.
String roundedRectSvgPath(RRect rect) {
  final r = rect.scaleRadii();
  final l = r.left, t = r.top, b = r.bottom, right = r.right;
  return 'M${l + r.tlRadiusX} $t'
      'L${right - r.trRadiusX} $t'
      'A${r.trRadiusX} ${r.trRadiusY} 0 0 1 $right ${t + r.trRadiusY}'
      'L$right ${b - r.brRadiusY}'
      'A${r.brRadiusX} ${r.brRadiusY} 0 0 1 ${right - r.brRadiusX} $b'
      'L${l + r.blRadiusX} $b'
      'A${r.blRadiusX} ${r.blRadiusY} 0 0 1 $l ${b - r.blRadiusY}'
      'L$l ${t + r.tlRadiusY}'
      'A${r.tlRadiusX} ${r.tlRadiusY} 0 0 1 ${l + r.tlRadiusX} ${t}Z';
}

/// Reference eye contour sampled at equal distances in model space.
List<Offset> eyeContour(
    double w, double h, double open, double arc, double slit) {
  List<Offset> sweep(
          Offset center, double r, double start, double angle, int count) =>
      [
        for (var i = 0; i <= count; i++)
          center + Offset.fromDirection(start + angle * i / count, r),
      ];
  List<Offset> capsule(double width, double height, double y) {
    final r = math.min(width, height) / 2;
    final x = width / 2 - r;
    final dy = height / 2 - r;
    const q = math.pi / 2;
    return [
      Offset(0, y - height / 2),
      ...sweep(Offset(x, y - dy), r, -q, q, 6),
      ...sweep(Offset(x, y + dy), r, 0, q, 6),
      ...sweep(Offset(-x, y + dy), r, q, q, 6),
      ...sweep(Offset(-x, y - dy), r, 2 * q, q, 6),
    ];
  }

  final outline = List<Offset>.filled(40, Offset.zero);
  void mix(double weight, List<Offset> points) {
    final lengths = <double>[0];
    for (var i = 0; i < points.length; i++) {
      lengths.add(lengths.last +
          (points[(i + 1) % points.length] - points[i]).distance);
    }
    var segment = 0;
    for (var i = 0; i < outline.length; i++) {
      final distance = lengths.last * i / outline.length;
      while (segment < points.length - 1 && lengths[segment + 1] < distance) {
        segment++;
      }
      final length = lengths[segment + 1] - lengths[segment];
      final t = length > 0 ? (distance - lengths[segment]) / length : 0.0;
      final start = points[segment];
      final end = points[(segment + 1) % points.length];
      outline[i] += (start + (end - start) * t) * weight;
    }
  }

  if (arc + slit < 1) mix(1 - arc - slit, capsule(w, open, (h - open) * .18));
  if (slit > 0) {
    mix(slit, [
      for (final p in capsule(w * 1.9, w * .5 * (open / h).clamp(.3, 1.0), 0))
        Offset(p.dx * math.cos(.2) - p.dy * math.sin(.2),
            p.dx * math.sin(.2) + p.dy * math.cos(.2)),
    ]);
  }
  if (arc > 0) {
    mix(
        arc,
        _arcOutline(-w * .72, w * .72, h * .1, -h * .42, w * .3,
            sideSteps: 16, capSteps: 8));
  }
  return outline;
}

List<Offset> _arcOutline(
    double leftX, double rightX, double base, double peak, double radius,
    {required int sideSteps, required int capSteps}) {
  final width = rightX - leftX;
  ({Offset point, Offset normal}) at(double t) {
    final m = 1 - t;
    final normal = Offset(2 * (2 * t - 1) * (base - peak), -width);
    return (
      point:
          Offset(leftX + width * t, (m * m + t * t) * base + 2 * m * t * peak),
      normal: normal / normal.distance,
    );
  }

  Offset edge(double t, double side) {
    final p = at(t);
    return p.point + p.normal * (radius * side);
  }

  Iterable<Offset> cap(double t, double turn) sync* {
    final p = at(t);
    for (var i = 0; i <= capSteps; i++) {
      yield p.point +
          Offset.fromDirection(
              p.normal.direction + turn + math.pi * i / capSteps, radius);
    }
  }

  return [
    for (var i = 0; i <= sideSteps ~/ 2; i++) edge(.5 + i / sideSteps, 1),
    ...cap(1, 0),
    for (var i = 0; i <= sideSteps ~/ 2; i++) edge(1 - 2 * i / sideSteps, -1),
    ...cap(0, math.pi),
    for (var i = 0; i <= sideSteps ~/ 2; i++) edge(i / sideSteps, 1),
  ];
}

/// Filled approximation of the round-capped stroke for material socket tiles.
Path happySocketOutline(Offset center, double width, double height) {
  final half = width * .72;
  return Path()
    ..addPolygon(
        _arcOutline(
            eyePathCoordinate(center.dx - half),
            eyePathCoordinate(center.dx + half),
            eyePathCoordinate(center.dy + height * .1),
            eyePathCoordinate(center.dy - height * .42),
            width * .3,
            sideSteps: 64,
            capSteps: 24),
        true);
}
