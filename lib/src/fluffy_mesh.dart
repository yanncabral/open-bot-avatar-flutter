// Surface nets and strand placement adapted from Open Bot Avatar by Dominik Scholz (MIT).
part of 'volume.dart';

typedef _FluffySource = ({
  Float32List field,
  Offset origin,
  double z0,
  double step,
  int nx,
  int ny,
  int nz,
  List<double> vertices,
  List<int> indices,
  Float32List roots,
});

typedef _FluffyMeshJob = ({
  _FluffyGrid? grid,
  _FluffySource? source,
  Float32List? roots,
  List<EyePlane> eyes,
  double cell,
  double? eyeScale,
});

/// The undeformed coat mesh and its deterministic strand roots.
class FluffyMesh {
  FluffyMesh._(this.vertices, this.indices, this.bodyIndices,
      this.coarseVertices, this.roots);

  /// Interleaved model-space position and outward normal.
  final Float32List vertices;

  /// Outward-facing triangle indices.
  final Uint32List indices;

  /// Outward-facing triangles with subdivisions near the eye sockets.
  final Uint32List bodyIndices;
  final int coarseVertices;

  /// Position, normal and two strand seeds, grouped into eight detail passes.
  final Float32List roots;

  static final _volumeRoots = Expando<Float32List>();
  // A resize can cross several levels. Keep only the most recently used
  // source lattice and surface so memory does not grow with the gallery.
  static (AvatarVolume, _FluffySource)? _lastSource;

  factory FluffyMesh.bake(AvatarVolume volume,
      {double cell = 1.05, double? eyeScale}) {
    final last = _lastSource;
    final _FluffySource source;
    if (last != null && identical(last.$1, volume)) {
      source = last.$2;
    } else {
      source = _sourceFromGrid(
          SurfaceField._fluffyGrid(SurfaceField._fluffyShape(volume)),
          _volumeRoots[volume]);
      _volumeRoots[volume] = source.roots;
      _lastSource = (volume, source);
    }
    return _fromSource(source, cell,
        eyes: volume.eyePlanes, eyeScale: eyeScale);
  }

  /// Shares the volume grid with the shader and builds numeric mesh data.
  static Future<FluffyMesh> bakeOffThread(AvatarVolume volume,
      {required double cell, double? eyeScale}) async {
    final last = _lastSource;
    final cached = last != null && identical(last.$1, volume) ? last.$2 : null;
    final (source, mesh) = await compute(_runMeshJob, (
      grid:
          cached == null ? await SurfaceField._sharedFluffyGrid(volume) : null,
      source: cached,
      roots: cached == null ? _volumeRoots[volume] : null,
      eyes: volume.eyePlanes,
      cell: cell,
      eyeScale: eyeScale,
    ));
    final prepared = cached ?? source!;
    final roots = _volumeRoots[volume] ??= prepared.roots;
    _lastSource = (volume, prepared);
    return FluffyMesh._(mesh.vertices, mesh.indices, mesh.bodyIndices,
        mesh.coarseVertices, roots);
  }

  static (_FluffySource?, FluffyMesh) _runMeshJob(_FluffyMeshJob job) {
    final source = job.source ?? _sourceFromGrid(job.grid!, job.roots);
    return (
      job.source == null ? source : null,
      _fromSource(source, job.cell, eyes: job.eyes, eyeScale: job.eyeScale)
    );
  }

  static _FluffySource _sourceFromGrid(_FluffyGrid grid, Float32List? roots) =>
      _source(grid.field, grid.origin, grid.z0, grid.step, grid.nx, grid.ny,
          grid.nz,
          sharedRoots: roots);

  /// A capsule with a spherical cross-section and a vertical stem.
  factory FluffyMesh.capsule(double radius, double halfStem,
      {double cell = 1.05}) {
    const step = 1.05;
    const pad = 3 * step;
    final origin = Offset(-radius - pad, -radius - halfStem - pad);
    final nx = ((2 * radius + 2 * pad) / step).ceil() + 1;
    final ny = ((2 * (radius + halfStem) + 2 * pad) / step).ceil() + 1;
    final nz = nx;
    final field = Float32List(nx * ny * nz);
    for (var y = 0; y < ny; y++) {
      final dy = math.max(0.0, (origin.dy + y * step).abs() - halfStem);
      for (var x = 0; x < nx; x++) {
        final dx = origin.dx + x * step;
        final radial = dx * dx + dy * dy;
        for (var z = 0; z < nz; z++) {
          final depth = origin.dx + z * step;
          field[(z * ny + y) * nx + x] =
              radius - math.sqrt(radial + depth * depth);
        }
      }
    }
    return _fromSource(
        _source(field, origin, origin.dx, step, nx, ny, nz), cell);
  }

  static _FluffySource _source(Float32List field, Offset origin, double z0,
      double step, int nx, int ny, int nz,
      {Float32List? sharedRoots}) {
    final plane = nx * ny;
    final corners = [
      0,
      1,
      nx,
      nx + 1,
      plane,
      plane + 1,
      plane + nx,
      plane + nx + 1
    ];
    final strides = [1, nx, plane];
    final ids = Int32List(field.length)..fillRange(0, field.length, -1);
    final vertices = <double>[];
    final indices = <int>[];
    final reversed = <int>[];

    for (var z = 1; z < nz - 2; z++) {
      for (var y = 1; y < ny - 2; y++) {
        for (var x = 1; x < nx - 2; x++) {
          final cell = x + y * nx + z * plane;
          final inside = field[cell] > 0;
          if (!corners
              .skip(1)
              .any((corner) => (field[cell + corner] > 0) != inside)) {
            continue;
          }
          final location = Float64List(3);
          final gradient = Float64List(3);
          var crossings = 0;
          for (var corner = 0; corner < 8; corner++) {
            final a = cell + corners[corner];
            for (var axis = 0; axis < 3; axis++) {
              if (corner & (1 << axis) != 0) continue;
              final b = a + strides[axis];
              if ((field[a] > 0) == (field[b] > 0)) continue;
              final t = field[a] / (field[a] - field[b]);
              for (var component = 0; component < 3; component++) {
                final stride = strides[component];
                location[component] +=
                    ((corner >> component) & 1) + (axis == component ? t : 0);
                gradient[component] +=
                    (field[a - stride] - field[a + stride]) * (1 - t) +
                        (field[b - stride] - field[b + stride]) * t;
              }
              crossings++;
            }
          }
          final id = ids[cell] = vertices.length ~/ 6;
          final gx = gradient[0], gy = gradient[1], gz = gradient[2];
          final length = math.sqrt(gx * gx + gy * gy + gz * gz);
          final divisor = length == 0 ? 1.0 : length;
          vertices.addAll([
            origin.dx + (x + location[0] / crossings) * step,
            origin.dy + (y + location[1] / crossings) * step,
            z0 + (z + location[2] / crossings) * step,
            gx / divisor,
            gy / divisor,
            gz / divisor,
          ]);
          for (var axis = 0; axis < 3; axis++) {
            if ((field[cell + strides[axis]] > 0) == inside) continue;
            final u = strides[(axis + 1) % 3], v = strides[(axis + 2) % 3];
            final p = ids[cell - u], q = ids[cell - u - v], r = ids[cell - v];
            if (p < 0 || q < 0 || r < 0) continue;
            if (!inside) reversed.addAll([indices.length, indices.length + 3]);
            indices.addAll([id, p, q, id, q, r]);
          }
        }
      }
    }
    // Scatter before reversing the winding so the root seeds follow the
    // reference triangle and corner order.
    final roots =
        sharedRoots ?? _scatter(vertices, indices).asUnmodifiableView();
    for (final i in reversed) {
      final b = indices[i + 1];
      indices[i + 1] = indices[i + 2];
      indices[i + 2] = b;
    }
    return (
      field: field,
      origin: origin,
      z0: z0,
      step: step,
      nx: nx,
      ny: ny,
      nz: nz,
      vertices: vertices,
      indices: indices,
      roots: roots,
    );
  }

  static FluffyMesh _fromSource(_FluffySource source, double cell,
      {List<EyePlane> eyes = const [], double? eyeScale}) {
    final (
      :field,
      :origin,
      :z0,
      :step,
      :nx,
      :ny,
      :nz,
      :vertices,
      :indices,
      :roots
    ) = source;
    final merged = cell > step;
    final (surface, coarse) = merged
        ? _merge(vertices, indices, field, origin, z0, step, nx, ny, nz, cell)
        : (vertices, Uint32List.fromList(indices));
    final count = surface.length ~/ 6;
    if (eyeScale == null || eyes.isEmpty) {
      return FluffyMesh._(
          Float32List.fromList(surface), coarse, coarse, count, roots);
    }
    // Keep the same precision as the base surface until every midpoint is
    // computed. Copy the original vertices so other mesh variants can use them.
    final refinedVertices = merged ? surface : List<double>.of(surface);
    final refined =
        _refineSockets(refinedVertices, coarse, eyes, eyeScale, cell, step);
    return FluffyMesh._(
        Float32List.fromList(refinedVertices), coarse, refined, count, roots);
  }

  static Uint32List _refineSockets(List<double> vertices, Uint32List indices,
      List<EyePlane> eyes, double eyeScale, double cell, double step) {
    final pad = 3.8 + 2 * cell;
    final reachX = eyeScale * (4 * (.72 + .6 / 2) + 1.5) + pad;
    final reachY = eyeScale * (11 / 2 + 1.1) + pad;
    final refined = <int>[];
    final midpoints = <(int, int), int>{};
    int midpoint(int a, int b) {
      final edge = a < b ? (a, b) : (b, a);
      return midpoints.putIfAbsent(edge, () {
        final id = vertices.length ~/ 6;
        for (var k = 0; k < 6; k++) {
          vertices.add((vertices[a * 6 + k] + vertices[b * 6 + k]) / 2);
        }
        return id;
      });
    }

    void split(int a, int b, int c, int levels) {
      if (levels == 0) {
        refined.addAll([a, b, c]);
        return;
      }
      final ab = midpoint(a, b), bc = midpoint(b, c), ca = midpoint(c, a);
      split(a, ab, ca, levels - 1);
      split(ab, b, bc, levels - 1);
      split(ca, bc, c, levels - 1);
      split(ab, bc, ca, levels - 1);
    }

    for (var i = 0; i < indices.length; i += 3) {
      final a = indices[i];
      final x = vertices[6 * a],
          y = vertices[6 * a + 1],
          z = vertices[6 * a + 2];
      final near = z >= -2 * step &&
          eyes.any((eye) =>
              (eye.center.dx - x).abs() <= reachX &&
              (eye.center.dy - y).abs() <= reachY);
      split(a, indices[i + 1], indices[i + 2], near ? 2 : 0);
    }
    return Uint32List.fromList(refined);
  }

  static (List<double>, Uint32List) _merge(
      List<double> vertices,
      List<int> indices,
      Float32List field,
      Offset origin,
      double z0,
      double step,
      int nx,
      int ny,
      int nz,
      double cell) {
    final across = (nx * step / cell).ceil() + 1;
    final down = (ny * step / cell).ceil() + 1;
    final ids = Int32List(vertices.length ~/ 6);
    final known = <int, int>{};
    final sums = <double>[];
    for (var i = 0; i < ids.length; i++) {
      final o = i * 6;
      final x = vertices[o + 3], y = vertices[o + 4], z = vertices[o + 5];
      final ax = x.abs(), ay = y.abs(), az = z.abs();
      final facing = ax >= ay && ax >= az
          ? (x > 0 ? 0 : 1)
          : ay >= az
              ? (y > 0 ? 2 : 3)
              : (z > 0 ? 4 : 5);
      final column = ((vertices[o] - origin.dx) / cell).floor();
      final row = ((vertices[o + 1] - origin.dy) / cell).floor();
      final depth = ((vertices[o + 2] - z0) / cell).floor();
      final key = (column + across * (row + down * depth)) * 6 + facing;
      final id = known.putIfAbsent(key, () {
        final index = sums.length ~/ 7;
        sums.addAll([0, 0, 0, 0, 0, 0, 0]);
        return index;
      });
      ids[i] = id;
      for (var k = 0; k < 6; k++) {
        sums[id * 7 + k] += vertices[o + k];
      }
      sums[id * 7 + 6]++;
    }

    double sample(double x, double y, double z) {
      final fx = ((x - origin.dx) / step).clamp(0.0, nx - 1.001);
      final fy = ((y - origin.dy) / step).clamp(0.0, ny - 1.001);
      final fz = ((z - z0) / step).clamp(0.0, nz - 1.001);
      final i = fx.floor(), j = fy.floor(), k = fz.floor();
      final u = fx - i, v = fy - j, w = fz - k;
      final at = i + j * nx + k * nx * ny;
      double row(int index) => field[index] * (1 - u) + field[index + 1] * u;
      double plane(int index) => row(index) * (1 - v) + row(index + nx) * v;
      return plane(at) * (1 - w) + plane(at + nx * ny) * w;
    }

    final total = sums.length ~/ 7;
    final merged = <double>[];
    final half = step / 2;
    for (var id = 0; id < total; id++) {
      final o = id * 7, n = sums[id * 7 + 6];
      var x = sums[o] / n, y = sums[o + 1] / n, z = sums[o + 2] / n;
      final sx = sums[o + 3], sy = sums[o + 4], sz = sums[o + 5];
      final length = math.sqrt(sx * sx + sy * sy + sz * sz);
      final norm = length == 0 ? 1.0 : length;
      final dx = sx / norm, dy = sy / norm, dz = sz / norm;
      for (var pass = 0; pass < 2; pass++) {
        final slope = (sample(x - dx * half, y - dy * half, z - dz * half) -
                sample(x + dx * half, y + dy * half, z + dz * half)) /
            step;
        if (slope < .3) break;
        final out = (sample(x, y, z) / slope).clamp(-cell / 2, cell / 2);
        x += dx * out;
        y += dy * out;
        z += dz * out;
      }
      merged.addAll([x, y, z, dx, dy, dz]);
    }

    final seen = <(int, int, int)>{};
    final triangles = <int>[];
    for (var i = 0; i < indices.length; i += 3) {
      final a = ids[indices[i]],
          b = ids[indices[i + 1]],
          c = ids[indices[i + 2]];
      if (a == b || b == c || a == c) continue;
      final low = math.min(a, math.min(b, c));
      final high = math.max(a, math.max(b, c));
      if (seen.add((low, a + b + c - low - high, high))) {
        triangles.addAll([a, b, c]);
      }
    }
    return (merged, Uint32List.fromList(triangles));
  }

  static Float32List _scatter(List<double> vertices, List<int> indices) {
    var seed = 51821;
    double random() {
      // The product is below 2^53, so modulo also preserves the sequence in JS.
      seed = (seed * 1664525 + 1013904223) % 4294967296;
      return seed / 4294967296;
    }

    final passes = List.generate(8, (_) => <double>[]);
    var total = 0;
    for (var i = 0; i < indices.length; i += 3) {
      final a = 6 * indices[i], b = 6 * indices[i + 1], c = 6 * indices[i + 2];
      final abx = vertices[b] - vertices[a];
      final aby = vertices[b + 1] - vertices[a + 1];
      final abz = vertices[b + 2] - vertices[a + 2];
      final acx = vertices[c] - vertices[a];
      final acy = vertices[c + 1] - vertices[a + 1];
      final acz = vertices[c + 2] - vertices[a + 2];
      final x = aby * acz - abz * acy;
      final y = abz * acx - abx * acz;
      final z = abx * acy - aby * acx;
      final area = .5 * math.sqrt(x * x + y * y + z * z);
      final count = (area * 3.3 + random()).floor();
      for (var n = 0; n < count; n++) {
        final u = math.sqrt(random()), v = u * random();
        final pass = passes[total++ % passes.length];
        for (var k = 0; k < 6; k++) {
          pass.add((1 - u) * vertices[a + k] +
              (u - v) * vertices[b + k] +
              v * vertices[c + k]);
        }
        pass.addAll([random(), random()]);
      }
    }
    final roots = Float32List(total * 8);
    var start = 0;
    for (final pass in passes) {
      roots.setAll(start, pass);
      start += pass.length;
    }
    return roots;
  }
}
