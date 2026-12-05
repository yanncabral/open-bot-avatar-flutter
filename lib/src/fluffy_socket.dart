import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'fluffy_strands.dart';

/// Samples a front-facing eye opening in the material's model coordinates.
class FluffySocket {
  FluffySocket(Path path, double hostDepth,
      {Rect? bounds, bool plainPill = false, Uint8List? canvasAlpha})
      : this._(path, hostDepth, bounds ?? path.getBounds(), plainPill,
            canvasAlpha);

  FluffySocket._shifted(FluffySocket source, Offset offset)
      : center = source.center + offset,
        hostDepth = source.hostDepth,
        width = source.width,
        span = source.span,
        height = source.height,
        openness = source.openness,
        _tile = source._tile;

  FluffySocket shift(Offset offset) =>
      offset == Offset.zero ? this : FluffySocket._shifted(this, offset);

  FluffySocket._(Path path, this.hostDepth, Rect bounds, bool plainPill,
      Uint8List? canvasAlpha)
      : center = bounds.center,
        width = bounds.width,
        span = bounds.longestSide + 2 * padding {
    final metric = path.computeMetrics().firstOrNull;
    if (metric == null || width <= 0) return;
    final ratio = bounds.height / width;
    final exposure = FluffySocket.exposure(bounds.size);
    height = bounds.height * exposure;
    final t = ((height / math.max(.01, width) - .35) / 1.15).clamp(0.0, 1.0);
    openness = t * t * (3 - 2 * t);
    final unit = span / tileSide;
    final Uint8List alpha;
    if (canvasAlpha != null) {
      alpha = canvasAlpha;
    } else {
      final outline = List.generate(96, (i) {
        final point =
            metric.getTangentForOffset(metric.length * i / 96)!.position -
                center;
        return Offset(point.dx, point.dy * exposure);
      });
      // The browser quantizes coverage of short horizontal eyelids.
      final subrows = plainPill && ratio < 1 ? 4 : 16;
      alpha = _coverage(outline, unit, subrows);
    }
    final coverage = _warpCoverage(alpha, unit, height, ratio);
    final distance = Float32List(coverage.length)
      ..fillRange(0, coverage.length, tileSide.toDouble());
    for (var y = 1; y < tileSide - 1; y++) {
      for (var x = 1; x < tileSide - 1; x++) {
        final i = y * tileSide + x;
        final a = coverage[i] / 255;
        final inside = a >= .5;
        if ((a > 0 && a < 1) ||
            (coverage[i - 1] >= 128) != inside ||
            (coverage[i + 1] >= 128) != inside ||
            (coverage[i - tileSide] >= 128) != inside ||
            (coverage[i + tileSide] >= 128) != inside) {
          distance[i] = (a - .5).abs();
        }
      }
    }
    for (final step in [1, -1]) {
      for (var y = 1; y < tileSide - 1; y++) {
        for (var x = 1; x < tileSide - 1; x++) {
          final i = step > 0
              ? y * tileSide + x
              : (tileSide - 1 - y) * tileSide + tileSide - 1 - x;
          final row = i - step * tileSide;
          distance[i] = math.min(
              math.min(distance[i], distance[i - step] + 1),
              math.min(distance[row] + 1,
                  math.min(distance[row - 1], distance[row + 1]) + math.sqrt2));
        }
      }
    }
    _tile = Uint8List(distance.length);
    for (var i = 0; i < distance.length; i++) {
      final signed = (coverage[i] >= 128 ? -1 : 1) * distance[i] * unit;
      _tile![i] = (255 * (.5 + signed / (2 * padding)).clamp(0.0, 1.0)).round();
    }
  }

  static Uint8List _coverage(List<Offset> outline, double unit, int subrows) {
    const halfTile = tileSide / 2;
    final raster = Float64List(tileSide);
    final coverage = Uint8List(tileSide * tileSide);
    final crossings = <double>[];
    // Each row only needs edges that cross its vertical interval.
    final edges = <(Offset, Offset)>[];
    var previous = outline.last;
    for (final point in outline) {
      if (previous.dy != point.dy) edges.add((previous, point));
      previous = point;
    }
    final active = <(Offset, Offset)>[];
    for (var row = 0; row < tileSide; row++) {
      final py = (row + .5 - halfTile) * unit;
      active.clear();
      for (final (a, b) in edges) {
        if (math.min(a.dy, b.dy) <= py + unit / 2 &&
            math.max(a.dy, b.dy) >= py - unit / 2) {
          active.add((a, b));
        }
      }
      if (active.isEmpty) continue;
      raster.fillRange(0, tileSide, 0);
      for (var subrow = 0; subrow < subrows; subrow++) {
        final scanY = (row + (subrow + .5) / subrows - halfTile) * unit;
        crossings.clear();
        for (final (a, b) in active) {
          if ((a.dy > scanY) != (b.dy > scanY)) {
            final x = a.dx + (b.dx - a.dx) * (scanY - a.dy) / (b.dy - a.dy);
            crossings.add(x / unit + halfTile);
          }
        }
        crossings.sort();
        for (var i = 0; i + 1 < crossings.length; i += 2) {
          final left = crossings[i].clamp(0.0, tileSide.toDouble());
          final right = crossings[i + 1].clamp(0.0, tileSide.toDouble());
          for (var x = left.floor(); x < right.ceil(); x++) {
            raster[x] += math.min(right, x + 1) - math.max(left, x);
          }
        }
      }
      for (var x = 0; x < tileSide; x++) {
        coverage[row * tileSide + x] = (raster[x] * (255 / subrows)).round();
      }
    }
    return coverage;
  }

  static Uint8List _warpCoverage(
      Uint8List alpha, double unit, double height, double ratio) {
    const halfTile = tileSide / 2;
    final coverage = Uint8List(alpha.length);
    final cap = math.min(1.0, 1 / ratio);
    for (var row = 0; row < tileSide; row++) {
      final py = (row + .5 - halfTile) * unit;
      final v = math.min(.9999, (2 * py / height).abs());
      final capY = math.max(0.0, (v - 1 + cap) / cap);
      final stadium = math.sqrt(1 - capY * capY);
      final oval = math.pow(1 - math.pow(v, 2.2), 1 / 2.2);
      final taper = ratio > 1 ? math.min(1.0, oval / stadium) : 1.0;
      final cant = .04 * (1 - cap) * (row + .5 - halfTile);
      for (var x = 0; x < tileSide; x++) {
        final source = (x + .5 - halfTile - cant) / taper + halfTile - .5;
        final left = source.floor();
        if (left < 0 || left + 1 >= tileSide) continue;
        final index = row * tileSide + left;
        final start = alpha[index];
        coverage[row * tileSide + x] =
            (start + (alpha[index + 1] - start) * (source - left)).round();
      }
    }
    return coverage;
  }

  static const tileSide = 96;
  static double exposure(Size size) =>
      .8 - .175 * (size.height / size.width - 1).clamp(0.0, 1.0);
  static const padding = 3.8;
  final Offset center;
  final double hostDepth, width, span;
  double height = 0;
  double openness = 0;
  Uint8List? _tile;

  void copyTileTo(Uint8List atlas, int slot) {
    final tile = _tile;
    if (tile == null) return;
    final stride = 2 * tileSide;
    for (var row = 0; row < tileSide; row++) {
      final start = row * stride + slot * tileSide;
      atlas.setRange(start, start + tileSide, tile, row * tileSide);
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
    final x = (q.dx / span + .5) * tileSide - .5;
    final y = (q.dy / span + .5) * tileSide - .5;
    double read(double x, double y) {
      final ix = x.floor(), iy = y.floor();
      final tx = x - ix, ty = y - iy;
      final left = ix.clamp(0, tileSide - 1);
      final right = (ix + 1).clamp(0, tileSide - 1);
      final top = iy.clamp(0, tileSide - 1) * tileSide;
      final bottom = (iy + 1).clamp(0, tileSide - 1) * tileSide;
      return (tile[top + left] * (1 - tx) + tile[top + right] * tx) * (1 - ty) +
          (tile[bottom + left] * (1 - tx) + tile[bottom + right] * tx) * ty;
    }

    final distance = (read(x, y) / 255 - .5) * 2 * padding;
    if (distance >= 3.77) return null;
    var outward = Offset.zero;
    if (withGradient) {
      final gradient = Offset(
          read(x + 1, y) - read(x - 1, y), read(x, y + 1) - read(x, y - 1));
      // The shader samples normalized texture channels. Scale the floor
      // into byte units so a nearly flat gradient keeps the same magnitude.
      outward = gradient / math.max(.001 * 255, gradient.distance);
    }
    return (
      distance: distance * (1.5 - .5 * openness),
      local: Offset(
          2 * q.dx / math.max(.01, width), 2 * q.dy / math.max(.01, height)),
      openness: openness,
      outward: outward,
    );
  }
}
