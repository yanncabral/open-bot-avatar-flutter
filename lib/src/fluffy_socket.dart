import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'fluffy_strands.dart';

/// Samples a front-facing eye opening in the material's model coordinates.
class FluffySocket {
  FluffySocket(Path path, this.hostDepth)
      : center = path.getBounds().center,
        width = path.getBounds().width,
        span = path.getBounds().longestSide + 2 * _pad {
    final metric = path.computeMetrics().firstOrNull;
    if (metric == null || width <= 0) return;
    final bounds = path.getBounds();
    final ratio = bounds.height / width;
    final exposure = .8 - .175 * (ratio - 1).clamp(0.0, 1.0);
    height = bounds.height * exposure;
    final t = ((height / width - .35) / 1.15).clamp(0.0, 1.0);
    openness = t * t * (3 - 2 * t);
    final outline = List.generate(48, (i) {
      final p =
          metric.getTangentForOffset(metric.length * i / 48)!.position - center;
      return Offset(p.dx, p.dy * exposure);
    });
    final edges = [
      for (var i = 0; i < outline.length; i++)
        outline[i] - outline[(i + outline.length - 1) % outline.length],
    ];
    final edgeLengths = [
      for (final edge in edges) math.max(.00001, edge.distanceSquared),
    ];

    // Rasterize the warped contour, then propagate its subpixel boundary
    // distances. The atlas is small enough to rebuild as the eyelids move.
    final coverage = Float32List(_side * _side);
    final unit = span / _side;
    final cap = math.min(1.0, width / bounds.height);
    final crossings = Float64List(outline.length);
    for (var y = 0; y < _side; y++) {
      final py = (y + .5 - _side / 2) * unit;
      if (py.abs() > height / 2 + unit) continue;
      final v = math.min(.9999, (2 * py / height).abs());
      final capY = math.max(0.0, (v - 1 + cap) / cap);
      final stadium = math.sqrt(1 - capY * capY);
      final oval = math.pow(1 - math.pow(v, 2.2), 1 / 2.2);
      final taper = ratio > 1 ? math.min(1.0, oval / stadium) : 1.0;
      final cant = .04 * (1 - cap) * py;
      var crossingCount = 0;
      var start = outline.last;
      for (final end in outline) {
        if ((start.dy > py) != (end.dy > py)) {
          final edge = end - start;
          crossings[crossingCount++] =
              start.dx + edge.dx * (py - start.dy) / edge.dy;
        }
        start = end;
      }
      for (var x = 0; x < _side; x++) {
        final px = (x + .5 - _side / 2) * unit;
        if (px.abs() > width / 2 + 2 * unit + cant.abs()) continue;
        final point = Offset((px - cant) / taper, py);
        var inside = false;
        for (var i = 0; i < crossingCount; i++) {
          if (point.dx < crossings[i]) inside = !inside;
        }
        var nearest = double.infinity;
        var a = outline.last;
        for (var i = 0; i < outline.length; i++) {
          final b = outline[i], edge = edges[i];
          final delta = point - a;
          final progress =
              ((delta.dx * edge.dx + delta.dy * edge.dy) / edgeLengths[i])
                  .clamp(0.0, 1.0);
          nearest =
              math.min(nearest, (delta - edge * progress).distanceSquared);
          a = b;
        }
        final distance = math.sqrt(nearest) * (inside ? 1 : -1);
        coverage[y * _side + x] = (.5 + distance / unit).clamp(0.0, 1.0);
      }
    }
    final distance = Float32List(coverage.length)
      ..fillRange(0, coverage.length, _side.toDouble());
    for (var y = 1; y < _side - 1; y++) {
      for (var x = 1; x < _side - 1; x++) {
        final i = y * _side + x;
        final a = coverage[i];
        final inside = a >= .5;
        if ((a > 0 && a < 1) ||
            (coverage[i - 1] >= .5) != inside ||
            (coverage[i + 1] >= .5) != inside ||
            (coverage[i - _side] >= .5) != inside ||
            (coverage[i + _side] >= .5) != inside) {
          distance[i] = (a - .5).abs();
        }
      }
    }
    for (final step in [1, -1]) {
      for (var y = 1; y < _side - 1; y++) {
        for (var x = 1; x < _side - 1; x++) {
          final i = step > 0
              ? y * _side + x
              : (_side - 1 - y) * _side + _side - 1 - x;
          final row = i - step * _side;
          distance[i] = math.min(
              math.min(distance[i], distance[i - step] + 1),
              math.min(distance[row] + 1,
                  math.min(distance[row - 1], distance[row + 1]) + math.sqrt2));
        }
      }
    }
    _tile = Uint8List(distance.length);
    for (var i = 0; i < distance.length; i++) {
      final signed = (coverage[i] >= .5 ? -1 : 1) * distance[i] * unit;
      _tile![i] = (255 * (.5 + signed / (2 * _pad)).clamp(0.0, 1.0)).round();
    }
  }

  static const _side = 96;
  static const _pad = 3.8;
  final Offset center;
  final double hostDepth, width, span;
  double height = 0;
  double openness = 0;
  Uint8List? _tile;

  void copyTileTo(Uint8List atlas, int slot) {
    final tile = _tile;
    if (tile == null) return;
    final stride = 2 * _side;
    for (var row = 0; row < _side; row++) {
      final start = row * stride + slot * _side;
      atlas.setRange(start, start + _side, tile, row * _side);
    }
  }

  StrandSocket? sample(Offset point, double depth, double normalZ,
      {bool withGradient = true}) {
    final tile = _tile;
    if (tile == null || depth < -.05 || depth > hostDepth || normalZ < .03) {
      return null;
    }
    final q = point - center;
    if (math.max(q.dx.abs(), q.dy.abs()) >= span * .49) return null;
    final x = (q.dx / span + .5) * _side - .5;
    final y = (q.dy / span + .5) * _side - .5;
    double read(double x, double y) {
      final ix = x.floor(), iy = y.floor();
      final tx = x - ix, ty = y - iy;
      final left = ix.clamp(0, _side - 1);
      final right = (ix + 1).clamp(0, _side - 1);
      final top = iy.clamp(0, _side - 1) * _side;
      final bottom = (iy + 1).clamp(0, _side - 1) * _side;
      return (tile[top + left] * (1 - tx) + tile[top + right] * tx) * (1 - ty) +
          (tile[bottom + left] * (1 - tx) + tile[bottom + right] * tx) * ty;
    }

    final distance = (read(x, y) / 255 - .5) * 2 * _pad;
    if (distance >= 3.77) return null;
    var outward = Offset.zero;
    if (withGradient) {
      final gradient = Offset(
          read(x + 1, y) - read(x - 1, y), read(x, y + 1) - read(x, y - 1));
      outward = gradient / math.max(.001, gradient.distance);
    }
    return (
      distance: distance * (1.5 - .5 * openness),
      local: Offset(2 * q.dx / width, 2 * q.dy / math.max(.01, height)),
      openness: openness,
      outward: outward,
    );
  }
}
