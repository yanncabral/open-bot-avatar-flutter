part of 'volume.dart';

typedef _FluffyGrid = ({
  Float32List field,
  Offset origin,
  double z0,
  double step,
  int nx,
  int ny,
  int nz,
  double half,
});

typedef _FluffyPart = ({
  List<_Edge> segments,
  _Profile? profile,
  double scale,
  double halfDepth,
  double filletWidth,
  double filletDepth,
});

typedef _FluffyShape = ({Rect bounds, List<_FluffyPart> parts});

/// A distance volume packed into an opaque RGBA atlas.
class SurfaceField {
  /// The analytic capsule shader binds a sampler but never reads the field.
  SurfaceField.capsuleSampler()
      : this._(Uint8List.fromList([0, 0, 0, 255]), 1, 1, 1, 1, 1, 1,
            Offset.zero, 0, 1, 1, 0, 0);

  SurfaceField._(
      this._bytes,
      this.textureWidth,
      this.textureHeight,
      this.gridX,
      this.gridY,
      this.gridZ,
      this.columns,
      this.origin,
      this.z0,
      this.stepXY,
      this.stepZ,
      this.halfDepth,
      this.radius);

  static SurfaceField bake(AvatarVolume volume,
      {required bool highQuality, bool fluffy = false}) {
    if (fluffy) return _bakeFluffy(_fluffyShape(volume));
    final xy = highQuality ? 104 : 48;
    final nz = highQuality ? 36 : 18;
    final bounds = volume.bounds;
    final span = bounds.longestSide + 9;
    final origin = bounds.center - Offset(span / 2, span / 2);
    final stepXY = span / (xy - 1);
    final halfDepth =
        1.0 + volume._parts.fold(2.0, (z, part) => math.max(z, part.halfDepth));
    final stepZ = (halfDepth + 4.5) / (nz - 2);
    final plane = xy * xy;
    var field = Float32List(plane * nz)..fillRange(0, plane * nz, -32.0);

    for (final (index, part) in volume._parts.indexed) {
      final distances = _glassDistances(part, origin, stepXY, xy);
      final first = index == 0;
      final profile = part.profile;
      if (profile != null) {
        _revolvedField(field, distances, profile, part.scale, origin, stepXY,
            stepZ, xy, nz, first);
      } else {
        _inflatedField(field, distances, part, stepXY, stepZ, xy, nz, first);
      }
    }

    // Separable smoothing with a reflected ghost slice across the equator.
    var temp = Float32List(field.length);
    for (var pass = 0; pass < 3; pass++) {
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

    _truncateToHalfPrecision(field);
    return _pack(field, bounds,
        origin: origin,
        z0: -stepZ,
        stepXY: stepXY,
        stepZ: stepZ,
        nx: xy,
        ny: xy,
        nz: nz,
        halfDepth: halfDepth,
        precise: true);
  }

  static final _pendingFluffyGrids =
      Expando<Future<RenderLoadResult<_FluffyGrid>>>();
  static (AvatarVolume, _FluffyGrid)? _recentFluffyGrid;

  static Future<_FluffyGrid> _sharedFluffyGrid(AvatarVolume volume) async {
    final recent = _recentFluffyGrid;
    if (recent != null && identical(recent.$1, volume)) {
      return recent.$2;
    }
    final pending = _pendingFluffyGrids[volume] ??= loadInRenderZone(() async {
      try {
        final grid = await compute(_fluffyGrid, _fluffyShape(volume));
        _recentFluffyGrid = (volume, grid);
        return grid;
      } finally {
        _pendingFluffyGrids[volume] = null;
      }
    });
    final (grid, error, stack) = await pending;
    if (grid == null) Error.throwWithStackTrace(error!, stack!);
    return grid;
  }

  static Future<SurfaceField> bakeFluffyOffThread(AvatarVolume volume) async {
    final grid = await _sharedFluffyGrid(volume);
    return compute(_packFluffy, (grid, volume.bounds));
  }

  static _FluffyShape _fluffyShape(AvatarVolume volume) => (
        bounds: volume.bounds,
        parts: [
          for (final part in volume._parts)
            (
              segments: part.segments,
              profile: part.profile,
              scale: part.scale,
              halfDepth: part.halfDepth,
              filletWidth: part.filletWidth,
              filletDepth: part.filletDepth,
            ),
        ],
      );

  static SurfaceField _bakeFluffy(_FluffyShape shape) =>
      _packFluffy((_fluffyGrid(shape), shape.bounds));

  static SurfaceField _packFluffy((_FluffyGrid, Rect) job) {
    final (grid, bounds) = job;
    final (:field, :origin, :z0, :step, :nx, :ny, :nz, :half) = grid;
    return _pack(field, bounds,
        origin: origin,
        z0: z0,
        stepXY: step,
        stepZ: step,
        nx: nx,
        ny: ny,
        nz: nz,
        halfDepth: half);
  }

  static _FluffyGrid _fluffyGrid(_FluffyShape shape) {
    // Surface-net lattice of the reference coat, before its mesh is generated.
    const step = 1.05;
    const pad = 3 * step;
    final bounds = shape.bounds;
    final half =
        shape.parts.fold(.55, (z, part) => math.max(z, part.halfDepth));
    final origin = bounds.topLeft - const Offset(pad, pad);
    final z0 = -half - pad;
    final nx = ((bounds.width + 2 * pad) / step).ceil() + 1;
    final ny = ((bounds.height + 2 * pad) / step).ceil() + 1;
    final nz = ((2 * half + 2 * pad) / step).ceil() + 1;
    final length = nx * ny * nz;
    final field = Float32List(length)..fillRange(0, length, -32.0);
    for (final part in shape.parts) {
      final distances = _distances(
          part.segments,
          (p) => _VolumePart._polygonContains(part.segments, p),
          origin,
          step,
          nx,
          ny);
      _pileField(field, distances, part, origin, z0, step, nx, ny, nz);
    }
    return (
      field: field,
      origin: origin,
      z0: z0,
      step: step,
      nx: nx,
      ny: ny,
      nz: nz,
      half: half
    );
  }

  static Float32List _glassDistances(
      _VolumePart part, Offset origin, double step, int side) {
    // Use the same tessellated contour for the winding sign and the distance.
    final distances = Float32List(side * side);
    final inside = Uint8List(side);
    for (var row = 0; row < side; row++) {
      final y = origin.dy + row * step;
      part._insideRow(y, origin.dx, step, inside);
      for (var col = 0; col < side; col++) {
        final point = Offset(origin.dx + col * step, y);
        final distance = part._distance(point);
        distances[row * side + col] = inside[col] == 0 ? -distance : distance;
      }
    }
    return distances;
  }

  static Float64List _distances(
      List<_Edge> segments,
      bool Function(Offset) contains,
      Offset origin,
      double step,
      int nx,
      int ny) {
    final distances = Float64List(nx * ny);
    for (var y = 0; y < ny; y++) {
      for (var x = 0; x < nx; x++) {
        final point = origin + Offset(x * step, y * step);
        final d = _VolumePart._distanceToSegments(segments, point);
        distances[y * nx + x] = contains(point) ? d : -d;
      }
    }
    return distances;
  }

  // Match the reference glass texture's truncation to binary16 before
  // storing the values in Flutter's portable fixed-point RGBA atlas.
  static void _truncateToHalfPrecision(Float32List field) {
    final bits =
        Uint32List.view(field.buffer, field.offsetInBytes, field.length);
    for (var i = 0; i < bits.length; i++) {
      final raw = bits[i];
      final exponent = (raw >> 23) & 0xff;
      bits[i] = exponent <= 112 ? raw & 0x80000000 : raw & 0xffffe000;
    }
  }

  static SurfaceField _pack(
    Float32List field,
    Rect bounds, {
    required Offset origin,
    required double z0,
    required double stepXY,
    required double stepZ,
    required int nx,
    required int ny,
    required int nz,
    required double halfDepth,
    bool precise = false,
  }) {
    final columns = math.sqrt(nz * ny / nx).ceil().clamp(1, nz);
    final width = columns * nx;
    final height = ((nz + columns - 1) ~/ columns) * ny;
    final plane = nx * ny;
    final bytes = Uint8List(width * height * 4);
    for (var z = 0; z < nz; z++) {
      final tileX = (z % columns) * nx;
      final tileY = (z ~/ columns) * ny;
      for (var y = 0; y < ny; y++) {
        for (var x = 0; x < nx; x++) {
          final index = ((tileY + y) * width + tileX + x) * 4;
          final distance = field[z * plane + y * nx + x];
          if (precise) {
            // Preserve fine steps near zero and use the outer codes for the
            // wider range of the reference's binary16 distance field.
            final near = distance.clamp(-31.0, 31.0);
            final code = ((near + 32) * 262144 + (distance - near) * 1024)
                .round()
                .clamp(0, 0xffffff);
            bytes[index] = code >> 16;
            bytes[index + 1] = (code >> 8) & 255;
            bytes[index + 2] = code & 255;
          } else {
            final code =
                ((distance.clamp(-32, 32) + 32) * (65535 / 64)).round();
            bytes[index] = code >> 8;
            bytes[index + 1] = code & 255;
          }
          bytes[index + 3] = 255;
        }
      }
    }
    final r = bounds.width / 2;
    final h = bounds.height / 2;
    final radius =
        (math.sqrt(r * r + h * h + halfDepth * halfDepth) + 4).ceilToDouble();
    return SurfaceField._(bytes, width, height, nx, ny, nz, columns, origin, z0,
        stepXY, stepZ, halfDepth, radius);
  }

  Uint8List _bytes;
  Uint8List get bytes => _bytes;

  Uint8List takeBytes() {
    final data = _bytes;
    _bytes = Uint8List(0);
    return data;
  }

  final int textureWidth, textureHeight, gridX, gridY, gridZ, columns;
  final Offset origin;
  final double z0, stepXY, stepZ, halfDepth, radius;

  static double _blur(double a, double b, double c) =>
      .13 * a + .74 * b + .13 * c;

  static double _smoothMax(double a, double b, double k) {
    final overlap = math.max(0.0, k - (a - b).abs()) / k;
    return math.max(a, b) + overlap * overlap * k * .25;
  }

  static void _pileField(
      Float32List field,
      Float64List distances,
      _FluffyPart part,
      Offset origin,
      double z0,
      double step,
      int nx,
      int ny,
      int nz) {
    final plane = nx * ny;
    final rounded = part.filletWidth > 0 && part.filletDepth > 0;
    final filletScale = math.min(part.filletWidth, part.filletDepth);
    final depths = Float64List(nz);
    final tops = Float64List(nz);
    for (var z = 0; z < nz; z++) {
      final depth = (z0 + z * step).abs();
      depths[z] = depth;
      if (rounded) {
        tops[z] = math.max(0.0,
            (depth - part.halfDepth + part.filletDepth) / part.filletDepth);
      }
    }
    for (var y = 0; y < ny; y++) {
      for (var x = 0; x < nx; x++) {
        final at = y * nx + x;
        final sd = distances[at];
        final p = origin + Offset(x * step, y * step);
        // Winding can classify an exact contour sample as inside. Its distance
        // is +0, while a contour sample on the outside is -0.
        final height = math.max(.55,
            !sd.isNegative ? part.profile?.height(p, part.scale) ?? 0.0 : 0.0);
        final side = rounded
            ? math.max(0.0, (part.filletWidth - sd) / part.filletWidth)
            : 0.0;
        for (var z = 0; z < nz; z++) {
          final top = tops[z];
          final d = rounded
              ? (1 - _filletDistance(side, top)) * filletScale
              : math.min(sd, height - depths[z]);
          final i = z * plane + at;
          field[i] = math.max(field[i], d);
        }
      }
    }
  }

  static double _filletDistance(double side, double top) {
    if (side == 0) return top;
    if (top == 0) return side;
    return math.sqrt(side * side + top * top);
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
      int nz,
      bool first) {
    final plane = xy * xy;
    double radius(double delta, double z) => math.sqrt(delta * delta + z * z);
    final columns = Int32List(xy);
    final weights = Float64List(xy);
    final inverseScale = scale > .01 ? 1 / scale : 1.0;
    for (var z = 0; z < nz; z++) {
      final depth = (z - 1).abs() * stepZ * inverseScale;
      if (!profile.horizontal || z == 0) {
        for (var x = 0; x < xy; x++) {
          final fx = profile.horizontal
              ? x.toDouble()
              : (profile.axis +
                      radius(origin.dx + x * stepXY - profile.axis, depth) -
                      origin.dx) /
                  stepXY;
          final ix = fx.floor().clamp(0, xy - 2);
          columns[x] = ix;
          weights[x] = (fx - ix).clamp(0.0, 1.0);
        }
      }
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
          final ix = columns[x];
          final tx = weights[x];
          final offset = iy * xy + ix;
          final a = distances[offset] * (1 - tx) + distances[offset + 1] * tx;
          final b = distances[offset + xy] * (1 - tx) +
              distances[offset + xy + 1] * tx;
          final d = (a * (1 - ty) + b * ty) * math.min(1.0, scale);
          final i = z * plane + y * xy + x;
          field[i] = first ? d : _smoothMax(field[i], d, 1.1);
        }
      }
    }
  }

  static void _inflatedField(
      Float32List field,
      Float32List distances,
      _VolumePart part,
      double stepXY,
      double stepZ,
      int xy,
      int nz,
      bool first) {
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
        field[index] = first ? d : _smoothMax(field[index], d, 1.1);
      }
    }
  }
}
