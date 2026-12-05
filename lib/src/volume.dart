import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/foundation.dart' show compute, mergeSort;

import 'definition.dart';

import 'render_resources.dart';

part 'surface_field.dart';
part 'fluffy_mesh.dart';

enum VolumeAxis { depth, horizontal }

/// A projected volume slice. Generated contour lists are immutable.
typedef VolumeSlice = ({
  VolumeAxis axis,
  double at,
  double inset,
  Path outline,
  Path? windingOutline,
  List<List<Offset>>? contours,
  Rect? authoredBounds,
});
VolumeSlice _coreSlice(Path outline, Path? winding, Rect bounds) => (
      axis: VolumeAxis.depth,
      at: 0,
      inset: 0,
      outline: outline,
      windingOutline: winding,
      contours: null,
      authoredBounds: bounds,
    );

typedef _ThinBox = ({int left, int top, int right, int bottom, double peak});
typedef EyePlane = ({Offset center, double height, Offset slope});

/// The implied volume is symmetric in depth. Its front is a height field
/// built from the distance to the outline or from a profile of revolution.
class AvatarVolume {
  static AvatarVolume? forMark(Path outline, {String? svg, Rect? box}) {
    final bounds = box ?? outline.getBounds();
    if (svg != null) return _svgMarkVolume(svg, bounds);
    final step = bounds.longestSide / 84;
    final perimeter = outline
        .computeMetrics(forceClosed: true)
        .fold(0.0, (sum, metric) => sum + metric.length);
    if (step <= 0 || !step.isFinite || perimeter <= 0) {
      return null;
    }
    var filled = 0;
    final rows = (bounds.height / step).round();
    final columns = (bounds.width / step).round();
    for (var row = 0; row < rows; row++) {
      final y = bounds.top + (row + .5) * step;
      for (var col = 0; col < columns; col++) {
        // Use the reference row scan's strict comparison at crossings.
        final x = bounds.left + (col + .5 - .0001) * step;
        if (outline.contains(Offset(x, y))) filled++;
      }
    }
    final stroke = 2 * filled * step * step / perimeter;
    if (stroke <= 0 || !stroke.isFinite) return null;
    final scale = math.min(1 / step, 24 / stroke);
    final center = bounds.center;
    final path = outline.transform(Float64List.fromList([
      scale,
      0,
      0,
      0,
      0,
      scale,
      0,
      0,
      0,
      0,
      1,
      0,
      50 - center.dx * scale,
      50 - center.dy * scale,
      0,
      1,
    ]));
    return AvatarVolume(
      path,
      const AvatarEyes(x: 0, y: 0, spacing: 0, scale: 0),
      6,
      markPlacement: (center: center, scale: scale),
    );
  }

  static AvatarVolume? _svgMarkVolume(String svg, Rect bounds) {
    final fit = 84 / bounds.longestSide;
    if (!bounds.isFinite || bounds.isEmpty || !fit.isFinite || fit <= 0) {
      return null;
    }

    String modelPath(double scale, {bool exact = false}) {
      final result = StringBuffer();
      parseAvatarPath(svg,
          centered: true,
          canonical: result,
          canonicalModel: (center: bounds.center, scale: scale),
          preserveCanonicalPrecision: exact);
      return result.toString();
    }

    try {
      final sampled = <List<Offset>>[];
      parseAvatarPath(modelPath(fit, exact: true),
          centered: true, polygons: sampled, generated: true);
      final polygons = sampled.where((contour) => contour.length >= 3).toList();
      var perimeter = 0.0;
      for (final contour in polygons) {
        for (var i = 0; i < contour.length; i++) {
          perimeter +=
              (contour[(i + 1) % contour.length] - contour[i]).distance;
        }
      }
      final stroke = 2 * sampledAvatarFillArea(polygons) / perimeter;
      if (!stroke.isFinite || stroke <= 0) return null;
      final scale = fit * math.min(1.0, 24 / stroke);
      final geometry = <List<Offset>>[];
      final path =
          parseAvatarPath(modelPath(scale), centered: true, polygons: geometry);
      return AvatarVolume(
        path,
        const AvatarEyes(x: 0, y: 0, spacing: 0, scale: 0),
        6,
        markPlacement: (center: bounds.center, scale: scale),
        polygons: geometry,
      );
    } on FormatException {
      return null;
    }
  }

  final ({Offset center, double scale})? markPlacement;

  AvatarVolume(Path outline, AvatarEyes eyes, double depth,
      {this.markPlacement,
      List<List<Offset>>? polygons,
      List<Path>? reversedContours}) {
    final metrics = outline.computeMetrics().toList();
    _sourceContourCount = metrics.length;
    final aligned = polygons != null && polygons.length == metrics.length;
    final reverseAligned = reversedContours?.length == metrics.length;
    final contours = [
      for (final (i, metric) in metrics.indexed)
        if (metric.length > .01)
          _Contour(
              i,
              metric,
              aligned && polygons[i].length >= 3 ? polygons[i] : null,
              reverseAligned ? reversedContours![i] : null),
    ];
    bounds = contours.fold<Rect?>(
            null,
            (bounds, contour) =>
                bounds?.expandToInclude(contour.bounds) ?? contour.bounds) ??
        outline.getBounds();
    if (contours.isEmpty) {
      _flatOutline = outline;
      eyePlanes = _planes(eyes, null);
      return;
    }

    late final edges = [for (final contour in contours) ...contour.edges];
    final solids = <_Contour>[];
    final holes = <({_Contour contour, Offset probe})>[];
    for (final contour in contours) {
      if (contours.length == 1) {
        solids.add(contour);
        break;
      }
      var inside = 0;
      var empty = 0;
      Offset? probe;
      final box = contour.bounds;
      final step = box.width * box.height < 900 ? .5 : 1.0;
      final left = box.left.floor() + step / 2;
      final columns = ((box.right - left) / step).ceil();
      final own = Uint8List(columns);
      final whole = Uint8List(columns);
      for (var y = box.top.floor() + step / 2; y < box.bottom; y += step) {
        _VolumePart._scanRow(contour.edges, y, left, step, own);
        _VolumePart._scanRow(edges, y, left, step, whole);
        for (var column = 0; column < columns; column++) {
          if (own[column] == 0) continue;
          inside++;
          if (whole[column] == 0) {
            empty++;
            probe ??= Offset(left + column * step, y);
          }
        }
      }
      if (probe != null && empty / inside > .6) {
        holes.add((contour: contour, probe: probe));
      } else {
        solids.add(contour);
      }
    }

    final axis = depth <= 0 ? null : _horizontalAxis(edges, solids, bounds);
    final parts = _parts;
    for (final solid in solids) {
      final cuts = [
        for (final hole in holes)
          if (_VolumePart._polygonContains(solid.edges, hole.probe))
            hole.contour,
      ];
      final sources = [solid.index, ...cuts.map((c) => c.index)];
      if (depth <= 0) {
        final sheet = Path()..addPath(solid.path, Offset.zero);
        for (final cut in cuts) {
          sheet.addPath(cut.path, Offset.zero);
        }
        _coreSources[sheet] = sources;
        _flatSlices.add(_coreSlice(sheet, null, solid.bounds));
        continue;
      }
      final profile = axis != null
          ? _Profile.from(solid, axis, horizontal: true, holes: cuts)
          : solids.length > 1 && cuts.isEmpty
              ? _Profile.from(solid, solid.bounds.center.dx, horizontal: false)
              : null;
      final part = _VolumePart(solid, cuts, profile, depth / 6);
      parts.add(part);
      _coreSources[part.outline] = sources;
    }

    if (parts.isEmpty && _flatSlices.isEmpty) {
      _flatOutline = outline;
    }

    // Use the first part as the reference does when the eyes sit on
    // separate parts and no single surface can host both.
    var host = parts.firstOrNull;
    var best = 0.0;
    for (final part in parts) {
      final left = part.surfaceAt(Offset(eyes.x - eyes.spacing / 2, eyes.y));
      final right = part.surfaceAt(Offset(eyes.x + eyes.spacing / 2, eyes.y));
      final shared = math.min(left, right);
      if (shared > best) {
        host = part;
        best = shared;
      }
    }
    _eyeHost = host;
    eyePlanes = _planes(eyes, host);
  }

  double get maxDepth =>
      _parts.fold(0.0, (value, part) => math.max(value, 2 * part.halfDepth));
  late final Rect bounds;
  late final List<EyePlane> eyePlanes;
  final _parts = <_VolumePart>[];
  Path? _flatOutline;
  final _flatSlices = <VolumeSlice>[];
  late final int _sourceContourCount;
  final _coreSources = Map<Path, List<int>>.identity();

  /// Associates a central slice with its authored outer contour and cutouts.
  String? coreSvgOutline(
      Path path, List<String> sourceContours, String fullSource) {
    if (identical(path, _flatOutline)) return fullSource;
    final indices = _coreSources[path];
    if (indices == null || sourceContours.length != _sourceContourCount) {
      return null;
    }
    return indices.map((index) => sourceContours[index]).join();
  }

  late final _depthStacks = <List<VolumeSlice>>[
    if (_flatOutline case final outline?) [_coreSlice(outline, null, bounds)],
    for (final slice in _flatSlices) [slice],
    for (final part in _parts) _orderedDepthSlices(part),
  ];
  static List<VolumeSlice> _orderedDepthSlices(_VolumePart part) {
    final slices = part.depthSlices().toList();
    mergeSort(slices, compare: (a, b) => a.at.compareTo(b.at));
    return slices;
  }

  late final _horizontalStacks = <List<VolumeSlice>>[
    for (final part in _parts) part.horizontalSlices().toList(),
  ];
  late final List<VolumeSlice> depthSlices =
      _depthStacks.expand((stack) => stack).toList();
  late final List<VolumeSlice> horizontalSlices =
      _horizontalStacks.expand((stack) => stack).toList();

  final _detail = <(VolumeAxis, int), List<List<VolumeSlice>>>{};

  /// Selects the cuts that can contribute at this angle and logical size.
  Iterable<VolumeSlice> projectedSlices({
    required VolumeAxis axis,
    required double sweep,
    required double insetScale,
    double? logicalSize,
    bool screenSpacing = true,
  }) sync* {
    final size =
        logicalSize == null || !logicalSize.isFinite ? 0 : logicalSize.round();
    final key = (axis, size);
    if (_detail.length >= 32 && !_detail.containsKey(key)) _detail.clear();
    final stacks = _detail.putIfAbsent(key, () {
      final paths = axis == VolumeAxis.depth ? _depthStacks : _horizontalStacks;
      final gap = size > 0 ? 75 / size : 0.0;
      return [for (final stack in paths) _trimStack(stack, gap)];
    });
    final screenShift = screenSpacing &&
            axis == VolumeAxis.depth &&
            logicalSize != null &&
            logicalSize.isFinite &&
            logicalSize > 0
        ? sweep > 1e-4
            ? 55 / (logicalSize * sweep)
            : double.infinity
        : 0.0;
    for (final stack in stacks) {
      var last = double.negativeInfinity;
      for (var i = 0; i < stack.length; i++) {
        final slice = stack[i];
        if (axis == VolumeAxis.depth &&
            slice.inset > 0 &&
            slice.at.abs() * sweep <= slice.inset * insetScale) continue;
        if (screenShift > 0 &&
            !_essential(slice, i, stack.length) &&
            slice.at - last < screenShift) continue;
        yield slice;
        last = slice.at;
      }
    }
  }

  static bool _essential(VolumeSlice slice, int index, int length) =>
      index == 0 ||
      index == length - 1 ||
      (slice.axis == VolumeAxis.depth && slice.at == 0 && slice.inset == 0);

  static List<VolumeSlice> _trimStack(List<VolumeSlice> stack, double gap) {
    if (gap <= 0) return stack;
    final result = <VolumeSlice>[];
    var last = double.negativeInfinity;
    for (var i = 0; i < stack.length; i++) {
      final slice = stack[i];
      if (_essential(slice, i, stack.length) || slice.at - last >= gap) {
        result.add(slice);
        last = slice.at;
      }
    }
    return result;
  }

  _VolumePart? _eyeHost;
  double socketDepth(Offset center, double scale) {
    final host = _eyeHost;
    if (host == null) return 0;
    var top = 0.0;
    for (final x in [-3.5, -1.75, 0.0, 1.75, 3.5]) {
      for (final y in [-6.6, -3.3, 0.0, 3.3, 6.6]) {
        top = math.max(top, host.surfaceAt(center + Offset(x, y) * scale));
      }
    }
    return top;
  }

  static List<EyePlane> _planes(AvatarEyes eyes, _VolumePart? host) => [
        for (final side in [-1, 1])
          _plane(Offset(eyes.x + side * eyes.spacing / 2, eyes.y), host),
      ];

  static EyePlane _plane(Offset center, _VolumePart? part) {
    if (part == null) return (center: center, height: 0, slope: Offset.zero);
    const dx = Offset(.75, 0);
    const dy = Offset(0, .75);
    return (
      center: center,
      height: part.surfaceAt(center),
      slope: Offset(
        (part.surfaceAt(center + dx) - part.surfaceAt(center - dx)) / 1.5,
        (part.surfaceAt(center + dy) - part.surfaceAt(center - dy)) / 1.5,
      )
    );
  }
}

class _Contour {
  _Contour(
      this.index, PathMetric metric, List<Offset>? polygon, this.reversedPath)
      : path = (metric.extractPath(0, metric.length)..close()),
        points = polygon ?? _samples(metric) {
    bounds = Rect.fromLTRB(
      points.map((p) => p.dx).reduce(math.min),
      points.map((p) => p.dy).reduce(math.min),
      points.map((p) => p.dx).reduce(math.max),
      points.map((p) => p.dy).reduce(math.max),
    );
  }

  final int index;
  final Path? reversedPath;

  static List<Offset> _samples(PathMetric metric) {
    final count = (metric.length / .7).ceil().clamp(3, 1400);
    final step = metric.length / count;
    var previous = metric.getTangentForOffset(0)!;
    final points = [previous.position];
    for (var i = 1; i <= count; i++) {
      final current = metric.getTangentForOffset(i * step)!;
      if ((previous.vector - current.vector).distanceSquared > .20) {
        // Refine sharp changes on the original path so the chord between
        // two regular samples cannot erase the vertex of a narrow shape.
        var lo = (i - 1) * step, hi = i * step;
        for (var j = 0; j < 12; j++) {
          final mid = (lo + hi) / 2;
          final direction = metric.getTangentForOffset(mid)!.vector;
          if ((direction - previous.vector).distanceSquared <
              (direction - current.vector).distanceSquared) {
            lo = mid;
          } else {
            hi = mid;
          }
        }
        points.add(metric.getTangentForOffset((lo + hi) / 2)!.position);
      }
      if (i < count) points.add(current.position);
      previous = current;
    }
    return points;
  }

  final Path path;
  final List<Offset> points;
  late final edges = [
    for (var i = 0; i < points.length; i++)
      _Edge(points[i], points[(i + 1) % points.length]),
  ];
  late final Rect bounds;
}

double? _horizontalAxis(List<_Edge> edges, List<_Contour> solids, Rect bounds) {
  if (solids.length < 2 || bounds.width < 1.1 * bounds.height) return null;
  final axis = bounds.center.dy;
  if (solids.any((solid) => (solid.bounds.center.dy - axis).abs() > 1.5))
    return null;
  final left = bounds.left + .5;
  final columns = (bounds.right - left).ceil();
  final top = Uint8List(columns);
  final bottom = Uint8List(columns);
  var filled = 0;
  var off = 0;
  for (var y = bounds.top + .5; y < axis; y++) {
    _VolumePart._scanRow(edges, y, left, 1, top);
    _VolumePart._scanRow(edges, 2 * axis - y, left, 1, bottom);
    for (var x = 0; x < columns; x++) {
      final a = top[x], b = bottom[x];
      if (a != 0 || b != 0) filled++;
      if (a != b) off++;
    }
  }
  return filled > 0 && off / filled < .02 ? axis : null;
}

class _Profile {
  _Profile(this.axis, this.horizontal, this.start, this.radii);

  static const _step = .2;
  final double axis, start;
  final bool horizontal;
  final List<double> radii;
  double get maxRadius => radii.reduce(math.max);

  static _Profile? from(_Contour contour, double axis,
      {required bool horizontal, List<_Contour> holes = const []}) {
    final outlines = [contour, ...holes];
    final bounds = contour.bounds;
    final start = horizontal ? bounds.left : bounds.top;
    final end = horizontal ? bounds.right : bounds.bottom;
    if (end <= start) return null;
    final radii = <double>[];
    var maxOffset = 0.0;
    for (var i = 0, count = math.max(2, ((end - start) / _step).ceil() + 1);
        i < count;
        i++) {
      final pos = (start + i * _step)
          .clamp(start + .01, math.max(start + .01, end - .01));
      final crossings = <double>[];
      for (final outline in outlines) {
        final points = outline.points;
        for (var j = 0; j < points.length; j++) {
          final a = points[j];
          final b = points[(j + 1) % points.length];
          final s0 = horizontal ? a.dx : a.dy;
          final s1 = horizontal ? b.dx : b.dy;
          if ((s0 <= pos) == (s1 <= pos)) continue;
          final v0 = horizontal ? a.dy : a.dx;
          final v1 = horizontal ? b.dy : b.dx;
          crossings.add(v0 + (v1 - v0) * (pos - s0) / (s1 - s0));
        }
      }
      if (crossings.isEmpty) {
        radii.add(0);
        continue;
      }
      if (crossings.length != 2) return null;
      radii.add((crossings[1] - crossings[0]).abs() / 2);
      maxOffset =
          math.max(maxOffset, ((crossings[0] + crossings[1]) / 2 - axis).abs());
    }
    final result = _Profile(axis, horizontal, start, radii);
    return result.maxRadius > 0 &&
            maxOffset <= math.max(.8, .08 * result.maxRadius)
        ? result
        : null;
  }

  double _radius(double coordinate) {
    final t = (coordinate - start) / _step;
    if (t < 0 || t > radii.length - 1) return 0;
    final k = math.min(radii.length - 2, t.floor());
    return radii[k] + (radii[k + 1] - radii[k]) * (t - k);
  }

  double height(Offset point, double scale) {
    final r = _radius(horizontal ? point.dx : point.dy);
    final sideways = (horizontal ? point.dy : point.dx) - axis;
    return scale * math.sqrt(math.max(0.0, r * r - sideways * sideways));
  }
}

class _VolumePart {
  _VolumePart(_Contour solid, List<_Contour> holes, this.profile, this.scale)
      : bounds = solid.bounds,
        outline = Path()..addPath(solid.path, Offset.zero),
        _coreWinding = _orientedCore(solid, holes),
        segments = [
          for (final contour in [solid, ...holes]) ...contour.edges
        ] {
    for (final hole in holes) {
      outline.addPath(hole.path, Offset.zero);
    }
    step = math.max(.25, math.min(.45, bounds.shortestSide / 24));
    origin = bounds.topLeft - const Offset(1, 1);
    columns = ((bounds.width + 2) / step).ceil() + 1;
    rows = ((bounds.height + 2) / step).ceil() + 1;
    final distances = Float64List(rows * columns);
    heights = Float64List(distances.length);
    final turned = profile;
    final insideRow = Uint8List(columns);
    for (var row = 0; row < rows; row++) {
      final y = origin.dy + row * step;
      _insideRow(y, origin.dx, step, insideRow);
      for (var col = 0; col < columns; col++) {
        final point = Offset(origin.dx + col * step, y);
        final inside = insideRow[col] != 0;
        final index = row * columns + col;
        if (turned != null) {
          heights[index] = inside ? turned.height(point, scale) : -.001;
        } else {
          final distance = _distance(point);
          distances[index] = inside ? distance : -distance;
        }
      }
    }

    if (turned != null) {
      halfDepth = turned.maxRadius * scale;
      filletWidth = filletDepth = 0;
    } else {
      // Match the reference thickness scan independently of the height grid.
      const thicknessStep = .6;
      final thicknessColumns = ((bounds.width + 2) / thicknessStep).ceil() + 1;
      final thicknessRows = ((bounds.height + 2) / thicknessStep).ceil() + 1;
      var maxDistance = 0.0;
      final insideThicknessRow = Uint8List(thicknessColumns);
      for (var row = 0; row < thicknessRows; row++) {
        final y = origin.dy + row * thicknessStep;
        _insideRow(y, origin.dx, thicknessStep, insideThicknessRow);
        for (var col = 0; col < thicknessColumns; col++) {
          if (insideThicknessRow[col] != 0) {
            final point = Offset(origin.dx + col * thicknessStep, y);
            maxDistance = math.max(maxDistance, _distance(point));
          }
        }
      }
      final thickness = 2 * maxDistance;
      final raw = .8 *
          math.max(
              thickness, math.min(.4 * bounds.longestSide, 2.4 * thickness));
      halfDepth = raw.clamp(3.0, 30.0) * scale / 2;
      filletWidth = math.min(maxDistance, halfDepth) * .9;
      filletDepth = halfDepth * .85;
      for (var i = 0; i < heights.length; i++) {
        final distance = distances[i];
        heights[i] = distance >= 0
            ? _inflatedHeight(distance)
            : -math.max(.001, -distance);
      }
    }
    signedDistances = turned == null ? distances : null;
  }

  final Rect bounds;
  final Path outline;
  final Path _coreWinding;
  final _Profile? profile;
  final double scale;
  final List<_Edge> segments;
  late final double halfDepth, filletWidth, filletDepth, step;
  late final Offset origin;
  late final int columns, rows;
  late final Float64List heights;
  late final Float64List? signedDistances;

  late final _outlineDistances = signedDistances ?? _sampleOutlineDistances();

  Float64List _sampleOutlineDistances() {
    final result = Float64List(rows * columns);
    final insideRow = Uint8List(columns);
    for (var row = 0; row < rows; row++) {
      final y = origin.dy + row * step;
      _insideRow(y, origin.dx, step, insideRow);
      for (var col = 0; col < columns; col++) {
        final distance = _distance(Offset(origin.dx + col * step, y));
        result[row * columns + col] =
            insideRow[col] != 0 ? distance : -distance;
      }
    }
    return result;
  }

  /// Slice a lathe using a continuous field both inside and outside its rim.
  /// The height field alone has a steep discontinuity at the outline.
  ({Path path, double inset, List<List<Offset>> contours}) _profileSlice(
      _Profile profile, double level) {
    final distances = _outlineDistances;
    final values = Float64List(distances.length);
    final drop = level / math.max(scale, 1e-6);
    for (var row = 0; row < rows; row++) {
      final y = origin.dy + row * step;
      for (var col = 0; col < columns; col++) {
        final x = origin.dx + col * step;
        final radius = profile._radius(profile.horizontal ? x : y);
        final lateral = (profile.horizontal ? y : x) - profile.axis;
        final d = (radius * radius - lateral * lateral - drop * drop) /
            (2 * math.max(radius, .5));
        final at = row * columns + col;
        values[at] = math.min(d, distances[at]);
      }
    }
    return _contour(values, 0);
  }

  // Use the tessellated outline for both the distance and its sign.
  void _insideRow(double y, double startX, double spacing, Uint8List inside) =>
      _scanRow(segments, y, startX, spacing, inside);

  static void _scanRow(List<_Edge> segments, double y, double startX,
      double spacing, Uint8List inside) {
    final crossings = <(double, int)>[];
    for (final edge in segments) {
      final from = edge.start;
      final to = edge.end;
      if (from.dy <= y && y < to.dy || to.dy <= y && y < from.dy) {
        final direction = to.dy > from.dy ? 1 : -1;
        final x =
            from.dx + (y - from.dy) * (to.dx - from.dx) / (to.dy - from.dy);
        crossings.add((x, direction));
      }
    }
    crossings.sort((a, b) => a.$1.compareTo(b.$1));
    var winding = 0;
    var next = 0;
    for (var col = 0; col < inside.length; col++) {
      final x = startX + col * spacing;
      while (next < crossings.length && crossings[next].$1 < x) {
        winding += crossings[next++].$2;
      }
      inside[col] = winding == 0 ? 0 : 1;
    }
  }

  static bool _polygonContains(List<_Edge> segments, Offset point) {
    var winding = 0;
    for (final edge in segments) {
      final y = point.dy - edge.start.dy;
      if (y >= 0 && y < edge.delta.dy) {
        if (edge.delta.dx * y - (point.dx - edge.start.dx) * edge.delta.dy >
            0) {
          winding++;
        }
      } else if (y < 0 && y >= edge.delta.dy) {
        if (edge.delta.dx * y - (point.dx - edge.start.dx) * edge.delta.dy <
            0) {
          winding--;
        }
      }
    }
    return winding != 0;
  }

  double _distance(Offset p) => _distanceToSegments(segments, p);

  static double _distanceToSegments(List<_Edge> segments, Offset p) {
    var nearest = double.infinity;
    for (final edge in segments) {
      nearest = math.min(nearest, edge.distanceSquared(p));
    }
    return math.sqrt(nearest);
  }

  double _inflatedHeight(double distance) {
    if (filletWidth <= 0 || distance >= filletWidth) return halfDepth;
    final k = 1 - distance / filletWidth;
    return halfDepth -
        filletDepth +
        math.sqrt(math.max(0, 1 - k * k)) * filletDepth;
  }

  double surfaceAt(Offset point) {
    if (!_polygonContains(segments, point)) return 0;
    return profile?.height(point, scale) ?? _inflatedHeight(_distance(point));
  }

  Iterable<VolumeSlice> depthSlices() sync* {
    const axis = VolumeAxis.depth;
    yield _coreSlice(outline, _coreWinding, bounds);
    if (halfDepth <= .05) return;
    final wall = halfDepth - filletDepth;
    final distances = signedDistances;
    final steps = distances != null
        ? (filletDepth / .8).round().clamp(4, 14)
        : (halfDepth / 1.1).round().clamp(5, 18);
    final levels = <double>[0, if (distances != null) wall];
    for (var i = 1; i < steps; i++) {
      levels.add((distances != null ? wall : 0) +
          (distances != null ? filletDepth : halfDepth) *
              math.sin(i * math.pi / (2 * steps)));
    }
    Iterable<VolumeSlice> cut(double level, [_ThinBox? box]) sync* {
      if (level < .02) return;
      final inset = level <= wall
          ? 0.0
          : filletWidth *
              (1 -
                  math.sqrt(math.max(
                      0, 1 - math.pow((level - wall) / filletDepth, 2))));
      final (:path, :contours, inset: gap) = distances == null
          ? _profileSlice(profile!, level)
          : _contour(distances, inset, box);
      if (path.getBounds().isEmpty) return;
      final geometry = _retainSliceContours(contours);
      yield (
        axis: axis,
        at: -level,
        inset: gap,
        outline: path,
        windingOutline: path,
        contours: geometry,
        authoredBounds: null,
      );
      yield (
        axis: axis,
        at: level,
        inset: gap,
        outline: path,
        windingOutline: path,
        contours: geometry,
        authoredBounds: null,
      );
    }

    final used = [0.0];
    for (final level in levels.skip(1)) {
      final slices = cut(level).toList();
      if (slices.isEmpty) continue;
      used.add(level);
      yield* slices;
    }
    if (distances == null) return;
    for (final box in _thinBoxes(distances)) {
      for (var i = 1; i < used.length && used[i - 1] < box.peak; i++) {
        final lo = used[i - 1];
        final gap = used[i] - lo;
        final pieces = (gap / .6 - 1e-9).ceil();
        for (var j = 1; j < pieces; j++) {
          final level = lo + gap * j / pieces;
          if (level >= box.peak) break;
          yield* cut(level, box);
        }
      }
    }
  }

  /// Find appendages with no inscribed circle of radius 4 within 5 units.
  /// Refine their depth alone so broad faces keep their normal slice spacing.
  List<_ThinBox> _thinBoxes(Float64List distances) {
    final reach = (5 / step).ceil();
    final padding = (2 / step).ceil();
    final wide = Uint8List(distances.length);
    final near = Uint8List(distances.length);
    final prefix = Int32List(math.max(columns, rows) + 1);
    for (var y = 0; y < rows; y++) {
      final at = y * columns;
      for (var x = 0; x < columns; x++) {
        prefix[x + 1] = prefix[x] + (distances[at + x] >= 4 ? 1 : 0);
      }
      for (var x = 0; x < columns; x++) {
        wide[at + x] = prefix[math.min(columns, x + reach + 1)] >
                prefix[math.max(0, x - reach)]
            ? 1
            : 0;
      }
    }
    for (var x = 0; x < columns; x++) {
      for (var y = 0; y < rows; y++) {
        prefix[y + 1] = prefix[y] + wide[y * columns + x];
      }
      for (var y = 0; y < rows; y++) {
        near[y * columns + x] = prefix[math.min(rows, y + reach + 1)] >
                prefix[math.max(0, y - reach)]
            ? 1
            : 0;
      }
    }
    bool thin(int i) => near[i] == 0 && distances[i] > 0;
    final boxes = <_ThinBox>[];
    final seen = Uint8List(distances.length);
    for (var start = 0; start < distances.length; start++) {
      if (seen[start] != 0 || !thin(start)) continue;
      final pending = [start];
      seen[start] = 1;
      var count = 0, left = columns, right = 0, top = rows, bottom = 0;
      var peak = 0.0;
      void enqueue(int at) {
        if (seen[at] != 0 || !thin(at)) return;
        seen[at] = 1;
        pending.add(at);
      }

      while (pending.isNotEmpty) {
        final at = pending.removeLast();
        final x = at % columns, y = at ~/ columns;
        count++;
        left = math.min(left, x);
        right = math.max(right, x);
        top = math.min(top, y);
        bottom = math.max(bottom, y);
        peak = math.max(peak, heights[at]);
        if (x > 0) enqueue(at - 1);
        if (x < columns - 1) enqueue(at + 1);
        if (y > 0) enqueue(at - columns);
        if (y < rows - 1) enqueue(at + columns);
      }
      if (count * step * step >= 2) {
        boxes.add((
          left: math.max(0, left - padding),
          right: math.min(columns - 1, right + padding),
          top: math.max(0, top - padding),
          bottom: math.min(rows - 1, bottom + padding),
          peak: peak
        ));
      }
    }
    for (var i = 0; i < boxes.length; i++) {
      for (var j = i + 1; j < boxes.length; j++) {
        final a = boxes[i], b = boxes[j];
        if (a.left > b.right ||
            a.right < b.left ||
            a.top > b.bottom ||
            a.bottom < b.top) continue;
        boxes[i] = (
          left: math.min(a.left, b.left),
          right: math.max(a.right, b.right),
          top: math.min(a.top, b.top),
          bottom: math.max(a.bottom, b.bottom),
          peak: math.max(a.peak, b.peak)
        );
        boxes.removeAt(j);
        j = i;
      }
    }
    return boxes;
  }

  Iterable<VolumeSlice> horizontalSlices() sync* {
    if (halfDepth <= .05) return;
    final stride =
        math.max(1, (math.max(1.1, bounds.width / 40) / step).round());
    final before = (stride - 1) ~/ 2;
    final distances = _outlineDistances;
    final rowDistances = Float64List(rows);
    final rowHeights = Float64List(rows);
    for (var col = 1; col < columns - 1; col += stride) {
      final first = math.max(0, col - before);
      final last = math.min(columns - 1, col - before + stride - 1);
      for (var row = 0; row < rows; row++) {
        var signed = double.negativeInfinity, height = 0.0;
        for (var i = first; i <= last; i++) {
          final at = row * columns + i;
          final distance = distances[at];
          signed = math.max(signed, distance);
          if (distance > 0) height = math.max(height, heights[at]);
        }
        rowDistances[row] = signed;
        rowHeights[row] = height;
      }
      Offset sample(int row) => Offset(rowHeights[row], origin.dy + row * step);
      Offset rim(int inside, int outside) {
        if (outside < 0 || outside >= rows) return sample(inside);
        final insideDistance = rowDistances[inside];
        final yIn = origin.dy + inside * step;
        final yOut = origin.dy + outside * step;
        final y = yIn +
            ((yOut - yIn) * insideDistance) /
                (insideDistance - rowDistances[outside]);
        var height = 0.0;
        for (var i = first; i <= last; i++) {
          final p = Offset(origin.dx + i * step, y);
          height =
              math.max(height, profile?.height(p, scale) ?? _inflatedHeight(0));
        }
        return Offset(math.min(height, rowHeights[inside]), y);
      }

      final path = Path()..fillType = PathFillType.evenOdd;
      final contours = <List<Offset>>[];
      var row = 0;
      while (row < rows) {
        if (rowDistances[row] <= 0) {
          row++;
          continue;
        }
        final start = row;
        while (row < rows && rowDistances[row] > 0) {
          row++;
        }
        final end = row - 1;
        final run = [
          rim(start, start - 1),
          for (var i = start; i <= end; i++) sample(i),
          rim(end, end + 1),
        ];
        if (!run.any((p) => p.dx >= .05)) continue;
        final contour = _simplifySliceLoop(
          [...run, for (final p in run.reversed) Offset(-p.dx, p.dy)],
        );
        if (contour.length < 3) continue;
        final oriented = _orientedLoop(contour, true);
        contours.add(contour);
        _drawSliceLoop(oriented, path: path);
      }
      if (path.getBounds().isEmpty) continue;
      yield (
        axis: VolumeAxis.horizontal,
        at: origin.dx + col * step,
        inset: 0,
        outline: path,
        windingOutline: path,
        contours: _retainSliceContours(contours),
        authoredBounds: null,
      );
    }
  }

  /// Trace a level set on the sampled grid. An edge keeps the same integer ID
  /// in both neighboring cells so paths join without floating-point lookups.
  ({Path path, double inset, List<List<Offset>> contours}) _contour(
      Float64List values, double level,
      [_ThinBox? box]) {
    final neighbors = <int, List<int>>{};
    void connect(int a, int b) {
      (neighbors[a] ??= []).add(b);
      (neighbors[b] ??= []).add(a);
    }

    final left = box == null ? 0 : math.max(0, box.left - 1);
    final right =
        box == null ? columns - 1 : math.min(columns - 1, box.right + 1);
    final top = box == null ? 0 : math.max(0, box.top - 1);
    final bottom = box == null ? rows - 1 : math.min(rows - 1, box.bottom + 1);
    double sample(int x, int y) {
      final data = values[y * columns + x] - level;
      if (box == null) return data;
      final clip = math.min(math.min(x - box.left, box.right - x),
          math.min(y - box.top, box.bottom - y));
      return math.min(data, step * clip);
    }

    for (var row = top; row < bottom; row++) {
      for (var col = left; col < right; col++) {
        final i = row * columns + col;
        final a = sample(col, row);
        final b = sample(col + 1, row);
        final c = sample(col + 1, row + 1);
        final d = sample(col, row + 1);
        final tl = a >= 0, tr = b >= 0, br = c >= 0, bl = d >= 0;
        if (tl == tr && tr == br && br == bl) continue;
        final topEdge = 2 * i, bottomEdge = 2 * (i + columns);
        final leftEdge = topEdge + 1, rightEdge = topEdge + 3;
        if (tl == br && tr == bl) {
          final center = a + b + c + d >= 0;
          if (tl == center) {
            connect(topEdge, rightEdge);
            connect(bottomEdge, leftEdge);
          } else {
            connect(leftEdge, topEdge);
            connect(rightEdge, bottomEdge);
          }
        } else if (tl != tr) {
          connect(
              topEdge,
              tr != br
                  ? rightEdge
                  : br != bl
                      ? bottomEdge
                      : leftEdge);
        } else if (tr != br) {
          connect(rightEdge, br != bl ? bottomEdge : leftEdge);
        } else {
          connect(bottomEdge, leftEdge);
        }
      }
    }

    Offset crossing(int edge) {
      final index = edge >> 1;
      final col = index % columns;
      final row = index ~/ columns;
      final first = sample(col, row);
      final vertical = edge.isOdd;
      final second = vertical ? sample(col, row + 1) : sample(col + 1, row);
      final fraction = first / (first - second);
      final x = col - left + (vertical ? 0 : fraction);
      final y = row - top + (vertical ? fraction : 0);
      return Offset(origin.dx + left * step + x * step,
          origin.dy + top * step + y * step);
    }

    final path = Path()..fillType = PathFillType.evenOdd;
    final contours = <List<Offset>>[];
    var inset = double.infinity;
    var pointIndex = 0;
    final visited = <int>{};
    for (final start in neighbors.keys) {
      if (visited.contains(start)) continue;
      final loop = <Offset>[];
      var current = start;
      int? previous;
      while (visited.add(current)) {
        loop.add(crossing(current));
        final options = neighbors[current]!;
        if (options.length != 2) break;
        final next = options[0] == previous ? options[1] : options[0];
        previous = current;
        current = next;
      }
      if (current != start || loop.length < 3) continue;
      final contour = _simplifySliceLoop(loop);
      if (contour.length < 3) continue;
      for (final point in contour) {
        if (pointIndex++ % 3 == 0) inset = math.min(inset, _distance(point));
      }
      contours.add(contour);
    }
    for (final contour in contours) {
      var nested = 0;
      for (final other in contours) {
        if (!identical(contour, other) && _insideLoop(other, contour.first)) {
          nested++;
        }
      }
      final loop = _orientedLoop(contour, nested.isEven);
      _drawSliceLoop(loop, path: path);
    }
    return (path: path, inset: inset.isFinite ? inset : 0, contours: contours);
  }
}

bool _insideLoop(List<Offset> loop, Offset point) {
  var inside = false;
  var a = loop.last;
  for (final b in loop) {
    if ((a.dy > point.dy) != (b.dy > point.dy) &&
        point.dx < a.dx + (point.dy - a.dy) * (b.dx - a.dx) / (b.dy - a.dy)) {
      inside = !inside;
    }
    a = b;
  }
  return inside;
}

Path _orientedCore(_Contour solid, List<_Contour> holes) {
  final path = Path();
  void append(_Contour contour, bool positive) {
    if (_hasPositiveArea(contour.points) == positive) {
      path.addPath(contour.path, Offset.zero);
    } else if (contour.reversedPath case final reversed?) {
      path.addPath(reversed, Offset.zero);
    } else {
      path.addPolygon(contour.points.reversed.toList(), true);
    }
  }

  append(solid, true);
  for (final hole in holes) {
    append(hole, false);
  }
  return path;
}

List<Offset> _orientedLoop(List<Offset> points, bool positive) =>
    _hasPositiveArea(points) == positive ? points : points.reversed.toList();

bool _hasPositiveArea(List<Offset> points) {
  var area = 0.0;
  var previous = points.last;
  for (final point in points) {
    area += _sliceCross(previous, point);
    previous = point;
  }
  return area >= 0;
}

List<Offset> _simplifySliceLoop(List<Offset> loop) {
  if (loop.length > 8) {
    const tolerance = .04;
    final count = loop.length;
    var far = 1;
    for (var i = 2; i < count; i++) {
      if ((loop[i] - loop.first).distanceSquared >
          (loop[far] - loop.first).distanceSquared) far = i;
    }
    final keep = Uint8List(count)..[0] = 1;
    keep[far] = 1;
    final chains = [(0, far), (far, count)];
    while (chains.isNotEmpty) {
      final (start, end) = chains.removeLast();
      final a = loop[start];
      final chord = loop[end % count] - a;
      final length = chord.distance;
      var split = start;
      var largest = tolerance;
      for (var i = start + 1; i < end; i++) {
        final delta = loop[i] - a;
        final distance = length == 0
            ? delta.distance
            : _sliceCross(chord, delta).abs() / length;
        if (distance > largest) {
          largest = distance;
          split = i;
        }
      }
      if (split == start) continue;
      keep[split] = 1;
      chains.addAll([(start, split), (split, end)]);
    }
    loop = [
      for (var i = 0; i < count; i++)
        if (keep[i] != 0) loop[i]
    ];
  }
  return loop;
}

class _SliceContourCache {
  List<List<Offset>>? winding;
  String? svg;
  Rect? bounds;
}

final _sliceContourCache = Expando<_SliceContourCache>();

List<List<Offset>> _retainSliceContours(List<List<Offset>> contours) {
  final immutable =
      List<List<Offset>>.unmodifiable(contours.map(List<Offset>.unmodifiable));
  _sliceContourCache[immutable] = _SliceContourCache();
  return immutable;
}

/// Serializes the rounded contours in their original trace order.
///
/// Canvas2D can rasterize equivalent absolute and relative paths differently,
/// so keep the relative commands and integer hundredths used by the source.
String svgSliceContours(List<List<Offset>> contours) {
  final cache = _sliceContourCache[contours];
  if (cache?.svg case final svg?) return svg;
  final svg = StringBuffer();
  for (final contour in contours) {
    _drawSliceLoop(contour, svg: svg);
  }
  final result = svg.toString();
  cache?.svg = result;
  return result;
}

/// Bounds of the source vertices before stroke or transform.
Rect sliceContourBounds(List<List<Offset>> contours) {
  final cache = _sliceContourCache[contours];
  if (cache?.bounds case final bounds?) return bounds;
  var left = double.infinity, top = double.infinity;
  var right = double.negativeInfinity, bottom = double.negativeInfinity;
  for (final contour in contours) {
    for (final point in contour) {
      left = math.min(left, point.dx);
      top = math.min(top, point.dy);
      right = math.max(right, point.dx);
      bottom = math.max(bottom, point.dy);
    }
  }
  final bounds = Rect.fromLTRB(left, top, right, bottom);
  cache?.bounds = bounds;
  return bounds;
}

final _sliceDecimalTail = RegExp(r'\.?0+$');

final _sliceLeadingZero = RegExp(r'^(-?)0(?=\.)');

/// Adds the rounded curves of a generated slice with its holes preserved.
void addProjectedSliceContours(
    Path path, List<List<Offset>> contours, Offset Function(Offset) project) {
  final cache = _sliceContourCache[contours];
  final winding = cache?.winding ??
      [
        for (final contour in contours)
          _orientedLoop(
              contour,
              contours
                  .where((other) =>
                      !identical(contour, other) &&
                      _insideLoop(other, contour.first))
                  .length
                  .isEven),
      ];
  cache?.winding = winding;
  for (final contour in winding) {
    _drawSliceLoop(contour, path: path, project: project);
  }
}

void _drawSliceLoop(List<Offset> loop,
    {Path? path, StringBuffer? svg, Offset Function(Offset)? project}) {
  Offset at(Offset p) => project?.call(p / 100) ?? p / 100;
  var command = '';
  var last = '';
  void emit(String next, Offset pair) {
    if (svg == null) return;
    if (command != next) {
      svg.write(next);
      command = next;
      last = '';
    }
    for (final value in [pair.dx, pair.dy]) {
      final number = (value / 100)
          .toStringAsFixed(2)
          .replaceFirst(_sliceDecimalTail, '')
          .replaceFirstMapped(_sliceLeadingZero, (match) => match[1]!);
      if (last.isNotEmpty &&
          !number.startsWith('-') &&
          !(number.startsWith('.') && last.contains('.'))) {
        svg.write(' ');
      }
      svg.write(number);
      last = number;
    }
  }

  final n = loop.length;
  final points = [
    for (final p in loop)
      Offset(2.0 * (p.dx * 50 + .5).floor(), 2.0 * (p.dy * 50 + .5).floor()),
  ];
  final corners = List<bool>.generate(n, (i) {
    final a = loop[(i + n - 1) % n], p = loop[i], b = loop[(i + 1) % n];
    final before = p - a, after = b - p;
    final cross = _sliceCross(before, after).abs();
    final dot = before.dx * after.dx + before.dy * after.dy;
    return math.atan2(cross, dot) > .6 || cross > .4 * (b - a).distance;
  });
  var current = (points.first + points[1]) / 2;
  if (path != null) {
    final p = at(current);
    path.moveTo(p.dx, p.dy);
  }
  emit('M', current);
  var previousCurve = false;
  for (var k = 1; k <= n; k++) {
    final i = k % n, next = (i + 1) % n;
    final control = points[i];
    final end = (control + points[next]) / 2;
    final corner = corners[i];
    if (corner) {
      if (path != null) {
        final p = at(control);
        path.lineTo(p.dx, p.dy);
      }
      emit('l', control - current);
      current = control;
      // The midpoint only needs an explicit line when starting a curve.
      if (k < n && !corners[next]) {
        if (path != null) {
          final p = at(end);
          path.lineTo(p.dx, p.dy);
        }
        emit('l', end - current);
        current = end;
      }
    } else {
      if (path != null) {
        final c = at(control), e = at(end);
        path.quadraticBezierTo(c.dx, c.dy, e.dx, e.dy);
      }
      // The next control reflects this one about their shared midpoint.
      if (previousCurve) {
        emit('t', end - current);
      } else {
        emit('q', control - current);
        emit('q', end - current);
      }
      current = end;
    }
    previousCurve = !corner;
  }
  path?.close();
  svg?.write('Z');
}

double _sliceCross(Offset a, Offset b) => a.dx * b.dy - a.dy * b.dx;

class _Edge {
  _Edge(this.start, this.end) : delta = end - start;
  final Offset start, end, delta;
  late final double _length = delta.distanceSquared;

  double distanceSquared(Offset p) {
    final d = p - start;
    if (_length == 0) return d.distanceSquared;
    final t = ((d.dx * delta.dx + d.dy * delta.dy) / _length).clamp(0.0, 1.0);
    // Evaluate the nearest point in model coordinates before subtracting the
    // query. This keeps a point on a straight edge at zero in the coat grid.
    return (start + delta * t - p).distanceSquared;
  }
}
