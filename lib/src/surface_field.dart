part of 'volume.dart';

/// A mirror-symmetric distance volume packed into an opaque RGBA atlas.
class SurfaceField {
  SurfaceField._(this.bytes, this.textureSide, this.gridXY, this.gridZ,
      this.origin, this.stepXY, this.stepZ, this.halfDepth, this.radius);

  static SurfaceField bake(AvatarVolume volume,
      {required bool highQuality, bool fluffy = false}) {
    final xy = highQuality ? 104 : 48;
    final nz = highQuality ? 36 : 18;
    final tiles = math.sqrt(nz).ceil();
    final side = xy * tiles;
    final bounds = volume.bounds;
    final span = bounds.longestSide + 9;
    final origin = bounds.center - Offset(span / 2, span / 2);
    final stepXY = span / (xy - 1);
    final halfDepth =
        1.0 + volume._parts.fold(2.0, (z, part) => math.max(z, part.halfDepth));
    final stepZ = (halfDepth + 4.5) / (nz - 2);
    final plane = xy * xy;
    var field = Float32List(plane * nz)..fillRange(0, plane * nz, -32.0);

    for (final part in volume._parts) {
      final distances = Float32List(plane);
      for (var y = 0; y < xy; y++) {
        for (var x = 0; x < xy; x++) {
          final point = origin + Offset(x * stepXY, y * stepXY);
          final d = part._distance(point);
          distances[y * xy + x] = part.outline.contains(point) ? d : -d;
        }
      }
      final profile = part.profile;
      if (fluffy) {
        _pileField(field, distances, part, origin, stepXY, stepZ, xy, nz);
      } else if (profile != null) {
        _revolvedField(field, distances, profile, part.scale, origin, stepXY,
            stepZ, xy, nz);
      } else {
        _inflatedField(field, distances, part, stepXY, stepZ, xy, nz);
      }
    }

    // Separable smoothing with a reflected ghost slice across the equator.
    var temp = Float32List(field.length);
    for (var pass = 0; pass < (fluffy ? 0 : 3); pass++) {
      for (var z = 0; z < nz; z++) {
        for (var y = 0; y < xy; y++) {
          final row = z * plane + y * xy;
          for (var x = 0; x < xy; x++) {
            temp[row + x] = _blur(field[row + math.max(0, x - 1)],
                field[row + x], field[row + math.min(xy - 1, x + 1)]);
          }
        }
      }
      for (var z = 0; z < nz; z++) {
        for (var y = 0; y < xy; y++) {
          final row = z * plane + y * xy;
          final previous = y == 0 ? row : row - xy;
          final next = y == xy - 1 ? row : row + xy;
          for (var x = 0; x < xy; x++) {
            field[row + x] =
                _blur(temp[previous + x], temp[row + x], temp[next + x]);
          }
        }
      }
      for (var z = 1; z < nz; z++) {
        final prev = (z == 1 ? 2 : z - 1) * plane;
        final next = math.min(nz - 1, z + 1) * plane;
        final current = z * plane;
        for (var i = 0; i < plane; i++) {
          temp[current + i] =
              _blur(field[prev + i], field[current + i], field[next + i]);
        }
      }
      temp.setRange(0, plane, temp, 2 * plane);
      final previous = field;
      field = temp;
      temp = previous;
    }

    final bytes = Uint8List(side * side * 4);
    for (var z = 0; z < nz; z++) {
      final tileX = (z % tiles) * xy;
      final tileY = (z ~/ tiles) * xy;
      for (var y = 0; y < xy; y++) {
        for (var x = 0; x < xy; x++) {
          final index = ((tileY + y) * side + tileX + x) * 4;
          final value = ((field[z * plane + y * xy + x].clamp(-32, 32) + 32) *
                  (65535 / 64))
              .round();
          bytes[index] = value >> 8;
          bytes[index + 1] = value & 255;
          bytes[index + 3] = 255;
        }
      }
    }
    final r = bounds.width / 2;
    final h = bounds.height / 2;
    final radius =
        (math.sqrt(r * r + h * h + halfDepth * halfDepth) + 4).ceilToDouble();
    return SurfaceField._(
        bytes, side, xy, nz, origin, stepXY, stepZ, halfDepth, radius);
  }

  final Uint8List bytes;
  final int textureSide, gridXY, gridZ;
  final Offset origin;
  final double stepXY, stepZ, halfDepth, radius;

  static double _blur(double a, double b, double c) =>
      .13 * a + .74 * b + .13 * c;

  static double _smoothMax(double a, double b, double k) {
    final overlap = math.max(0.0, k - (a - b).abs()) / k;
    return math.max(a, b) + overlap * overlap * k * .25;
  }

  static void _pileField(
      Float32List field,
      Float32List distances,
      _VolumePart part,
      Offset origin,
      double stepXY,
      double stepZ,
      int xy,
      int nz) {
    final plane = xy * xy;
    for (var y = 0; y < xy; y++) {
      for (var x = 0; x < xy; x++) {
        final at = y * xy + x;
        final sd = distances[at];
        final p = origin + Offset(x * stepXY, y * stepXY);
        final height =
            sd > 0 ? part.profile?.height(p, part.scale) ?? 0.0 : 0.0;
        final rounded = part.filletWidth > 0 && part.filletDepth > 0;
        final side = rounded ? math.max(0.0, 1 - sd / part.filletWidth) : 0.0;
        for (var z = 0; z < nz; z++) {
          final depth = (z - 1).abs() * stepZ;
          final top = rounded
              ? math.max(0.0, 1 + (depth - part.halfDepth) / part.filletDepth)
              : 0.0;
          final d = rounded
              ? (1 - math.sqrt(side * side + top * top)) *
                  math.min(part.filletWidth, part.filletDepth)
              : math.min(sd, math.max(.55, height) - depth);
          final i = z * plane + at;
          field[i] = math.max(field[i], d);
        }
      }
    }
  }

  static void _revolvedField(
      Float32List field,
      Float32List distances,
      _Profile profile,
      double scale,
      Offset origin,
      double stepXY,
      double stepZ,
      int xy,
      int nz) {
    final plane = xy * xy;
    double radius(double delta, double z) => math.sqrt(delta * delta + z * z);
    for (var z = 0; z < nz; z++) {
      final depth = (z - 1).abs() * stepZ / scale;
      for (var y = 0; y < xy; y++) {
        final fy = profile.horizontal
            ? (profile.axis +
                    radius(origin.dy + y * stepXY - profile.axis, depth) -
                    origin.dy) /
                stepXY
            : y.toDouble();
        final iy = fy.floor().clamp(0, xy - 2);
        final ty = (fy - iy).clamp(0.0, 1.0);
        for (var x = 0; x < xy; x++) {
          final fx = profile.horizontal
              ? x.toDouble()
              : (profile.axis +
                      radius(origin.dx + x * stepXY - profile.axis, depth) -
                      origin.dx) /
                  stepXY;
          final ix = fx.floor().clamp(0, xy - 2);
          final tx = (fx - ix).clamp(0.0, 1.0);
          final offset = iy * xy + ix;
          final a = distances[offset] * (1 - tx) + distances[offset + 1] * tx;
          final b = distances[offset + xy] * (1 - tx) +
              distances[offset + xy + 1] * tx;
          final d = (a * (1 - ty) + b * ty) * math.min(1.0, scale);
          final i = z * plane + y * xy + x;
          field[i] = _smoothMax(field[i], d, 1.1);
        }
      }
    }
  }

  static void _inflatedField(Float32List field, Float32List distances,
      _VolumePart part, double stepXY, double stepZ, int xy, int nz) {
    final plane = xy * xy;
    final rxy = math.max(1.2, part.filletWidth);
    final rz = math.max(1.2, part.filletDepth);
    final scale = math.min(rxy, rz);
    final flat = math.max(0.0, part.halfDepth - rz);
    final cap = rxy * 1.08;
    final smoothLength = math.max(stepXY * 1.4, math.min(rxy * .28, 3.4));
    final laplacian = 2 * (smoothLength / stepXY) * (smoothLength / stepXY);
    final smooth = Float32List(plane);
    for (var i = 0; i < plane; i++) {
      smooth[i] = distances[i].clamp(0.0, cap);
    }

    // Screened Poisson with cut-cell boundaries at the source outline.
    for (var pass = 0; pass < 16; pass++) {
      for (var y = 1; y < xy - 1; y++) {
        for (var x = 1; x < xy - 1; x++) {
          final i = y * xy + x;
          final d = distances[i];
          if (d <= 0) continue;
          double edge(int neighbor) => distances[neighbor] > 0
              ? 1
              : math.max(.15, d / (d - distances[neighbor]));
          final l = edge(i - 1);
          final r = edge(i + 1);
          final u = edge(i - xy);
          final b = edge(i + xy);
          final weighted = smooth[i - 1] / (l * (l + r)) +
              smooth[i + 1] / (r * (l + r)) +
              smooth[i - xy] / (u * (u + b)) +
              smooth[i + xy] / (b * (u + b));
          final target = (math.min(d, cap) + laplacian * weighted) /
              (1 + laplacian * (1 / (l * r) + 1 / (u * b)));
          smooth[i] += 1.25 * (target - smooth[i]);
        }
      }
    }

    for (var i = 0; i < plane; i++) {
      final inside = distances[i] > 0;
      final distance = inside ? smooth[i] : distances[i];
      final crown = inside ? .055 * distance : 0;
      final side = _smoothMax((rxy - distance) / rxy, 0, .28);
      for (var z = 0; z < nz; z++) {
        final top = math.max(0.0, ((z - 1).abs() * stepZ - flat - crown) / rz);
        final d = (1 - math.sqrt(side * side + top * top)) * scale;
        final index = z * plane + i;
        field[index] = _smoothMax(field[index], d, 1.1);
      }
    }
  }
}
