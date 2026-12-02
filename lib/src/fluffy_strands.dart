import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'motion.dart';
import 'volume.dart';

typedef _Vector = ({double x, double y, double z});
typedef StrandSocket = ({
  double distance,
  Offset local,
  double openness,
  Offset outward
});
typedef CoatVertex = void Function(int index, double nx, double ny, double nz,
    double x, double y, double z, double lx, double ly, double lz);

typedef StrandSocketSampler = StrandSocket?
    Function(Offset point, double depth, double normalZ, {bool withGradient});

class _ViewBasis {
  factory _ViewBasis(AvatarView view) {
    final cy = math.cos(view.yaw), sy = math.sin(view.yaw);
    final cp = math.cos(view.pitch), sp = math.sin(view.pitch);
    return _ViewBasis._(_vector(cy, 0, sy), _vector(sy * sp, cp, -cy * sp),
        _vector(-sy * cp, sp, cy * cp));
  }

  _ViewBasis._(this.x, this.y, this.z);

  final _Vector x, y, z;
  _Vector turn(_Vector v) => _vector(x.dot(v), y.dot(v), z.dot(v));
}

extension on _Vector {
  _Vector operator +(_Vector b) => _vector(x + b.x, y + b.y, z + b.z);
  _Vector operator -(_Vector b) => _vector(x - b.x, y - b.y, z - b.z);
  _Vector operator *(double k) => _vector(x * k, y * k, z * k);

  double dot(_Vector b) => x * b.x + y * b.y + z * b.z;
  _Vector cross(_Vector b) =>
      _vector(y * b.z - z * b.y, z * b.x - x * b.z, x * b.y - y * b.x);
  _Vector get unit => this * (1 / math.max(1e-12, math.sqrt(dot(this))));
}

_Vector _vector(double x, double y, double z) => (x: x, y: y, z: z);

double _smooth(double low, double high, double value) {
  final t = ((value - low) / (high - low)).clamp(0.0, 1.0);
  return t * t * (3 - 2 * t);
}

/// Projects model-space hair roots into screen-aligned tapered triangle strips.
class FluffyStrands {
  FluffyStrands(AvatarVolume volume, FluffyMesh mesh)
      : this._(mesh, volume.bounds.center, volume.bounds.width / 2,
            volume.bounds.height / 2, math.max(.55, volume.maxDepth / 2));

  FluffyStrands.capsule(double radius, double halfStem, FluffyMesh mesh)
      : this._(mesh, Offset.zero, radius, radius + halfStem, radius);

  FluffyStrands._(this.mesh, Offset center, double x, double y, double z)
      : _pivot = _vector(center.dx, center.dy, 0),
        _extent = _vector(math.max(.001, x), math.max(.001, y), z);

  final FluffyMesh mesh;
  final _Vector _pivot, _extent;
  Offset get center => Offset(_pivot.x, _pivot.y);
  ({double x, double y, double z}) get extent => _extent;

  static final _sharedRootGeometry = Expando<Float64List>();
  late final Float64List _rootGeometry = _sharedRootGeometry[mesh.roots] ??=
      _bakeRootGeometry().asUnmodifiableView();

  late final Float64List _surfaceGeometry = _bakeSurfaceGeometry();

  void prepareGeometry() {
    // Initialize once on the mesh owner before sending it to a worker.
    _rootGeometry;
    _surfaceGeometry;
  }

  Float64List _bakeSurfaceGeometry() {
    final vertices = mesh.vertices;
    final geometry = Float64List(vertices.length ~/ 6 * 7);
    for (var at = 0, out = 0; at < vertices.length; at += 6, out += 7) {
      final p = _vector(vertices[at], vertices[at + 1], vertices[at + 2]);
      final n =
          _vector(vertices[at + 3], vertices[at + 4], vertices[at + 5]).unit;
      final shading = _shadingNormal(p, n);
      geometry[out] = n.x;
      geometry[out + 1] = n.y;
      geometry[out + 2] = n.z;
      geometry[out + 3] = shading.x;
      geometry[out + 4] = shading.y;
      geometry[out + 5] = shading.z;
      geometry[out + 6] = _wave(p);
    }
    return geometry;
  }

  Float64List _bakeRootGeometry() {
    final roots = mesh.roots;
    final geometry = Float64List(roots.length ~/ 8 * 10);
    for (var i = 0; i < roots.length; i += 8) {
      final p = _vector(roots[i], roots[i + 1], roots[i + 2]);
      final n = _vector(roots[i + 3], roots[i + 4], roots[i + 5]).unit;
      final normal = _shadingNormal(p, n);
      final comb = _combNoise(p, n, roots[i + 6]);
      final at = i ~/ 8 * 10;
      geometry[at] = n.x;
      geometry[at + 1] = n.y;
      geometry[at + 2] = n.z;
      geometry[at + 3] = normal.x;
      geometry[at + 4] = normal.y;
      geometry[at + 5] = normal.z;
      geometry[at + 6] = _wave(p);
      geometry[at + 7] = comb.x;
      geometry[at + 8] = comb.y;
      geometry[at + 9] = comb.z;
    }
    return geometry;
  }

  int _passes(double scale) =>
      math.max(2, (8 * math.sqrt((scale / 2.56).clamp(0.0, 1.0))).ceil());

  int strandCount(double scale) {
    final total = mesh.roots.length ~/ 8;
    final passes = _passes(scale);
    var count = 0;
    for (var pass = 0; pass < passes; pass++) {
      count += (total + 7 - pass) ~/ 8;
    }
    return count;
  }

  /// Eight vertices per strand, each with projected X, Y and depth in viewBox
  /// units, measured from the pivot. Larger depth is nearer the viewer.
  Float32List project(
    AvatarView view,
    double scale, {
    StrandSocketSampler? socket,
    CoatVertex? shadeSection,
    bool Function(int root, double x, double y, double z, double reach)?
        occluded,
  }) {
    final count = strandCount(scale);
    final vertices = Float32List(count * 8 * 3);
    projectInto(vertices, view, scale,
        firstStrand: 0,
        endStrand: count,
        socket: socket,
        shadeSection: shadeSection,
        occluded: occluded);
    return vertices;
  }

  void projectInto(
    Float32List vertices,
    AvatarView view,
    double scale, {
    required int firstStrand,
    required int endStrand,
    StrandSocketSampler? socket,
    CoatVertex? shadeSection,
    bool Function(int root, double x, double y, double z, double reach)?
        occluded,
  }) {
    final passes = _passes(scale);
    final basis = _ViewBasis(view);
    final geometry = _rootGeometry;

    var out = firstStrand * 24;
    for (var i = firstStrand * 8; i < endStrand * 8; i += 8) {
      final position =
          _vector(mesh.roots[i], mesh.roots[i + 1], mesh.roots[i + 2]);
      final root = i ~/ 8 * 10;
      final n = _vector(geometry[root], geometry[root + 1], geometry[root + 2]);
      final rootNormal =
          _vector(geometry[root + 3], geometry[root + 4], geometry[root + 5]);
      final variation = mesh.roots[i + 6], lengthSeed = mesh.roots[i + 7];
      final (:p, :lean, :loft, :eye, :shading, body: _) = _deform(
          position, n, basis, socket,
          normal: rootNormal, wave: geometry[root + 6]);

      final noise = eye == null
          ? _vector(geometry[root + 7], geometry[root + 8], geometry[root + 9])
          : _combNoise(p, n, variation);
      var comb = lean + noise;
      if (eye != null && eye.distance < 3.5) {
        final radial = Offset(1.7 * eye.local.dx + .001, eye.local.dy + .001);
        var edge = Offset(-radial.dy, radial.dx) / radial.distance;
        if (comb.x * edge.dx + comb.y * edge.dy < 0) edge = -edge;
        final mix = .88 * (1 - _smooth(.4, 3.5, eye.distance));
        comb = _vector(comb.x + mix * (edge.dx - comb.x),
            comb.y + mix * (edge.dy - comb.y), comb.z);
      }
      final length = (1.6 + 2.2 * lengthSeed) * loft;
      final width = (.073 + .11 * lengthSeed) * 8 / passes;
      final base = p + n * (.52 * loft + .065) - _pivot;
      if (occluded != null) {
        final center = basis.turn(base);
        // Bound all four sections by the maximum normal, comb and bend
        // displacement, plus the full ribbon half-width.
        final reach =
            length * (.48 + 1.155 * math.sqrt(comb.dot(comb))) + width;
        if (occluded(i ~/ 8, center.x, center.y, center.z, reach)) {
          out += 24;
          continue;
        }
      }
      final bend = n.cross(comb) * ((variation - .5) * .45);
      final normal =
          shadeSection == null ? null : basis.turn((shading + comb * .19).unit);
      final pileRoot = _vector(position.x, position.y, p.z);
      final screenComb = comb * .06;
      for (var section = 0; section < 4; section++) {
        final tip = section / 3;
        final direction =
            n * (.30 + .18 * tip) + comb * (.93 - .12 * tip) + bend * tip;
        final center = basis.turn(base + direction * (length * tip));
        final screenDirection = direction + screenComb;
        final dx = -basis.y.dot(screenDirection) + .0001;
        final dy = basis.x.dot(screenDirection);
        final taper = width *
            (1 - .94 * tip) /
            math.max(1e-12, math.sqrt(dx * dx + dy * dy));
        final edgeX = dx * taper, edgeY = dy * taper;
        if (shadeSection != null && normal != null) {
          final pile = pileRoot + comb * (.7 * length * tip);
          shadeSection(out ~/ 6, normal.x, normal.y, normal.z, pile.x, pile.y,
              pile.z, lean.x, lean.y, lean.z);
        }
        vertices[out++] = center.x - edgeX;
        vertices[out++] = center.y - edgeY;
        vertices[out++] = center.z;
        vertices[out++] = center.x + edgeX;
        vertices[out++] = center.y + edgeY;
        vertices[out++] = center.z;
      }
    }
  }

  /// Projects the body and its raised layers from a single deformed mesh.
  List<Float32List> projectSurfaces(AvatarView view, int shells, int drawn,
      {bool fineSockets = true,
      StrandSocketSampler? socket,
      CoatVertex? bodyVertex,
      CoatVertex? shellVertex}) {
    final basis = _ViewBasis(view);
    final source = mesh.vertices;
    final surface = _surfaceGeometry;
    final count = fineSockets ? source.length ~/ 6 : mesh.coarseVertices;
    final output = [
      Float32List(count * 3),
      for (var i = 0; i < drawn; i++) Float32List(mesh.coarseVertices * 3),
    ];
    for (var i = 0; i < count; i++) {
      final at = i * 6;
      final position = _vector(source[at], source[at + 1], source[at + 2]);
      final vertex = i * 7;
      final n =
          _vector(surface[vertex], surface[vertex + 1], surface[vertex + 2]);
      final shade = _vector(
          surface[vertex + 3], surface[vertex + 4], surface[vertex + 5]);
      final (:p, :lean, :loft, eye: _, :shading, :body) = _deform(
          position, n, basis, socket,
          normal: shade, wave: surface[vertex + 6]);
      final normal = basis.turn(shading);
      final j = i * 3;
      void put(Float32List layer, _Vector vertex) {
        layer[j] = vertex.x;
        layer[j + 1] = vertex.y;
        layer[j + 2] = vertex.z;
      }

      put(output.first, basis.turn(body - _pivot));
      bodyVertex?.call(i, normal.x, normal.y, normal.z, position.x, position.y,
          body.z, lean.x, lean.y, lean.z);
      if (i >= mesh.coarseVertices || drawn == 0) continue;
      shellVertex?.call(i, normal.x, normal.y, normal.z, position.x, position.y,
          p.z, lean.x, lean.y, lean.z);
      final push = n * 1.10 + lean * 1.05;
      final base = p - _pivot;
      for (var layer = 1; layer <= drawn; layer++) {
        put(output[layer], basis.turn(base + push * (layer / shells * loft)));
      }
    }
    return output;
  }

  _Vector _shadingNormal(_Vector position, _Vector n) {
    final centered = position - _pivot;
    final rounded = _vector(
        centered.x / _extent.x, centered.y / _extent.y, centered.z / _extent.z);
    return (n + rounded * .78).unit;
  }

  double _wave(_Vector position) =>
      .21 * math.sin(position.dot(_vector(.11, .045, .08))) +
      .14 * math.sin(.13 * position.y - .07 * position.z);

  static _Vector _combNoise(_Vector p, _Vector n, double variation) {
    final tangent =
        n.cross(n.y.abs() < .93 ? _vector(0, 1, 0) : _vector(1, 0, 0)).unit;
    final bitangent = n.cross(tangent);
    final flow = 2.3 * math.sin(.24 * p.x + .13 * p.z + math.sin(.22 * p.y)) +
        1.3 * math.sin(.32 * p.y - .15 * p.x);
    final angle = flow + (variation - .5) * 2.6;
    return (tangent * math.cos(angle) + bitangent * math.sin(angle)) * .24;
  }

  ({
    _Vector p,
    _Vector lean,
    double loft,
    StrandSocket? eye,
    _Vector shading,
    _Vector body
  }) _deform(_Vector position, _Vector n, _ViewBasis basis,
      StrandSocketSampler? socket,
      {_Vector? normal, double? wave}) {
    final shading = normal ?? _shadingNormal(position, n);
    final angle = .22 + .94 * basis.x.dot(shading) + (wave ?? _wave(position));
    final sweep =
        basis.x * math.sin(angle) + basis.y * math.cos(angle) + basis.z * .18;
    final lean = sweep - n * n.dot(sweep);

    var p = position, body = position;
    var loft = 1.0;
    final eye = socket?.call(Offset(p.x, p.y), p.z, n.z, withGradient: false);
    if (eye != null) {
      final (:distance, :local, :openness, outward: _) = eye;
      final seat = math.min(1.55, math.max(0.0, position.z) * .40);
      final dome = math.sqrt(math.max(0.0, 1 - local.distanceSquared));
      final cap =
          (_smooth(0, 1.3, -distance) * (1 - openness) + dome * openness) *
              _smooth(-.15, .38, -distance);
      final floorDepth = 1 - _smooth(-.15, 1.65, distance);
      final lip =
          .15 * _smooth(-.10, 1, distance) * (1 - _smooth(1, 2.85, distance));
      final indent = .56 * cap - .98 * floorDepth;
      p += _vector(0, 0, seat * indent);
      body += _vector(0, 0, seat * (indent + lip));
      loft = .07 + .93 * _smooth(.75, 3.7, distance);
    }

    return (
      p: p,
      lean: lean,
      loft: loft,
      eye: eye,
      shading: shading,
      body: body
    );
  }
}
