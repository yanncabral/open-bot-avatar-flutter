import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'dye_ramp.dart';
import 'fiber_texture.dart';
import 'fluffy_detail.dart';
import 'fluffy_lighting.dart';
import 'fluffy_raster.dart';
import 'fluffy_strands.dart';
import 'motion.dart';
import 'srgb.dart';

/// Renders the depth-tested coat into premultiplied RGBA bytes.
class FluffyFrame {
  FluffyFrame(this.geometry, {List<Uint8List>? rootMips})
      : _mips = rootMips ?? FiberTexture.rootMips;

  final FluffyStrands geometry;
  final List<Uint8List> _mips;
  static const _tuftScale = .42;

  Uint8List render(AvatarView view, Color color,
      {required int pixels,
      required double radius,
      required double scale,
      bool fineSockets = true,
      int startRow = 0,
      int? endRow,
      StrandSocketSampler? socket,
      SocketFibers? socketFibers,
      Color ink = avatarDefaultEyeColor}) {
    return renderSteps(view, color,
            pixels: pixels,
            radius: radius,
            scale: scale,
            fineSockets: fineSockets,
            startRow: startRow,
            endRow: endRow,
            socket: socket,
            socketFibers: socketFibers,
            ink: ink)
        .last!;
  }

  /// Yields between raster stages and shading bands, then yields the image.
  Iterable<Uint8List?> renderSteps(AvatarView view, Color color,
      {required int pixels,
      required double radius,
      required double scale,
      bool fineSockets = true,
      int startRow = 0,
      int? endRow,
      StrandSocketSampler? socket,
      SocketFibers? socketFibers,
      Color ink = avatarDefaultEyeColor}) sync* {
    final raster =
        FluffyRaster(pixels, radius, startRow: startRow, endRow: endRow);
    final lighting = FluffyLighting(color, DyeRamp(color));
    final detail = fluffyDetail(scale);
    final shells = detail.shells;
    final drawn = detail.drawnShells;
    final offsets = detail.fewerReads
        ? const [0.0, 1.4, -1.4, 3.0, -3.0]
        : const [0.0, 1.0, -1.0, 2.0, -2.0, 3.0, -3.0];

    CoatVertex capture(Float64List into) {
      return (i, nx, ny, nz, x, y, z, lx, ly, lz) {
        final at = i * 9;
        into[at] = nx;
        into[at + 1] = ny;
        into[at + 2] = nz;
        into[at + 3] = x;
        into[at + 4] = y;
        into[at + 5] = z;
        into[at + 6] = lx;
        into[at + 7] = ly;
        into[at + 8] = lz;
      };
    }

    final cy = math.cos(view.yaw), sy = math.sin(view.yaw);
    final cp = math.cos(view.pitch), sp = math.sin(view.pitch);
    final pixelWidth = 2 * radius / pixels;
    final mesh = geometry.mesh;
    ({StrandSocket eye, double pocket, double? fibers})? sampleEye(
        int sample, double z, int a, int b, int c, double wb, double wc,
        {required bool strand, Float32List? positions, Offset? pixelCenter}) {
      if (socket == null) return null;
      final root = a ~/ 8 * 8;
      final wa = 1 - wb - wc;
      double modelAttribute(int k) => strand
          ? mesh.roots[root + k]
          : wa * mesh.vertices[6 * a + k] +
              wb * mesh.vertices[6 * b + k] +
              wc * mesh.vertices[6 * c + k];
      final normalZ = modelAttribute(5);
      if (normalZ <= 0) return null;
      final nx = modelAttribute(3), ny = modelAttribute(4);
      final norm =
          math.max(.001, math.sqrt(nx * nx + ny * ny + normalZ * normalZ));
      final facing = normalZ / norm;
      if (facing < .03) return null;
      final point = pixelCenter ?? raster.samplePoint(sample, center: true);
      final model = geometry.center +
          Offset(cy * point.dx + sy * (sp * point.dy - cp * z),
              cp * point.dy + sp * z);
      final rootDepth = modelAttribute(2);
      final eye =
          socket(model, rootDepth, facing, withGradient: positions != null);
      if (eye == null) return null;
      if (positions == null) return (eye: eye, pocket: 0, fibers: null);
      // The shader computes pocket depth at each vertex, then interpolates
      // it. Taking the dot product after interpolating changes the crease
      // where a triangle crosses the curved lip of the socket.
      double pocketAt(int vertex) {
        final rootIndex = strand ? root : 6 * vertex;
        final source = strand ? mesh.roots : mesh.vertices;
        final x = positions[3 * vertex];
        final y = positions[3 * vertex + 1];
        final z = positions[3 * vertex + 2];
        final dx = source[rootIndex] -
            (geometry.center.dx + cy * x + sy * (sp * y - cp * z));
        final dy =
            source[rootIndex + 1] - (geometry.center.dy + cp * y + sp * z);
        final depth = source[rootIndex + 2];
        final dz = depth - (sy * x - cy * sp * y + cy * cp * z);
        final nx = source[rootIndex + 3];
        final ny = source[rootIndex + 4];
        final nz = source[rootIndex + 5];
        final length = math.max(.001, math.sqrt(nx * nx + ny * ny + nz * nz));
        final seat = math.max(.01, math.min(1.55, math.max(0.0, depth) * .40));
        return (dx * nx + dy * ny + dz * nz) / (length * seat);
      }

      final pocket = wa * pocketAt(a) + wb * pocketAt(b) + wc * pocketAt(c);
      double? fibers;
      if (socketFibers != null) {
        final ax = positions[a * 3], ay = positions[a * 3 + 1];
        final bx = positions[b * 3] - ax, by = positions[b * 3 + 1] - ay;
        final cx = positions[c * 3] - ax, cyEdge = positions[c * 3 + 1] - ay;
        final inverse = pixelWidth / (bx * cyEdge - by * cx);
        Offset gradient(double za, double zb, double zc) => Offset(
              ((zb - za) * cyEdge - (zc - za) * by) * inverse,
              (bx * (zc - za) - cx * (zb - za)) * inverse,
            );
        final projected = gradient(
            positions[a * 3 + 2], positions[b * 3 + 2], positions[c * 3 + 2]);
        final rootGradient = strand
            ? Offset.zero
            : gradient(mesh.vertices[a * 6 + 2], mesh.vertices[b * 6 + 2],
                mesh.vertices[c * 6 + 2]);
        fibers = socketFibers.sample(
            model.dx, model.dy, rootDepth, nx / norm, ny / norm, facing, (
          x: cy * pixelWidth - sy * cp * projected.dx,
          y: sp * projected.dx,
          z: rootGradient.dx
        ), (
          x: sy * (sp * pixelWidth - cp * projected.dy),
          y: cp * pixelWidth + sp * projected.dy,
          z: rootGradient.dy
        ));
      }
      return (eye: eye, pocket: pocket, fibers: fibers);
    }

    CoatCoverage? keepCoat({bool strand = false}) {
      if (socket == null) return null;
      return (sample, id, depth, a, b, c, wb, wc) {
        final section =
            sampleEye(sample, depth, a, b, c, wb, wc, strand: strand);
        final cutoff = strand ? .10 - .08 * mesh.roots[a ~/ 8 * 8 + 6] : .10;
        return section == null || section.eye.distance >= cutoff;
      };
    }

    final faces = mesh.indices.length ~/ 3;
    final bodyIndices = fineSockets ? mesh.bodyIndices : mesh.indices;
    final bodyFaces = bodyIndices.length ~/ 3;
    final lodsByTriangle = <int, Float64List>{};
    final lodBits = ByteData(4);
    final bodyVertices =
        fineSockets ? mesh.vertices.length ~/ 6 : mesh.coarseVertices;
    final bodyAttributes = Float64List(bodyVertices * 9);
    final shellAttributes = Float64List(mesh.coarseVertices * 9);
    final shellWinner = Int32List(pixels * raster.rows);
    final shellHeight = Float64List(pixels * raster.rows);
    final projected = geometry.projectSurfaces(view, shells, drawn,
        fineSockets: fineSockets,
        socket: socket,
        bodyVertex: capture(bodyAttributes),
        shellVertex: capture(shellAttributes));
    const faceBatch = 1024;
    for (var first = 0; first < bodyFaces; first += faceBatch) {
      yield null;
      raster.addSurface(projected.first, bodyIndices,
          firstFace: first, endFace: math.min(bodyFaces, first + faceBatch));
    }
    final keepShell = keepCoat();
    for (var i = 1; i <= drawn; i++) {
      final layer = projected[i];
      final cutoff = .21 + .59 * i / shells;
      bool accepts(int sample, int id, double depth, int a, int b, int c,
          double wb, double wc) {
        if (keepShell?.call(sample, id, depth, a, b, c, wb, wc) == false)
          return false;
        final ia = 9 * a, ib = 9 * b, ic = 9 * c;
        final wa = 1 - wb - wc;
        double at(int k) =>
            wa * shellAttributes[ia + k] +
            wb * shellAttributes[ib + k] +
            wc * shellAttributes[ic + k];
        final lods = lodsByTriangle.putIfAbsent(
            id,
            () => _brushLod(raster, layer, shellAttributes, a, b, c, ia, ib, ic,
                offsets, lodBits));
        final height =
            _height(at(3), at(4), at(5), at(6), at(7), at(8), lods, offsets);
        if (height < cutoff) return false;
        final pixel = sample ~/ 4;
        shellWinner[pixel] = id;
        shellHeight[pixel] = height;
        return true;
      }

      for (var first = 0; first < faces; first += faceBatch) {
        yield null;
        raster.addSurface(layer, mesh.indices,
            idOffset: bodyFaces + (i - 1) * faces,
            accepts: accepts,
            firstFace: first,
            endFace: math.min(faces, first + faceBatch));
      }
    }
    yield null;
    // Both vertices in a cross-section share the lighting attributes.
    final strands = geometry.strandCount(scale);
    final hair = Float64List(strands * 4 * 9);
    final hidden = Uint8List(strands);
    final occlusionTest = raster.occlusionTest();
    bool hideStrand(int root, double x, double y, double z, double reach) {
      if (!occlusionTest(x, y, z, reach)) return false;
      hidden[root] = 1;
      return true;
    }

    final hairMesh = Float32List(strands * 24);
    final shadeSection = capture(hair);
    final keepStrand = keepCoat(strand: true);
    const strandBatch = 4096;
    for (var first = 0; first < strands; first += strandBatch) {
      final end = math.min(strands, first + strandBatch);
      yield null;
      geometry.projectInto(hairMesh, view, scale,
          firstStrand: first,
          endStrand: end,
          socket: socket,
          shadeSection: shadeSection,
          occluded: hideStrand);
      yield null;
      raster.addStrands(hairMesh,
          accepts: keepStrand,
          hidden: hidden,
          firstStrand: first,
          endStrand: end);
    }
    yield null;
    final pixelsRgba = Uint8List(pixels * raster.rows * 4);
    final band = pixels * 4 * 8;
    for (var pixel = 0; pixel < pixelsRgba.length; pixel += 4) {
      if (pixel > 0 && pixel % band == 0) yield null;
      var red = 0, green = 0, blue = 0, coverage = 0;
      if (raster.triangle[pixel] == -1 &&
          raster.triangle[pixel + 1] == -1 &&
          raster.triangle[pixel + 2] == -1 &&
          raster.triangle[pixel + 3] == -1) continue;
      var shaded = 0;
      final point = raster.samplePoint(pixel, center: true);
      for (var sample = 0; sample < 4; sample++) {
        final bit = 1 << sample;
        if (shaded & bit != 0) continue;
        final s = pixel + sample;
        final id = raster.triangle[s];
        if (id == -1) continue;
        var samples = 1;
        for (var other = sample + 1; other < 4; other++) {
          if (raster.triangle[pixel + other] == id) {
            shaded |= 1 << other;
            samples++;
          }
        }
        final int a, b, c;
        final Float64List attributes;
        final double layer;
        final Float32List positions;
        if (id >= 0) {
          a = id;
          b = a + 1;
          c = a + 2;
          attributes = hair;
          positions = hairMesh;
          layer = 0;
        } else {
          final face = -2 - id;
          final fromBody = face < bodyFaces;
          final shell = fromBody ? 0 : 1 + (face - bodyFaces) ~/ faces;
          final index = (fromBody ? face : (face - bodyFaces) % faces) * 3;
          final indices = fromBody ? bodyIndices : mesh.indices;
          a = indices[index];
          b = indices[index + 1];
          c = indices[index + 2];
          attributes = fromBody ? bodyAttributes : shellAttributes;
          layer = shell / shells;
          positions = projected[shell];
        }
        final ax = raster.projectVertex(positions[a * 3]);
        final ay = raster.projectVertex(positions[a * 3 + 1]);
        final edgeBx = raster.projectVertex(positions[b * 3]) - ax;
        final edgeBy = raster.projectVertex(positions[b * 3 + 1]) - ay;
        final edgeCx = raster.projectVertex(positions[c * 3]) - ax;
        final edgeCy = raster.projectVertex(positions[c * 3 + 1]) - ay;
        final index = pixel ~/ 4;
        final row = startRow + index ~/ pixels;
        final column = index % pixels;
        final x = column + .5 - ax, y = row + .5 - ay;
        final det = edgeBx * edgeCy - edgeBy * edgeCx;
        final wb = (x * edgeCy - y * edgeCx) / det;
        final wc = (edgeBx * y - edgeBy * x) / det;
        final wa = 1 - wb - wc;
        final strand = id < 0
            ? null
            : (
                tip: (wa * (a % 8 ~/ 2) +
                        wb * (b % 8 ~/ 2) +
                        wc * (c % 8 ~/ 2)) /
                    3,
                across: (a.isEven ? -1 : 1) * (1 - 2 * wb),
                variation: mesh.roots[a ~/ 8 * 8 + 6],
              );
        final ia = id >= 0 ? 9 * (a ~/ 2) : 9 * a;
        final ib = id >= 0 ? 9 * (b ~/ 2) : 9 * b;
        final ic = id >= 0 ? 9 * (c ~/ 2) : 9 * c;
        double attribute(int k) =>
            wa * attributes[ia + k] +
            wb * attributes[ib + k] +
            wc * attributes[ic + k];

        final nx = attribute(0), ny = attribute(1), nz = attribute(2);
        final socketSample = socket == null
            ? null
            : sampleEye(
                s,
                wa * positions[a * 3 + 2] +
                    wb * positions[b * 3 + 2] +
                    wc * positions[c * 3 + 2],
                a,
                b,
                c,
                wb,
                wc,
                strand: id >= 0,
                positions: positions,
                pixelCenter: point,
              );
        final eye = socketSample?.eye;
        final pocket = socketSample?.pocket ?? 0;
        final d = eye?.distance ?? 4.0;
        final outward = eye?.outward ?? Offset.zero;
        final upper = (.96 * outward.dx - .28 * outward.dy);
        final buried = _smooth(-.12, .82, pocket);
        final lods = lodsByTriangle.putIfAbsent(
            id,
            () => _brushLod(raster, positions, attributes, a, b, c, ia, ib, ic,
                offsets, lodBits));
        final height = shellWinner[pixel ~/ 4] == id && id < -1
            ? shellHeight[pixel ~/ 4]
            : _height(attribute(3), attribute(4), attribute(5), attribute(6),
                attribute(7), attribute(8), lods, offsets);
        final fibers = socketSample?.fibers ?? height;
        final crease =
            (1 - _smooth(-.12, 1.65 + 1.30 * upper + .6 * (fibers - .5), d)) *
                (.24 + .76 * buried);
        final gathered =
            (.22 - .52 * outward.dx + 1.14 * outward.dy).clamp(0.0, 1.22);
        final lip = _smooth(.03, .49, d) * (1 - _smooth(1.10, 3.65, d));
        var (r, g, bColor) = lighting.shade(
            nx: nx,
            ny: ny,
            nz: nz,
            height: height,
            layer: layer,
            strand: strand,
            crease: crease,
            pileRelief: strand == null
                ? 0
                : ((strand.tip - .46) * .16 + (fibers - .48) * .11) *
                    (1 - _smooth(1.5, 3.65, d)),
            upper: upper,
            contact: (1 - _smooth(-.04, .38, d)) * (.35 + .65 * buried),
            lipLight: (.14 + .22 * fibers) *
                gathered *
                lip *
                (.40 + .60 * (eye?.openness ?? 0)));
        if (id < 0 && layer == 0 && eye != null && d < 3.7) {
          final curve = eye.local * .94;
          final dome = math.sqrt(math.max(.02, 1 - curve.distanceSquared));
          final norm = math.sqrt(curve.distanceSquared + dome * dome);
          final bx = (cy * curve.dx + sy * dome) / norm;
          final by =
              (sy * sp * curve.dx + cp * curve.dy - cy * sp * dome) / norm;
          final bz =
              (-sy * cp * curve.dx + sp * curve.dy + cy * cp * dome) / norm;
          final keyY = by + .865, fillY = by + .195;
          final key = Offset((bx - .59 - .76 * keyY) / .55, keyY / .70);
          final fill = Offset((bx - .61 - .37 * fillY) / .47, fillY / 1.01);
          final strip = .38 * math.exp(-key.distanceSquared);
          final side = .13 * math.exp(-fill.distanceSquared);
          final bounce = .003 + .018 * math.pow(1 - bz.clamp(0.0, 1.0), 1.6);
          final inkValue = math.max(ink.r, math.max(ink.g, ink.b));
          final bead = math.sqrt(inkValue) * (.40 + .24 * bz + .24 * inkValue);
          final reflection = _smooth(-.12, .55, -d);
          // Match the fragment shader's fwidth using the adjacent fragments
          // in the same 2x2 quad, extrapolating this triangle at their centers.
          double distanceAt(Offset shift) {
            final u = wb + (shift.dx * edgeCy - shift.dy * edgeCx) / det;
            final v = wc + (edgeBx * shift.dy - edgeBy * shift.dx) / det;
            final z = (1 - u - v) * positions[a * 3 + 2] +
                u * positions[b * 3 + 2] +
                v * positions[c * 3 + 2];
            return sampleEye(s, z, a, b, c, u, v,
                        strand: false, pixelCenter: point + shift * pixelWidth)
                    ?.eye
                    .distance ??
                3.8;
          }

          final dx = column.isEven ? 1.0 : -1.0;
          final dy = (pixels - 1 - row).isEven ? -1.0 : 1.0;
          final aa = math.max(
              .15,
              (distanceAt(Offset(dx, 0)) - d).abs() +
                  (distanceAt(Offset(0, dy)) - d).abs());
          final blend = 1 - ink.a * (1 - _smooth(-aa / 2, aa / 2, d));
          double channel(double pigment, double inkChannel, double coat) {
            final eyeColor = inkChannel * bead +
                pigment * bounce +
                ((.72 + .28 * pigment) * strip + (.28 + .72 * pigment) * side) *
                    reflection;
            return (eyeColor * (1 - blend) + coat * blend).clamp(0.0, 1.0);
          }

          r = channel(color.r, ink.r, r);
          g = channel(color.g, ink.g, g);
          bColor = channel(color.b, ink.b, bColor);
        }
        // WebGL stores each covered sample in RGBA8 before resolving MSAA.
        red += (r * 255).round() * samples;
        green += (g * 255).round() * samples;
        blue += (bColor * 255).round() * samples;
        coverage += samples;
      }
      if (coverage == 0) continue;
      pixelsRgba[pixel] = (red / 4).round();
      pixelsRgba[pixel + 1] = (green / 4).round();
      pixelsRgba[pixel + 2] = (blue / 4).round();
      pixelsRgba[pixel + 3] = (255 * coverage / 4).round();
    }
    yield pixelsRgba;
  }

  // The shader's texture footprint follows gradients in model-space pile
  // coordinates. A steep face compresses more texels into a screen pixel.
  static Float64List _brushLod(
      FluffyRaster raster,
      Float32List positions,
      Float64List attributes,
      int a,
      int b,
      int c,
      int ia,
      int ib,
      int ic,
      List<double> offsets,
      ByteData lodBits) {
    final ax = raster.projectVertex(positions[a * 3]);
    final ay = raster.projectVertex(positions[a * 3 + 1]);
    final bx = raster.projectVertex(positions[b * 3]) - ax;
    final by = raster.projectVertex(positions[b * 3 + 1]) - ay;
    final cx = raster.projectVertex(positions[c * 3]) - ax;
    final cy = raster.projectVertex(positions[c * 3 + 1]) - ay;
    final det = bx * cy - by * cx;
    const pileScale = 64 / 15;
    const leanScale = 64 * .019;
    final inverse = 1 / det;
    final px = <double>[], py = <double>[];
    final lx = <double>[], ly = <double>[];
    for (var k = 3; k < 6; k++) {
      final pileB = (attributes[ib + k] - attributes[ia + k]) * pileScale;
      final pileC = (attributes[ic + k] - attributes[ia + k]) * pileScale;
      final leanB =
          (attributes[ib + k + 3] - attributes[ia + k + 3]) * leanScale;
      final leanC =
          (attributes[ic + k + 3] - attributes[ia + k + 3]) * leanScale;
      px.add((pileB * cy - pileC * by) * inverse);
      py.add((pileC * bx - pileB * cx) * inverse);
      lx.add((leanB * cy - leanC * by) * inverse);
      ly.add((leanC * bx - leanB * cx) * inverse);
    }
    // SwiftShader estimates log2 of the texture footprint from its IEEE 754
    // exponent and mantissa. Use the same approximation at each brush tap.
    double mipLevel(double squaredDensity) {
      lodBits.setFloat32(0, squaredDensity * squaredDensity);
      final log = (lodBits.getInt32(0) - 0x3f800000) / (4 * (1 << 23));
      return log.clamp(0.0, 6.0);
    }

    final levels = Float64List(offsets.length + 1);
    for (final (index, offset) in offsets.indexed) {
      var dx2 = 0.0, dy2 = 0.0;
      for (var axis = 0; axis < 3; axis++) {
        final dx = px[axis] + offset * lx[axis];
        final dy = py[axis] + offset * ly[axis];
        dx2 += dx * dx;
        dy2 += dy * dy;
      }
      final squaredDensity = math.max(dx2, dy2);
      levels[index] = mipLevel(squaredDensity);
      if (index == 0) {
        levels.last = mipLevel(squaredDensity * _tuftScale * _tuftScale);
      }
    }
    return levels;
  }

  static double _smooth(double low, double high, double value) {
    final t = ((value - low) / (high - low)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  double _height(double x, double y, double z, double lx, double ly, double lz,
      Float64List lods, List<double> offsets) {
    final px = x / 15, py = y / 15, pz = z / 15;
    final dx = lx * .019, dy = ly * .019, dz = lz * .019;
    final tuft = lods.last;
    final tuftLow = tuft.floor();
    double roots(int index) {
      final lod = lods[index];
      final low = lod.floor(), ratio = lod - low;
      final offset = offsets[index];
      return _blendMips(
          px + dx * offset, py + dy * offset, pz + dz * offset, low, ratio);
    }

    var locks = 4 * roots(0);
    if (offsets.length == 5) {
      locks += 5 * (roots(1) + roots(2)) + roots(3) + roots(4);
    } else {
      for (var i = 0; i < 3; i++) {
        locks += (3 - i) * (roots(1 + 2 * i) + roots(2 + 2 * i));
      }
    }
    return (.5 +
            1.65 * (locks / 16 - .5) +
            .16 *
                (_blendMips(px * _tuftScale, py * _tuftScale, pz * _tuftScale,
                        tuftLow, tuft - tuftLow) -
                    .5))
        .clamp(0.0, 1.0);
  }

  double _blendMips(double x, double y, double z, int level, double mix) {
    final a = _volumeRead(x, y, z, level);
    return mix == 0 ? a : a + mix * (_volumeRead(x, y, z, level + 1) - a);
  }

  double _volumeRead(double x, double y, double z, int level) {
    final mip = _mips[level];
    if (level == 6) return mip[0] / 255;
    final side = 64 >> level;
    final mask = side - 1;
    final px = x * side - .5, py = y * side - .5, pz = z * side - .5;
    final ix = px.floor(), iy = py.floor(), iz = pz.floor();
    final fx = px - ix, fy = py - iy, fz = pz - iz;
    final x0 = ix & mask, x1 = (ix + 1) & mask;
    final y0 = (iy & mask) * side, y1 = ((iy + 1) & mask) * side;
    final z0 = (iz & mask) * side * side, z1 = ((iz + 1) & mask) * side * side;
    double sampleLine(int row) {
      final first = mip[row + x0];
      return first + (mip[row + x1] - first) * fx;
    }

    final a = sampleLine(z0 + y0), b = sampleLine(z0 + y1);
    final c = sampleLine(z1 + y0), d = sampleLine(z1 + y1);
    final lower = a + (b - a) * fy;
    final upper = c + (d - c) * fy;
    return (lower + (upper - lower) * fz) / 255;
  }
}
