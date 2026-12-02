import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';

import 'definition.dart';
import 'surface_renderer.dart';
import 'motion.dart';
import 'volume.dart';

/// Surface finish for the silhouette and state marks.
enum AvatarMaterial { flat, fluffy, glass }

class AvatarGeometry {
  AvatarGeometry(AvatarDefinition definition)
      : path = parseAvatarPath(definition.path),
        eyes = definition.eyes,
        seed = avatarSeed(definition.id) {
    bounds = path.getBounds();
    eyeScale = eyes.scale * 1.45;
    while (eyeScale > eyes.scale && !_fits(eyeScale, Offset.zero, 3)) {
      eyeScale = math.max(eyes.scale, eyeScale - .025);
    }
  }

  final Path path;
  final AvatarEyes eyes;
  final int seed;
  late final Rect bounds;
  late final double eyeScale;
  double? _depth;
  AvatarVolume? _volume;

  AvatarVolume volume(double depth) {
    if (_depth != depth) {
      _volume = AvatarVolume(path, eyes, depth);
      _depth = depth;
    }
    return _volume!;
  }

  bool _fits(double scale, Offset gaze, double margin) {
    for (final side in [-1, 1]) {
      final center = Offset(eyes.x + side * eyes.spacing / 2, eyes.y) + gaze;
      for (var i = 0; i < 16; i++) {
        final a = tau * i / 16;
        final sample = Offset((2.9 * scale + margin) * math.cos(a),
            (5.5 * scale + margin) * math.sin(a));
        if (!path.contains(center + sample)) return false;
      }
    }
    return true;
  }

  Offset fitGaze(Offset gaze) {
    for (final strength in [1.0, .75, .5, .25]) {
      if (_fits(eyeScale, gaze * strength, 2)) return gaze * strength;
    }
    return Offset.zero;
  }
}

class AvatarFrame {
  const AvatarFrame(this.pose, this.time, this.still);
  final AvatarPose pose;
  final double time;
  final bool still;
}

class AvatarPainter extends CustomPainter {
  AvatarPainter(
      {required this.geometry,
      required this.frame,
      required this.color,
      required this.eyeColor,
      required this.depth,
      required this.material,
      this.surface,
      this.devicePixelRatio = 1})
      : super(repaint: frame);

  final AvatarGeometry geometry;
  final ValueListenable<AvatarFrame> frame;
  final Color color, eyeColor;
  final double depth;
  final AvatarMaterial material;
  final SurfaceRenderer? surface;
  final double devicePixelRatio;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    if (side <= 0) return;
    final current = frame.value;
    final pose = current.pose;
    final volume = geometry.volume(depth);
    final pixelSize = 100 / (side * devicePixelRatio);
    final bounds = volume.bounds;
    final project = _Projection(pose, bounds.center);
    final scale = 1 - smooth((pose.dots + pose.bang) / .55);
    final bodyScale = math.max(pose.dots, pose.bang) > .45
        ? scale
        : math.max(scale, 1 - smooth(.45 / .55));
    canvas.save();
    canvas.translate((size.width - side) / 2, (size.height - side) / 2);
    canvas.scale(side / 100);
    canvas.translate(0, pose.lift);
    _about(canvas, Offset(bounds.center.dx, bounds.bottom), () {
      canvas.rotate(pose.roll * math.pi / 180);
      canvas.scale(pose.sx, pose.sy);
    });
    _ribbons(canvas, project, pose, front: false);
    if (bodyScale > .001) {
      canvas.save();
      _about(canvas, bounds.center, () => canvas.scale(bodyScale));
      final renderedSurface = surface;
      if (renderedSurface != null) {
        renderedSurface.body(canvas,
            eyes: _eyeShapes(pose).toList(),
            eyeScale: geometry.eyeScale,
            color: color,
            ink: eyeColor,
            pixelSize: pixelSize / bodyScale,
            cy: project.cy,
            sy: project.sy,
            cp: project.cp,
            sp: project.sp);
      } else {
        _flatVolume(canvas, project, volume, pose);
      }
      canvas.restore();
    }
    _ribbons(canvas, project, pose, front: true);
    canvas.restore();
    canvas.save();
    canvas.translate((size.width - side) / 2, (size.height - side) / 2);
    canvas.scale(side / 100);
    _marks(canvas, current, pixelSize);
    canvas.restore();
  }

  void _flatVolume(Canvas canvas, _Projection project, AvatarVolume volume,
      AvatarPose pose) {
    final side = project.cy.abs() < project.sy.abs() &&
        volume.horizontalSlices.isNotEmpty;
    final slices = side ? volume.horizontalSlices : volume.depthSlices;
    final order = side ? -project.sy * project.cp : project.cy * project.cp;
    final objects = <({double depth, Path path, Float64List matrix, bool eye})>[
      for (final slice in slices)
        (
          depth: slice.at * order,
          path: slice.outline,
          matrix:
              side ? project.sideMatrix(slice.at) : project.matrix(slice.at),
          eye: false
        ),
    ];
    final shapes = _eyeShapes(pose).toList();
    for (var i = 0; i < shapes.length; i++) {
      final plane = volume.eyePlanes[i];
      if (project.cy * project.cp - project.normalDepth(plane.slope) <= 1e-6)
        continue;
      final shape = shapes[i];
      final box = shape.getBounds();
      final x = order < 0 ? box.left : box.right;
      final z = plane.height +
          plane.slope.dx * (box.center.dx - plane.center.dx) +
          plane.slope.dy * (box.center.dy - plane.center.dy);
      final front = side
          ? x * order
          : order * z +
              order.abs() *
                  (plane.slope.dx.abs() * box.width +
                      plane.slope.dy.abs() * box.height) /
                  2;
      objects.add((
        depth: front + 1e-6,
        path: shape,
        matrix: project.eyeMatrix(plane),
        eye: true
      ));
    }
    objects.sort((a, b) => a.depth.compareTo(b.depth));
    final colorAlpha = color.a;
    final bodyPaint = Paint()..color = color.withValues(alpha: 1);
    final eyePaint = Paint()..color = eyeColor;
    // Composite the body once when the host supplies a translucent tint.
    var groupOpen = false;
    for (final object in objects) {
      if (object.eye && groupOpen) {
        canvas.restore();
        groupOpen = false;
      }
      if (!object.eye && !groupOpen && colorAlpha < 1) {
        canvas.saveLayer(
            null,
            Paint()
              ..color =
                  Color.from(alpha: colorAlpha, red: 1, green: 1, blue: 1));
        groupOpen = true;
      }
      canvas.save();
      canvas.transform(object.matrix);
      canvas.drawPath(object.path, object.eye ? eyePaint : bodyPaint);
      canvas.restore();
    }
    if (groupOpen) canvas.restore();
  }

  Iterable<Path> _eyeShapes(AvatarPose pose) sync* {
    final scale = geometry.eyeScale;
    final eyes = geometry.eyes;
    final gaze = geometry
        .fitGaze(Offset(pose.gaze.dx * 1.5, pose.gaze.dy * 1.1) * scale);
    for (final side in [-1, 1]) {
      final center = Offset(eyes.x + side * eyes.spacing / 2, eyes.y) + gaze;
      final squint = side < 0 ? pose.squintLeft : pose.squintRight;
      final width = 4 * scale;
      final height = 11 * scale;
      final open = math.max(
          width * .55,
          height *
              math.max(.09, (1 - unit(pose.blink)) * (1 - unit(squint) * .4)));
      final arc = unit(pose.arc);
      final slit = unit(pose.slit).clamp(0.0, 1 - arc);
      final shape = _eyeShape(width, height, open, arc, slit).shift(center);
      yield shape;
    }
  }

  void _marks(Canvas canvas, AvatarFrame current, double pixelSize) {
    final bounds = geometry.bounds;
    final u = bounds.shortestSide.clamp(34.0, 78.0);
    final t = current.still ? 0.0 : current.time + noise(geometry.seed, 9) * 10;
    void draw(double weight, void Function(double growth) parts) {
      final growth = smooth((weight - .45) / .55);
      if (growth <= 0) return;
      canvas.save();
      canvas.translate(bounds.center.dx, bounds.center.dy);
      canvas.scale(growth);
      parts(growth);
      canvas.restore();
    }

    void shape(Offset center, double w, double h, double growth) {
      final rect = Rect.fromCenter(center: center, width: w, height: h);
      final renderedSurface = surface;
      if (renderedSurface != null) {
        renderedSurface.capsule(canvas, rect, color, pixelSize / growth);
        return;
      }
      canvas.drawRRect(RRect.fromRectAndRadius(rect, Radius.circular(w / 2)),
          Paint()..color = color);
    }

    draw(current.pose.dots, (growth) {
      for (var i = 0; i < 3; i++) {
        final phase = ((t - i * .17) % 1.25) / 1.25;
        final hop =
            current.still || phase >= .4 ? 0.0 : math.sin(math.pi * phase / .4);
        final width = .2 * u * (1 + .12 * hop);
        shape(Offset((i - 1) * .31 * u, -.16 * u * hop), width, width, growth);
      }
    });
    draw(current.pose.bang, (growth) {
      final alarm = current.still ? 1.0 : unit((t % 2.6) / (2.6 * .3));
      final lift = -.09 * u * math.sin(math.pi * alarm);
      canvas.rotate(.2 * math.sin(3 * tau * alarm) * (1 - alarm));
      shape(Offset(0, -.165 * u + lift), .21 * u, .5 * u, growth);
      shape(Offset(0, .3 * u + lift * .45), .23 * u, .23 * u, growth);
    });
  }

  void _ribbons(Canvas canvas, _Projection project, AvatarPose pose,
      {required bool front}) {
    final strength = unit(pose.ribbons);
    if (strength <= 0) return;
    final bounds = geometry.bounds;
    final radius = math.min(48.0, bounds.longestSide * .61);
    final center = bounds.center;
    for (var band = 0; band < 3; band++) {
      final tilt = (band - 1) * (.19 + .64 * pose.cage);
      final sweep = pose.sweep * (1 - band * .13) + band * 1.7;
      final span = (.9 + pose.cage * 1.2) * smooth(strength);
      Offset? previous;
      for (var i = 0; i <= 32; i++) {
        final f = i / 32;
        final angle = sweep - f * span;
        final x = math.cos(angle) * radius;
        final y = Offset(x * math.cos(tilt), x * math.sin(tilt)) + center;
        final z = math.sin(angle) * radius * .74;
        final point = project.point(y, z);
        final visible = (project.distance(y, z) >= 0) == front;
        if (previous != null && visible) {
          final taper = math.sin(math.pi * f);
          canvas.drawLine(
              previous,
              point,
              Paint()
                ..color = _tone(color, 1.25 + band * .13)
                    .withValues(alpha: color.a * strength * (.62 + .35 * taper))
                ..strokeWidth = (.4 + 2.65 * taper) * strength
                ..strokeCap = StrokeCap.round);
        }
        previous = visible ? point : null;
      }
    }
  }

  @override
  bool shouldRepaint(AvatarPainter oldDelegate) =>
      oldDelegate.geometry != geometry ||
      oldDelegate.frame != frame ||
      oldDelegate.color != color ||
      oldDelegate.eyeColor != eyeColor ||
      oldDelegate.depth != depth ||
      oldDelegate.material != material ||
      oldDelegate.surface != surface ||
      oldDelegate.devicePixelRatio != devicePixelRatio;
}

void _about(Canvas canvas, Offset center, void Function() transform) {
  canvas.translate(center.dx, center.dy);
  transform();
  canvas.translate(-center.dx, -center.dy);
}

Color _tone(Color color, double value) {
  double channel(double c) =>
      value <= 1 ? c * value : c + (1 - c) * (value - 1);
  return color.withValues(
      red: unit(channel(color.r)),
      green: unit(channel(color.g)),
      blue: unit(channel(color.b)));
}

class _Projection {
  _Projection(AvatarPose pose, this.center)
      : cy = math.cos(pose.yaw),
        sy = math.sin(pose.yaw),
        cp = math.cos(pose.pitch),
        sp = math.sin(pose.pitch);
  final Offset center;
  final double cy, sy, cp, sp;

  bool get front => cy * cp > 0;
  Offset point(Offset p, double z) => Offset(
      center.dx + cy * (p.dx - center.dx) + sy * z,
      center.dy +
          sy * sp * (p.dx - center.dx) +
          cp * (p.dy - center.dy) -
          cy * sp * z);
  double distance(Offset p, double z) =>
      sp * (p.dy - center.dy) + cp * (z * cy - sy * (p.dx - center.dx));
  double normalDepth(Offset normal) => normal.dy * sp - normal.dx * sy * cp;

  Float64List sideMatrix(double x) {
    final origin = point(Offset(x, 0), 0);
    return Float64List.fromList([
      -sy,
      cy * sp,
      0,
      0,
      0,
      cp,
      0,
      0,
      0,
      0,
      1,
      0,
      origin.dx,
      origin.dy,
      0,
      1
    ]);
  }

  Float64List eyeMatrix(EyePlane plane) {
    final slope = plane.slope;
    final planar = matrix(
        plane.height - plane.center.dx * slope.dx - plane.center.dy * slope.dy);
    planar[0] += sy * slope.dx;
    planar[1] -= cy * sp * slope.dx;
    planar[4] += sy * slope.dy;
    planar[5] -= cy * sp * slope.dy;
    return planar;
  }

  Float64List matrix(double z) {
    final origin = point(Offset.zero, z);
    return Float64List.fromList([
      cy,
      sy * sp,
      0,
      0,
      0,
      cp,
      0,
      0,
      0,
      0,
      1,
      0,
      origin.dx,
      origin.dy,
      0,
      1
    ]);
  }
}

// Sample all three outlines from the top, clockwise, so their contours
// interpolate even when the aspect ratios are very different.
Path _eyeShape(double w, double h, double open, double arc, double slit) {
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

  final outline = List<Offset>.filled(36, Offset.zero);
  void mix(double weight, List<Offset> points) {
    final path = Path()..addPolygon(points, true);
    final metric = path.computeMetrics().single;
    for (var i = 0; i < outline.length; i++) {
      outline[i] += metric
              .getTangentForOffset(metric.length * i / outline.length)!
              .position *
          weight;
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
    final half = w * .72;
    final base = h * .1;
    final peak = -h * .42;
    final r = w * .3;
    ({Offset point, Offset normal}) at(double t) {
      final m = 1 - t;
      final normal = Offset(2 * (2 * t - 1) * (base - peak), -2 * half);
      return (
        point: Offset(
            half * (2 * t - 1), (m * m + t * t) * base + 2 * m * t * peak),
        normal: normal / normal.distance
      );
    }

    Offset edge(double t, double side) {
      final p = at(t);
      return p.point + p.normal * (r * side);
    }

    final left = at(0);
    final right = at(1);
    mix(arc, [
      for (var i = 0; i <= 8; i++) edge(.5 + i / 16, 1),
      ...sweep(right.point, r, right.normal.direction, math.pi, 8),
      for (var i = 0; i <= 8; i++) edge(1 - i / 8, -1),
      ...sweep(left.point, r, left.normal.direction + math.pi, math.pi, 8),
      for (var i = 0; i <= 8; i++) edge(i / 16, 1),
    ]);
  }
  final start = (outline.last + outline.first) / 2;
  final result = Path()..moveTo(start.dx, start.dy);
  for (var i = 0; i < outline.length; i++) {
    final p = outline[i];
    final mid = (p + outline[(i + 1) % outline.length]) / 2;
    result.quadraticBezierTo(p.dx, p.dy, mid.dx, mid.dy);
  }
  return result..close();
}
