import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset;

typedef CoatCoverage = bool Function(int sample, int id, double depth, int a,
    int b, int c, double wb, double wc);

/// Four-sample visibility buffer for an orthographically projected coat.
/// Keeps the winning triangle at each sample so visibility can be
/// resolved before running the material's shading.
class FluffyRaster {
  FluffyRaster(this.size, this.radius, {this.startRow = 0, int? endRow})
      : endRow = endRow ?? size,
        assert(startRow >= 0 &&
            startRow < (endRow ?? size) &&
            (endRow ?? size) <= size);

  final int size, startRow, endRow;
  final double radius;
  int get rows => endRow - startRow;
  late final depth = Float32List(size * rows * 4)
    ..fillRange(0, size * rows * 4, double.negativeInfinity);
  late final triangle = Int32List(size * rows * 4)
    ..fillRange(0, size * rows * 4, -1);
  late final _coverageDecisions = Int32List(size * rows);
  var _coverageStamp = 0;

  static const _sampleX = [.375, .875, .125, .625];
  // The reference's sample pattern is in WebGL's bottom-up coordinates.
  static const _sampleY = [.875, .625, .375, .125];
  late final _pixelScale = 2 * radius / size;
  late final _modelScale = size / (2 * radius);
  late final _centerX = List<double>.generate(
      size, (column) => (column + .5) * _pixelScale - radius);
  late final _centerY = List<double>.generate(
      rows, (row) => (startRow + row + .5) * _pixelScale - radius);

  Offset samplePoint(int index, {bool center = false}) {
    final pixel = index ~/ 4;
    final column = pixel % size, row = pixel ~/ size;
    if (center) return Offset(_centerX[column], _centerY[row]);
    final sample = index % 4;
    return Offset((column + _sampleX[sample]) * _pixelScale - radius,
        (startRow + row + _sampleY[sample]) * _pixelScale - radius);
  }

  /// Rejects fibers outside this band or fully behind its body and shells.
  bool Function(double x, double y, double z, double reach) occlusionTest() {
    const tile = 4;
    final stride = (size + tile - 1) ~/ tile;
    final tileRows = (rows + tile - 1) ~/ tile;
    final minima = Float32List(stride * tileRows)
      ..fillRange(0, stride * tileRows, double.infinity);
    for (var y = 0; y < rows; y++) {
      for (var x = 0; x < size; x++) {
        final tileIndex = y ~/ tile * stride + x ~/ tile;
        final sample = (y * size + x) * 4;
        final near = math.min(math.min(depth[sample], depth[sample + 1]),
            math.min(depth[sample + 2], depth[sample + 3]));
        if (near < minima[tileIndex]) minima[tileIndex] = near;
      }
    }
    final scale = _modelScale;
    return (x, y, z, reach) {
      final farthest = z + reach + .001;
      final firstRow = (y - reach + radius) * scale;
      final lastRow = (y + reach + radius) * scale;
      if (lastRow < startRow || firstRow >= endRow) return true;
      final left = math.max(0, ((x - reach + radius) * scale).floor()) ~/ tile;
      final right =
          math.min(size - 1, ((x + reach + radius) * scale).floor()) ~/ tile;
      final top = (math.max(startRow, firstRow.floor()) - startRow) ~/ tile;
      final bottom = (math.min(endRow - 1, lastRow.floor()) - startRow) ~/ tile;
      for (var row = top; row <= bottom; row++) {
        for (var column = left; column <= right; column++) {
          if (minima[row * stride + column] <= farthest) return false;
        }
      }
      return true;
    };
  }

  /// Adds an outward-facing surface. Surface triangles use negative
  /// identifiers below -1, leaving the nonnegative range for strand triangles.
  void addSurface(Float32List positions, Uint32List indices,
      {int idOffset = 0,
      CoatCoverage? accepts,
      int firstFace = 0,
      int? endFace}) {
    final end = endFace == null ? indices.length : endFace * 3;
    for (var i = firstFace * 3; i < end; i += 3) {
      addTriangle(positions, indices[i], indices[i + 1], indices[i + 2],
          -2 - idOffset - i ~/ 3,
          cullBack: true, accepts: accepts);
    }
  }

  /// Adds projected hair ribbons, with eight XYZ vertices per ribbon.
  /// The identifier written to [triangle] is the strip vertex's index.
  void addStrands(Float32List positions,
      {CoatCoverage? accepts,
      Uint8List? hidden,
      int firstStrand = 0,
      int? endStrand}) {
    final end = endStrand ?? positions.length ~/ 24;
    for (var strand = firstStrand; strand < end; strand++) {
      if (hidden != null && hidden[strand] != 0) continue;
      final root = strand * 8;
      for (var face = 0; face < 6; face++) {
        final a = root + face;
        addTriangle(positions, a, a + 1, a + 2, a, accepts: accepts);
      }
    }
  }

  /// Adds an orthographic triangle. A larger Z is closer to the viewer.
  void addTriangle(Float32List positions, int a, int b, int c, int id,
      {bool cullBack = false, CoatCoverage? accepts}) {
    final scale = _modelScale;
    final ay = (positions[3 * a + 1] + radius) * scale;
    final by = (positions[3 * b + 1] + radius) * scale;
    final cy = (positions[3 * c + 1] + radius) * scale;
    final minY = math.min(ay, math.min(by, cy));
    final maxY = math.max(ay, math.max(by, cy));
    if (maxY < startRow || minY >= endRow) return;

    final ax = (positions[3 * a] + radius) * scale;
    final bx = (positions[3 * b] + radius) * scale;
    final cx = (positions[3 * c] + radius) * scale;
    final abx = bx - ax, aby = by - ay;
    final acx = cx - ax, acy = cy - ay;
    final det = abx * acy - aby * acx;
    if (det.abs() < 1e-10 || (cullBack && det < 0)) return;

    // A sample on a shared edge belongs to a single triangle, including
    // when the two triangles of a two-sided strand have opposite winding.
    final winding = det > 0 ? 1 : -1;
    bool isTopLeft(double dx, double dy) =>
        dy * winding < 0 || (dy == 0 && dx * winding > 0);
    final edgeAB = isTopLeft(abx, aby);
    final edgeBC = isTopLeft(cx - bx, cy - by);
    final edgeCA = isTopLeft(-acx, -acy);

    final minX = math.min(ax, math.min(bx, cx));
    final maxX = math.max(ax, math.max(bx, cx));
    final stamp = accepts == null ? 0 : ++_coverageStamp;
    final az = positions[3 * a + 2];
    final abz = positions[3 * b + 2] - az;
    final acz = positions[3 * c + 2] - az;

    for (var sample = 0; sample < 4; sample++) {
      final sx = _sampleX[sample], sy = _sampleY[sample];
      final left = math.max(0, (minX - sx).ceil());
      final right = math.min(size - 1, (maxX - sx).floor());
      if (left > right) continue;
      final top = math.max(startRow, (minY - sy).ceil());
      final bottom = math.min(endRow - 1, (maxY - sy).floor());
      for (var y = top; y <= bottom; y++) {
        final py = y + sy - ay;
        final bTerm = py * acx;
        final cTerm = abx * py;
        final row = (y - startRow) * size;
        for (var x = left; x <= right; x++) {
          final px = x + sx - ax;
          // Reject exterior samples before dividing for barycentric weights.
          final bNumerator = px * acy - bTerm;
          final cNumerator = cTerm - aby * px;
          if (winding > 0
              ? bNumerator < 0 || cNumerator < 0
              : bNumerator > 0 || cNumerator > 0) {
            continue;
          }
          final wb = bNumerator / det;
          final wc = cNumerator / det;
          final wa = 1 - (wb + wc);
          if (wa < 0 ||
              (wa == 0 && !edgeBC) ||
              (wb == 0 && !edgeCA) ||
              (wc == 0 && !edgeAB)) {
            continue;
          }
          final pixel = row + x;
          final index = pixel * 4 + sample;
          final z = az + wb * abz + wc * acz;
          if (z < depth[index]) continue;
          if (accepts != null) {
            final decision = _coverageDecisions[pixel];
            if (decision == -stamp) continue;
            if (decision != stamp) {
              final px = x + .5 - ax, py = y + .5 - ay;
              final centerB = (px * acy - py * acx) / det;
              final centerC = (abx * py - aby * px) / det;
              final centerDepth = az + centerB * abz + centerC * acz;
              final show =
                  accepts(index, id, centerDepth, a, b, c, centerB, centerC);
              _coverageDecisions[pixel] = show ? stamp : -stamp;
              if (!show) continue;
            }
          }
          depth[index] = z;
          triangle[index] = id;
        }
      }
    }
  }
}
