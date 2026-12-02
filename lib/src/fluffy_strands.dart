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

typedef StrandSocketSampler = StrandSocket? Function(
    Offset point, double depth, double normalZ);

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
  FluffyStrands(AvatarVolume volume, this.mesh)
      : _pivot = _vector(volume.bounds.center.dx, volume.bounds.center.dy, 0),
        _extent = _vector(
          math.max(.001, volume.bounds.width / 2),
          math.max(.001, volume.bounds.height / 2),
          math.max(.55, volume.maxDepth / 2),
        );

  final FluffyMesh mesh;
  final _Vector _pivot, _extent;
  Offset get center => Offset(_pivot.x, _pivot.y);

  /// Eight vertices per strand, each with projected X, Y and depth in viewBox
  /// units, measured from the pivot. Larger depth is nearer the viewer.
  Float32List project(
    AvatarView view,
    double scale, {
    StrandSocketSampler? socket,
    CoatVertex? shadeVertex,
  }) {
    final detail = (scale / 2.56).clamp(0.0, 1.0);
    final passes = math.max(2, (8 * math.sqrt(detail)).ceil());
    final total = mesh.roots.length ~/ 8;
    var count = 0;
    for (var pass = 0; pass < passes; pass++) {
      count += (total + 7 - pass) ~/ 8;
    }
    final vertices = Float32List(count * 8 * 3);
    final basis = _ViewBasis(view);

    var out = 0;
    for (var i = 0; i < count * 8; i += 8) {
      final position =
          _vector(mesh.roots[i], mesh.roots[i + 1], mesh.roots[i + 2]);
      final n =
          _vector(mesh.roots[i + 3], mesh.roots[i + 4], mesh.roots[i + 5]).unit;
      final variation = mesh.roots[i + 6], lengthSeed = mesh.roots[i + 7];
      final (:p, :lean, :loft, :eye, :shading) =
          _deform(position, n, basis, socket);

      final tangent =
          n.cross(n.y.abs() < .93 ? _vector(0, 1, 0) : _vector(1, 0, 0)).unit;
      final bitangent = n.cross(tangent);
      final flow = 2.3 * math.sin(.24 * p.x + .13 * p.z + math.sin(.22 * p.y)) +
          1.3 * math.sin(.32 * p.y - .15 * p.x);
      final combAngle = flow + (variation - .5) * 2.6;
      var comb = lean +
          (tangent * math.cos(combAngle) + bitangent * math.sin(combAngle)) *
              .24;
      if (eye != null && eye.distance < 3.5) {
        final radial = Offset(1.7 * eye.local.dx + .001, eye.local.dy + .001);
        var edge = Offset(-radial.dy, radial.dx) / radial.distance;
        if (comb.x * edge.dx + comb.y * edge.dy < 0) edge = -edge;
        final mix = .88 * (1 - _smooth(.4, 3.5, eye.distance));
        comb = _vector(comb.x + mix * (edge.dx - comb.x),
            comb.y + mix * (edge.dy - comb.y), comb.z);
      }
      final bend = n.cross(comb) * ((variation - .5) * .45);
      final length = (1.6 + 2.2 * lengthSeed) * loft;
      final width = (.073 + .11 * lengthSeed) * 8 / passes;
      final base = p + n * (.52 * loft + .065) - _pivot;
      for (var section = 0; section < 4; section++) {
        final tip = section / 3;
        final direction =
            n * (.30 + .18 * tip) + comb * (.93 - .12 * tip) + bend * tip;
        final center = basis.turn(base + direction * (length * tip));
        final screen = basis.turn(direction + comb * .06);
        final across = Offset(-screen.y + .0001, screen.x);
        final edge = across *
            (width * (1 - .94 * tip) / math.max(1e-12, across.distance));
        if (shadeVertex != null) {
          final normal = basis.turn((shading + comb * .19).unit);
          final pile =
              _vector(position.x, position.y, p.z) + comb * (.7 * length * tip);
          for (var side = 0; side < 2; side++) {
            shadeVertex(out ~/ 3 + side, normal.x, normal.y, normal.z, pile.x,
                pile.y, pile.z, lean.x, lean.y, lean.z);
          }
        }
        vertices[out++] = center.x - edge.dx;
        vertices[out++] = center.y - edge.dy;
        vertices[out++] = center.z;
        vertices[out++] = center.x + edge.dx;
        vertices[out++] = center.y + edge.dy;
        vertices[out++] = center.z;
      }
    }
    return vertices;
  }

  /// Projects the solid body at layer zero or a raised shell at layer 0–1.
  Float32List projectSurface(AvatarView view, double layer,
      {StrandSocketSampler? socket, CoatVertex? shadeVertex}) {
    final basis = _ViewBasis(view);
    final source = mesh.vertices;
    final count = layer == 0 ? source.length ~/ 6 : mesh.coarseVertices;
    final output = Float32List(count * 3);
    for (var i = 0; i < count * 6; i += 6) {
      final position = _vector(source[i], source[i + 1], source[i + 2]);
      final n = _vector(source[i + 3], source[i + 4], source[i + 5]).unit;
      final (:p, :lean, :loft, eye: _, :shading) =
          _deform(position, n, basis, socket, body: layer == 0);
      final projected =
          basis.turn(p - _pivot + (n * 1.10 + lean * 1.05) * (layer * loft));
      if (shadeVertex != null) {
        final n = basis.turn(shading);
        shadeVertex(i ~/ 6, n.x, n.y, n.z, position.x, position.y, p.z, lean.x,
            lean.y, lean.z);
      }
      final j = i ~/ 2;
      output[j] = projected.x;
      output[j + 1] = projected.y;
      output[j + 2] = projected.z;
    }
    return output;
  }

  ({_Vector p, _Vector lean, double loft, StrandSocket? eye, _Vector shading})
      _deform(_Vector position, _Vector n, _ViewBasis basis,
          StrandSocketSampler? socket,
          {bool body = false}) {
    final centered = position - _pivot;
    final rounded = _vector(
        centered.x / _extent.x, centered.y / _extent.y, centered.z / _extent.z);
    final shading = (n + rounded * .78).unit;
    final wave = .21 * math.sin(position.dot(_vector(.11, .045, .08))) +
        .14 * math.sin(.13 * position.y - .07 * position.z);
    final angle = .22 + .94 * basis.x.dot(shading) + wave;
    final sweep =
        basis.x * math.sin(angle) + basis.y * math.cos(angle) + basis.z * .18;
    final lean = sweep - n * n.dot(sweep);

    var p = position;
    var loft = 1.0;
    final eye = socket?.call(Offset(p.x, p.y), p.z, n.z);
    if (eye != null) {
      final (:distance, :local, :openness, outward: _) = eye;
      final seat = math.min(1.55, math.max(0.0, position.z) * .40);
      final dome = math.sqrt(math.max(0.0, 1 - local.distanceSquared));
      final cap =
          (_smooth(0, 1.3, -distance) * (1 - openness) + dome * openness) *
              _smooth(-.15, .38, -distance);
      final floorDepth = 1 - _smooth(-.15, 1.65, distance);
      final lip = body
          ? .15 * _smooth(-.10, 1, distance) * (1 - _smooth(1, 2.85, distance))
          : 0.0;
      p += _vector(0, 0, seat * (.56 * cap - .98 * floorDepth + lip));
      loft = .07 + .93 * _smooth(.75, 3.7, distance);
    }

    return (p: p, lean: lean, loft: loft, eye: eye, shading: shading);
  }
}
