import 'dart:math' as math;
import 'dart:ui';

import 'motion.dart';

typedef RibbonPiece = ({
  List<Offset> points,
  bool front,
  int lane,
  double from,
  double to,
  Offset start,
  Offset end,
});

double _mix(double a, double b, double t) => a + (b - a) * t;

class RibbonRim {
  RibbonRim(this._contours, this.bounds, this.seed) {
    rolls = [
      for (var i = 0; i < 3; i++)
        .157 + i * math.pi / 3 + (noise(seed, 450 + i) - .5) * .24,
    ];
    work = _radius(_contours, rolls.take(1), _workLean, _workScale) + 2;
    cage = _radius(_contours, rolls, _cageLean, _cageScale) + 2;
  }

  static const _workLean = [2.4, 4.5, 6.6], _workScale = [.98, 1.0];
  static const _cageLean = [-1.7, 0.0, 1.7], _cageScale = [.99, 1.055];
  final List<List<Offset>> _contours;

  /// The largest ring plus its lane spacing and brush width over poses.
  late final double maxReach = _maxReach();

  double _maxReach() {
    final angles = [for (var i = 0; i < 180; i++) i * math.pi / 180];
    final rim = math.max(
          _radius(_contours, angles, _workLean, _workScale),
          _radius(_contours, angles, _cageLean, _cageScale),
        ) *
        1.02;
    const unit = 80 / 228.541;
    const lanesAndWidening = (38 + 2.5 * 4) * unit;
    const brush = 10.5 * 1.7 * 1.98 * unit / 2;
    return rim + 2 + lanesAndWidening + brush;
  }

  final Rect bounds;
  final int seed;
  late final List<double> rolls;
  late final double work, cage;

  double _radius(List<List<Offset>> contours, Iterable<double> angles,
      List<double> lean, List<double> scales) {
    final base = Offset(bounds.center.dx, bounds.bottom);
    final center = bounds.center;
    final directions = angles.map(Offset.fromDirection).toList();
    var maxReach = 0.0;
    for (final degrees in lean) {
      final turn = degrees * math.pi / 180;
      Offset rotate(Offset p) {
        final d = p - base;
        return base +
            Offset(math.cos(turn) * d.dx - math.sin(turn) * d.dy,
                math.sin(turn) * d.dx + math.cos(turn) * d.dy);
      }

      for (final scale in scales) {
        Offset adjust(Offset p) {
          final d = rotate(p) - center;
          return Offset(d.dx * 1.01, d.dy * scale);
        }

        for (final contour in contours) {
          if (contour.length < 3) continue;
          var a = adjust(contour.last);
          for (final point in contour) {
            final b = adjust(point);
            final delta = b - a;
            for (final u in directions) {
              final den = _cross(u, delta);
              if (den.abs() < 1e-12) continue;
              final s = _cross(a, u) / den;
              if (s >= 0 && s <= 1) {
                maxReach = math.max(maxReach, (_cross(a, delta) / den).abs());
              }
            }
            a = b;
          }
        }
      }
    }
    return maxReach;
  }

  static double _cross(Offset a, Offset b) => a.dx * b.dy - a.dy * b.dx;

  List<RibbonPiece> pieces(AvatarPose pose) {
    final strength = unit(pose.ribbons);
    if (strength <= .01 || !pose.sweep.isFinite) return const [];
    final celebration = pose.cage >= .5;
    final dir = pose.sweep < 0 ? -1 : 1;
    final sweep = pose.sweep.abs();
    final since = sweep / (celebration ? 15 : 6.3);
    final radius = celebration ? cage : work;
    final center = Offset(
        bounds.center.dx,
        bounds.bottom +
            pose.sy * (bounds.center.dy - bounds.bottom) +
            pose.lift);
    final lanes = celebration ? 3 : _mix(3, 5, noise(seed, 47)).round();
    const designUnit = 80 / 228.541;
    final result = <RibbonPiece>[];
    for (var i = 0; i < (celebration ? 3 : 1); i++) {
      final roll = rolls[i];
      final tilt = .386 + (noise(seed, 460 + i) - .5) * .08;
      final flat = math.sin(tilt);
      final depth = math.cos(tilt);
      for (var l = 0; l < lanes; l++) {
        final lane = i * 3 + l;
        double n(int slot) => noise(seed, 500 + lane * 11 + slot);
        final order = celebration ? l * 3 + i : l;
        final release = order * _mix(.055, .105, n(7));
        final life = since - release;
        if (life <= 0) continue;
        final before = sweep * release / since;
        final travel = (sweep - before) * _mix(.74, .94, n(3)) +
            _mix(.5, 1.1, n(4)) * life;
        final head = dir * (before + travel - .18 * n(5));
        final retract = 1 - unit(strength * 1.25);
        final length =
            math.min(_mix(2.2, 3.4, n(6)), travel) * (1 - smooth(retract));
        if (length <= .02) continue;
        final r =
            radius + designUnit * (l * 38 / (lanes - 1) + 2.5 * n(2) * life);
        final size = celebration || lanes > 4
            ? _mix(5.6, 7.4, n(8))
            : lanes == 4
                ? _mix(6.6, 8.6, n(8))
                : _mix(8, 10.5, n(8));
        final nearHead = unit(math.cos(head) * depth);
        final fullWidth = size *
            1.7 *
            1.98 *
            designUnit *
            _mix(.72, 1, nearHead) *
            smooth(life / .34) *
            (1 - .72 * retract * retract);
        result.addAll(_pieces(
            center, lane, head, dir * length, r, roll, flat, fullWidth));
      }
    }
    return result;
  }
}

Iterable<RibbonPiece> _pieces(Offset center, int lane, double head, double arc,
    double radius, double roll, double flat, double width) sync* {
  final tail = head - arc;
  final lo = math.min(head, tail);
  final hi = math.max(head, tail);
  final samples = [for (var i = 0; i <= 24; i++) i / 24];
  final sliver = .02 / arc.abs();
  for (var side = ((lo - math.pi / 2) / math.pi).ceil();
      math.pi / 2 + side * math.pi < hi;
      side++) {
    final u = (math.pi / 2 + side * math.pi - tail) / arc;
    for (final t in [u - sliver, u, u + sliver]) {
      if (t > 0 && t < 1) samples.add(t);
    }
  }
  samples.sort();
  final mids = <Offset>[];
  final norms = <Offset>[];
  final bends = <double>[];
  final fronts = <bool>[];
  final cosRoll = math.cos(roll), sinRoll = math.sin(roll);
  Offset rotate(Offset p) =>
      Offset(cosRoll * p.dx - sinRoll * p.dy, sinRoll * p.dx + cosRoll * p.dy);
  for (final t in samples) {
    final angle = tail + arc * t;
    final sn = math.sin(angle), c = math.cos(angle);
    final normal = Offset(sn * flat, -c);
    mids.add(center + rotate(Offset(sn, -c * flat)) * radius);
    norms.add(rotate(normal / normal.distance));
    bends.add(radius * math.pow(c * c + flat * flat * sn * sn, 1.5) / flat);
    fronts.add(math.cos(angle + arc.sign * 1e-6) > 0);
  }
  var screenLength = 0.0;
  final last = samples.length - 1;
  for (var i = 1; i <= last; i++) {
    screenLength += (mids[i] - mids[i - 1]).distance;
  }
  final full = math.min(width, .34 * screenLength);
  final halves = [
    for (var i = 0; i <= last; i++)
      math.min(_mix(.5, 1, samples[i]) * full / 2, .9 * bends[i]),
  ];
  Offset edge(int index, int sign) =>
      mids[index] + norms[index] * (halves[index] * sign);
  Iterable<Offset> cap(int index, bool ahead) sync* {
    final v =
        ahead ? mids[index] - mids[index - 1] : mids[index + 1] - mids[index];
    final tangent = v.distance > 0 ? v / v.distance : Offset.zero;
    final sign = ahead ? 1 : -1;
    for (var i = 1; i < 7; i++) {
      final angle = math.pi * i / 7;
      yield mids[index] +
          (norms[index] * math.cos(angle) + tangent * math.sin(angle)) *
              (sign * halves[index]);
    }
  }

  var from = 0;
  for (var to = 1; to <= last; to++) {
    final turns = to < last && fronts[to] != fronts[from];
    if (to < last && !turns && to - from < 6) continue;
    final front = fronts[from];
    final end = to < last && (!turns || !front) ? to + 1 : to;
    final start = from > 0 && !front && fronts[from - 1] ? from - 1 : from;
    yield (
      points: [
        for (var i = start; i <= end; i++) edge(i, 1),
        if (end == last) ...cap(last, true),
        for (var i = end; i >= start; i--) edge(i, -1),
        if (start == 0) ...cap(0, false),
      ],
      front: front,
      lane: lane,
      from: samples[from],
      to: samples[to],
      start: mids[from],
      end: mids[to]
    );
    from = to;
  }
}

List<List<Color>> ribbonPalette(Color color, int seed) {
  final (light, saturation, hue) = _toOklch(color);
  final neutral = saturation < .04;
  final base = neutral ? (130 + noise(seed, 500) * 310) % 360 : hue;
  final chroma = neutral ? .025 : math.max(.17, saturation);
  final origin = light.clamp(.36, .9);
  final steps = <int>[];
  for (var k = 1; steps.length < 5 && k < 10; k++) {
    for (final sign in [1, -1]) {
      final v = origin + k * sign * .09;
      if (steps.length < 5 && v >= .36 - 1e-9 && v <= .9 + 1e-9)
        steps.add(k * sign);
    }
  }
  while (steps.length < 5) {
    steps.add(steps.lastOrNull ?? 1);
  }
  double turn(double from, double to, double by) {
    final distance = (to - from + 540) % 360 - 180;
    return (from + distance.sign * math.min(distance.abs(), by)) % 360;
  }

  List<Color> run(int index) {
    final step = steps[index];
    final target = step > 0 ? 100.0 : 280.0;
    final start = turn(base, target, 14.0 * step.abs());
    return [
      for (var i = 0; i < 5; i++)
        _fromOklch(
            (origin + step * .09 + step.sign * .13 * i / 4).clamp(.26, .9),
            chroma,
            turn(start, target, 25.0 * i / 4),
            color.a),
    ];
  }

  return [
    for (final indices in [
      [0, 1, 2],
      [2, 0, 3],
      [1, 2, 0]
    ])
      for (final index in indices..sort((a, b) => steps[b].compareTo(steps[a])))
        run(index),
  ];
}

(double, double, double) _toOklch(Color c) {
  double linear(double v) =>
      v <= .04045 ? v / 12.92 : math.pow((v + .055) / 1.055, 2.4).toDouble();
  double root(double v) => math.pow(v, 1 / 3).toDouble();
  var r = linear(c.r), g = linear(c.g), b = linear(c.b);
  // Palette inputs are sRGB. Convert linear P3 explicitly so the palette
  // is consistent on Flutter engines that only retag Color.withValues.
  if (c.colorSpace == ColorSpace.displayP3) {
    (r, g, b) = (
      1.2249401 * r - .2249402 * g,
      -.0420569 * r + 1.0420571 * g,
      -.0196376 * r - .0786507 * g + 1.0982884 * b,
    );
  }
  r = r.clamp(0.0, 1.0);
  g = g.clamp(0.0, 1.0);
  b = b.clamp(0.0, 1.0);
  final l = root(.4122214708 * r + .5363325363 * g + .0514459929 * b);
  final m = root(.2119034982 * r + .6806995451 * g + .1073969566 * b);
  final s = root(.0883024619 * r + .2817188376 * g + .6299787005 * b);
  final a = 1.9779984951 * l - 2.428592205 * m + .4505937099 * s;
  final v = .0259040371 * l + .7827717662 * m - .808675766 * s;
  return (
    .2104542553 * l + .793617785 * m - .0040720468 * s,
    math.sqrt(a * a + v * v),
    (math.atan2(v, a) * 180 / math.pi) % 360
  );
}

Color _fromOklch(double light, double chroma, double hue, double alpha) {
  List<double> linear(double k) {
    double cube(double v) => v * v * v;
    final a = k * math.cos(hue * math.pi / 180);
    final b = k * math.sin(hue * math.pi / 180);
    final l = cube(light + .3963377774 * a + .2158037573 * b);
    final m = cube(light - .1055613458 * a - .0638541728 * b);
    final s = cube(light - .0894841775 * a - 1.291485548 * b);
    return [
      4.0767416621 * l - 3.3077115913 * m + .2309699292 * s,
      -1.2684380046 * l + 2.6097574011 * m - .3413193965 * s,
      -.0041960863 * l - .7034186147 * m + 1.707614701 * s
    ];
  }

  bool fits(List<double> rgb) => rgb.every((v) => v >= -1e-4 && v <= 1.0001);
  var rgb = linear(chroma);
  if (!fits(rgb)) {
    var low = 0.0, high = chroma;
    for (var i = 0; i < 20; i++) {
      final test = (low + high) / 2;
      if (fits(linear(test))) {
        low = test;
      } else {
        high = test;
      }
    }
    rgb = linear(low);
  }
  // Gamut fitting permits a small overshoot. Keep it through interpolation,
  // as the reference clamps and rounds only the final gradient stops.
  double encode(double v) =>
      v <= .0031308 ? 12.92 * v : 1.055 * math.pow(v, 1 / 2.4) - .055;
  return Color.from(
      alpha: alpha,
      red: encode(rgb[0]),
      green: encode(rgb[1]),
      blue: encode(rgb[2]));
}
