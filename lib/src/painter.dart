import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';

import 'definition.dart';
import 'surface_renderer.dart';
import 'motion.dart';
import 'marks.dart';
import 'ribbons.dart';
import 'volume.dart';

part 'render_svg.dart';

/// Surface finish for the silhouette and state marks.
enum AvatarMaterial { flat, fluffy, glass }

class AvatarGeometry {
  AvatarGeometry(AvatarDefinition definition)
      : path = parseAvatarPath(definition.path),
        eyes = definition.eyes,
        seed = avatarSeed(definition.id) {
    var scale = eyes.scale;
    for (final boost in [1.45, 1.38, 1.3, 1.22, 1.15, 1.08]) {
      if (_fits(eyes.scale * boost, Offset.zero, 3)) {
        scale = eyes.scale * boost;
        break;
      }
    }
    eyeScale = scale;
  }

  final Path path;
  final AvatarEyes eyes;
  final int seed;
  late final double eyeScale;
  late final _left = _reach(const Offset(-1, 0));
  late final _right = _reach(const Offset(1, 0));
  late final _up = _reach(const Offset(0, -1));
  late final _down = _reach(const Offset(0, 1));
  double? _depth;
  AvatarVolume? _volume;
  RibbonRim? _rim;
  Color? _ribbonColor;
  List<List<Color>>? _ribbonPalette;

  List<RibbonPiece> ribbons(AvatarPose pose, Rect bounds) =>
      (_rim ??= RibbonRim(path, bounds, seed)).pieces(pose);

  List<List<Color>> colorsForRibbons(Color color) {
    if (_ribbonColor != color) {
      _ribbonPalette = ribbonPalette(color, seed);
      _ribbonColor = color;
    }
    return _ribbonPalette!;
  }

  AvatarVolume volume(double depth) {
    if (_depth != depth) {
      _volume = AvatarVolume(path, eyes, depth);
      _depth = depth;
    }
    return _volume!;
  }

  bool _fits(double scale, Offset gaze, double margin) =>
      eyeOutlinesFit(path, eyes, scale, gaze, margin, includeArc: true);

  double _reach(Offset direction) {
    for (final strength in [1.0, .8, .6, .4, .2]) {
      final offset = Offset(direction.dx * 1.5, direction.dy * 1.1) *
          (eyeScale * strength);
      if (_fits(eyeScale, offset, 1.5)) return strength;
    }
    return 0;
  }

  Offset eyeOffset(Offset gaze) => Offset(
        gaze.dx * (gaze.dx >= 0 ? _right : _left) * 1.5 * eyeScale,
        gaze.dy * (gaze.dy >= 0 ? _down : _up) * 1.1 * eyeScale,
      );
}

class AvatarFrame {
  const AvatarFrame(this.pose, this.time, this.still, {this.placedMarks});
  final List<PlacedMarkPart>? placedMarks;

  List<PlacedMarkPart> layoutMarks(Rect bounds, int seed) {
    final context = (
      unit: bounds.shortestSide.clamp(34.0, 78.0),
      time: still ? 0.0 : time + noise(seed, 9) * 10,
      still: still
    );
    return [
      for (final entry in pose.marks)
        if (entry.weight > .45)
          for (final part in entry.mark.parts(context))
            (part: part, growth: smooth((entry.weight - .45) / .55)),
    ];
  }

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
      this.markSurfaces = const {},
      this.devicePixelRatio = 1})
      : super(repaint: frame);

  final AvatarGeometry geometry;
  final ValueListenable<AvatarFrame> frame;
  final Color color, eyeColor;
  final double depth;
  final AvatarMaterial material;
  final SurfaceRenderer? surface;
  final Map<String, SurfaceRenderer?> markSurfaces;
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
    final marks = pose.marks;
    final totalWeight = marks.fold(0.0, (sum, entry) => sum + entry.weight);
    final scale = 1 - smooth(totalWeight / .55);
    final bodyScale = marks.any((entry) => entry.weight > .45)
        ? scale
        : math.max(scale, 1 - smooth(.45 / .55));
    canvas.save();
    canvas.translate((size.width - side) / 2, (size.height - side) / 2);
    canvas.scale(side / 100);
    final ribbons = !current.still && pose.ribbons > .01
        ? geometry.ribbons(pose, bounds)
        : const <RibbonPiece>[];
    _ribbons(canvas, ribbons, front: false);
    canvas.save();
    canvas.translate(0, pose.lift);
    _about(canvas, Offset(bounds.center.dx, bounds.bottom), () {
      canvas.rotate(pose.roll * math.pi / 180);
      canvas.scale(pose.sx, pose.sy);
    });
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
    canvas.restore();
    _ribbons(canvas, ribbons, front: true);
    _marks(canvas, current, bounds, pixelSize);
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
    final gaze = geometry.eyeOffset(pose.gaze);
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

  void _marks(
      Canvas canvas, AvatarFrame current, Rect bounds, double pixelSize) {
    final placed =
        current.placedMarks ?? current.layoutMarks(bounds, geometry.seed);
    for (final entry in placed) {
      final (:part, :growth) = entry;
      final turn = part.turn.isFinite ? part.turn : 0.0;
      final offset = part.offset.isFinite ? part.offset : Offset.zero;
      final scale = (part.scale.isFinite ? part.scale : 1.0) * growth;
      if (scale.abs() <= .0001) continue;
      canvas.save();
      canvas.translate(bounds.center.dx, bounds.center.dy);
      canvas.rotate(turn);
      canvas.translate(offset.dx * growth, offset.dy * growth);
      canvas.scale(scale);
      final localPixelSize = pixelSize / scale.abs();
      final capsule = part.capsule;
      final outline = part.outline;
      if (capsule != null && !capsule.isEmpty && capsule.isFinite) {
        final renderer = surface;
        if (renderer == null) {
          canvas.drawRRect(
              RRect.fromRectAndRadius(
                  capsule, Radius.circular(capsule.width / 2)),
              Paint()..color = color);
        } else {
          renderer.capsule(canvas, capsule, color, localPixelSize);
        }
      } else if (outline != null) {
        final renderer = markSurfaces[part.svg];
        if (renderer == null) {
          canvas.drawPath(outline, Paint()..color = color);
        } else {
          renderer.body(canvas,
              eyes: const [],
              eyeScale: 1,
              color: color,
              ink: const Color(0),
              pixelSize: localPixelSize,
              cy: 1,
              sy: 0,
              cp: 1,
              sp: 0);
        }
      }
      canvas.restore();
    }
  }

  void _ribbons(Canvas canvas, List<RibbonPiece> pieces,
      {required bool front}) {
    if (pieces.isEmpty) return;
    final palette = geometry.colorsForRibbons(color);
    for (final piece in pieces) {
      if (piece.front != front) continue;
      final run = palette[piece.lane];
      Color colorAt(double t) {
        final x = t * (run.length - 1);
        final i = math.min(x.floor(), run.length - 2);
        return Color.lerp(run[i], run[i + 1], x - i)!;
      }

      final middle = colorAt((piece.from + piece.to) / 2);
      final path = Path()..addPolygon(piece.points, true);
      final colors = [colorAt(piece.from), middle, colorAt(piece.to)];
      if ((piece.end - piece.start).distance <= .01) {
        canvas.drawPath(path, Paint()..color = middle);
      } else if (canvas is _SvgCanvas) {
        canvas.drawGradient(path, piece.start, piece.end, colors);
      } else {
        canvas.drawPath(
            path,
            Paint()
              ..shader = ui.Gradient.linear(
                  piece.start, piece.end, colors, [0, .5, 1]));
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
      oldDelegate.markSurfaces != markSurfaces ||
      oldDelegate.devicePixelRatio != devicePixelRatio;
}

void _about(Canvas canvas, Offset center, void Function() transform) {
  canvas.translate(center.dx, center.dy);
  transform();
  canvas.translate(-center.dx, -center.dy);
}

class _Projection {
  _Projection(AvatarPose pose, this.center)
      : cy = math.cos(pose.yaw),
        sy = math.sin(pose.yaw),
        cp = math.cos(pose.pitch),
        sp = math.sin(pose.pitch);
  final Offset center;
  final double cy, sy, cp, sp;

  Offset point(Offset p, double z) => Offset(
      center.dx + cy * (p.dx - center.dx) + sy * z,
      center.dy +
          sy * sp * (p.dx - center.dx) +
          cp * (p.dy - center.dy) -
          cy * sp * z);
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

  if (arc == 0 && slit == 0) {
    final box = Rect.fromCenter(
        center: Offset(0, (h - open) * .18), width: w, height: open);
    return Path()
      ..addRRect(
          RRect.fromRectAndRadius(box, Radius.circular(math.min(w, open) / 2)));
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
