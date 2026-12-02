import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'dye_ramp.dart';
import 'fiber_texture.dart';
import 'fluffy_lighting.dart';
import 'fluffy_raster.dart';
import 'fluffy_strands.dart';
import 'motion.dart';

/// Renders the depth-tested coat into premultiplied RGBA bytes.
class FluffyFrame {
  FluffyFrame(this.geometry);

  final FluffyStrands geometry;
  static final _mips = _unpackMips();
  static final _tuftLodOffset = math.log(.42) / math.ln2;

  static List<Uint8List> _unpackMips() {
    final atlas = FiberTexture.atlas();
    return List.generate(7, (level) {
      final side = 64 >> level;
      final mip = Uint8List(side * side * side);
      for (var z = 0; z < side; z++) {
        final left = z % 8 * side + (level > 2 ? 256 : 0);
        final top = z ~/ 8 * side + (level > 2 ? (level - 3) * 8 : 0);
        final channel = level > 2 ? 1 : level;
        for (var y = 0; y < side; y++) {
          for (var x = 0; x < side; x++) {
            mip[(z * side + y) * side + x] =
                atlas[((top + y) * FiberTexture.side + left + x) * 4 + channel];
          }
        }
      }
      return mip;
    });
  }

  Uint8List render(AvatarView view, Color color,
      {required int pixels,
      required double radius,
      required double scale,
      int startRow = 0,
      int? endRow,
      StrandSocketSampler? socket,
      SocketFibers? socketFibers,
      Color ink = const Color(0xff151515)}) {
    final raster =
        FluffyRaster(pixels, radius, startRow: startRow, endRow: endRow);
    final lighting = FluffyLighting(color, DyeRamp(color));
    final detail = math.min(1.0, scale / 2.56);
    final shells = math.max(2, (5 * detail).ceil());
    final drawn = scale <= 2.56 ? shells - 1 : shells;
    final mip = math.log(128 * radius / (15 * pixels)) / math.ln2;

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
    final fiberLod = (math.log(8 * pixelWidth) / math.ln2).clamp(0.0, 7.0);
    final mesh = geometry.mesh;
    ({StrandSocket eye, double pocket, double? fibers})? sampleEye(
        int sample, double z, int a, int b, int c, double wb, double wc,
        {required bool strand, bool relief = false, bool center = false}) {
      if (socket == null) return null;
      final root = a ~/ 8 * 8;
      final wa = 1 - wb - wc;
      double modelAttribute(int k) => strand
          ? mesh.roots[root + k]
          : wa * mesh.vertices[6 * a + k] +
              wb * mesh.vertices[6 * b + k] +
              wc * mesh.vertices[6 * c + k];
      final normalZ = modelAttribute(5);
      if (normalZ < .03) return null;
      final point = raster.samplePoint(sample, center: center);
      final model = geometry.center +
          Offset(cy * point.dx + sy * (sp * point.dy - cp * z),
              cp * point.dy + sp * z);
      final rootDepth = modelAttribute(2);
      final eye = socket(model, rootDepth, normalZ);
      if (eye == null) return null;
      if (!relief) return (eye: eye, pocket: 0, fibers: null);
      final modelZ = sy * point.dx - cy * sp * point.dy + cy * cp * z;
      final nx = modelAttribute(3), ny = modelAttribute(4);
      final norm =
          math.max(.001, math.sqrt(nx * nx + ny * ny + normalZ * normalZ));
      final seat =
          math.max(.01, math.min(1.55, math.max(0.0, rootDepth) * .40));
      final pocket = ((modelAttribute(0) - model.dx) * nx +
              (modelAttribute(1) - model.dy) * ny +
              (rootDepth - modelZ) * normalZ) /
          (norm * seat);
      final fibers = socketFibers?.sample(model.dx, model.dy, rootDepth,
          nx / norm, ny / norm, normalZ / norm, fiberLod);
      return (eye: eye, pocket: pocket, fibers: fibers);
    }

    CoatCoverage? keepCoat({bool strand = false}) {
      if (socket == null) return null;
      return (sample, id, depth, a, b, c, wb, wc) {
        final section = sampleEye(sample, depth, a, b, c, wb, wc,
            strand: strand, center: true);
        final cutoff = strand ? .10 - .08 * mesh.roots[a ~/ 8 * 8 + 6] : .10;
        return section == null || section.eye.distance >= cutoff;
      };
    }

    final faces = mesh.indices.length ~/ 3;
    final bodyFaces = mesh.bodyIndices.length ~/ 3;
    final surfaceLods = Float64List(bodyFaces + drawn * faces)
      ..fillRange(0, bodyFaces + drawn * faces, double.nan);
    final bodyAttributes = Float64List(mesh.vertices.length ~/ 6 * 9);
    final shellAttributes = Float64List(mesh.coarseVertices * 9);
    final shellWinner = Int32List(pixels * raster.rows);
    final shellHeight = Float64List(pixels * raster.rows);
    final projected = geometry.projectSurfaces(view, shells, drawn,
        socket: socket,
        bodyVertex: capture(bodyAttributes),
        shellVertex: capture(shellAttributes));
    raster.addSurface(projected.first, mesh.bodyIndices);
    final keepShell = keepCoat();
    for (var i = 1; i <= drawn; i++) {
      final layer = projected[i];
      final cutoff = .21 + .59 * i / shells;
      raster.addSurface(layer, mesh.indices,
          idOffset: bodyFaces + (i - 1) * faces,
          accepts: (sample, id, depth, a, b, c, wb, wc) {
        if (keepShell?.call(sample, id, depth, a, b, c, wb, wc) == false)
          return false;
        final ia = 9 * a, ib = 9 * b, ic = 9 * c;
        final wa = 1 - wb - wc;
        double at(int k) =>
            wa * shellAttributes[ia + k] +
            wb * shellAttributes[ib + k] +
            wc * shellAttributes[ic + k];
        final index = -2 - id;
        var lod = surfaceLods[index];
        if (lod.isNaN) {
          lod = mip + _brushLod(layer, shellAttributes, a, b, c, ia, ib, ic);
          surfaceLods[index] = lod;
        }
        final height = _height(
            at(3), at(4), at(5), at(6), at(7), at(8), lod, detail <= .5);
        if (height < cutoff) return false;
        final pixel = sample ~/ 4;
        shellWinner[pixel] = id;
        shellHeight[pixel] = height;
        return true;
      });
    }
    // Both vertices in a cross-section share the lighting attributes.
    final strands = geometry.strandCount(scale);
    final hair = Float64List(strands * 4 * 9);
    final hidden = Uint8List(strands);
    final occlusionTest = raster.occlusionTest();
    final hairMesh = geometry.project(view, scale, socket: socket,
        occluded: (root, x, y, z, reach) {
      if (!occlusionTest(x, y, z, reach)) return false;
      hidden[root] = 1;
      return true;
    }, shadeSection: capture(hair));
    raster.addStrands(hairMesh,
        accepts: keepCoat(strand: true), hidden: hidden);
    final strandLods = Float64List(hairMesh.length ~/ 3)
      ..fillRange(0, hairMesh.length ~/ 3, double.nan);
    final pixelsRgba = Uint8List(pixels * raster.rows * 4);
    for (var pixel = 0; pixel < pixelsRgba.length; pixel += 4) {
      var red = 0.0, green = 0.0, blue = 0.0, coverage = 0;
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
          final indices = fromBody ? mesh.bodyIndices : mesh.indices;
          a = indices[index];
          b = indices[index + 1];
          c = indices[index + 2];
          attributes = fromBody ? bodyAttributes : shellAttributes;
          layer = shell / shells;
          positions = projected[shell];
        }
        final ax = positions[a * 3], ay = positions[a * 3 + 1];
        final bx = positions[b * 3] - ax, by = positions[b * 3 + 1] - ay;
        final cx = positions[c * 3] - ax, cy = positions[c * 3 + 1] - ay;
        final x = point.dx - ax, y = point.dy - ay;
        final det = bx * cy - by * cx;
        final wb = (x * cy - y * cx) / det;
        final wc = (bx * y - by * x) / det;
        final wa = 1 - wb - wc;
        final depth = wa * positions[a * 3 + 2] +
            wb * positions[b * 3 + 2] +
            wc * positions[c * 3 + 2];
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
        final socketSample = sampleEye(s, depth, a, b, c, wb, wc,
            strand: id >= 0, relief: true, center: true);
        final eye = socketSample?.eye;
        final pocket = socketSample?.pocket ?? 0;
        final d = eye?.distance ?? 4.0;
        final outward = eye?.outward ?? Offset.zero;
        final upper = (.96 * outward.dx - .28 * outward.dy);
        final buried = _smooth(-.12, .82, pocket);
        final lods = id >= 0 ? strandLods : surfaceLods;
        final lodIndex = id >= 0 ? id : -2 - id;
        var lod = lods[lodIndex];
        if (lod.isNaN) {
          lod = mip + _brushLod(positions, attributes, a, b, c, ia, ib, ic);
          lods[lodIndex] = lod;
        }
        final height = shellWinner[pixel ~/ 4] == id && id < -1
            ? shellHeight[pixel ~/ 4]
            : _height(attribute(3), attribute(4), attribute(5), attribute(6),
                attribute(7), attribute(8), lod, detail <= .5);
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
        if (id < 0 && layer == 0 && eye != null) {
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
          final blend =
              1 - ink.a * (1 - _smooth(-pixelWidth / 2, pixelWidth / 2, d));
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
        red += r * samples;
        green += g * samples;
        blue += bColor * samples;
        coverage += samples;
      }
      if (coverage == 0) continue;
      pixelsRgba[pixel] = (255 * red / 4).round();
      pixelsRgba[pixel + 1] = (255 * green / 4).round();
      pixelsRgba[pixel + 2] = (255 * blue / 4).round();
      pixelsRgba[pixel + 3] = (255 * coverage / 4).round();
    }
    return pixelsRgba;
  }

  // The shader's texture footprint follows gradients in model-space pile
  // coordinates. A steep face compresses more texels into a screen pixel.
  static double _brushLod(Float32List positions, Float64List attributes, int a,
      int b, int c, int ia, int ib, int ic) {
    final ax = positions[a * 3], ay = positions[a * 3 + 1];
    final bx = positions[b * 3] - ax, by = positions[b * 3 + 1] - ay;
    final cx = positions[c * 3] - ax, cy = positions[c * 3 + 1] - ay;
    final det = bx * cy - by * cx;
    if (det.abs() < 1e-12) return 0;
    var dx2 = 0.0, dy2 = 0.0;
    for (var k = 3; k < 6; k++) {
      final db = attributes[ib + k] - attributes[ia + k];
      final dc = attributes[ic + k] - attributes[ia + k];
      final dx = (db * cy - dc * by) / det;
      final dy = (dc * bx - db * cx) / det;
      dx2 += dx * dx;
      dy2 += dy * dy;
    }
    return math.log(math.max(1e-12, math.max(dx2, dy2))) / (2 * math.ln2);
  }

  static double _smooth(double low, double high, double value) {
    final t = ((value - low) / (high - low)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  static double _height(double x, double y, double z, double lx, double ly,
      double lz, double lod, bool fewerReads) {
    final px = x / 15, py = y / 15, pz = z / 15;
    final dx = lx * .019, dy = ly * .019, dz = lz * .019;
    final pile = lod.clamp(0.0, 6.0);
    final low = pile.floor(), ratio = pile - low;
    final tuft = (lod + _tuftLodOffset).clamp(0.0, 6.0);
    final tuftLow = tuft.floor();
    double roots(double offset) => _blendMips(
        px + dx * offset, py + dy * offset, pz + dz * offset, low, ratio);

    var locks = 4 * roots(0);
    if (fewerReads) {
      locks += 5 * (roots(1.4) + roots(-1.4)) + roots(3) + roots(-3);
    } else {
      for (var i = 1; i <= 3; i++) {
        locks += (4 - i) * (roots(i.toDouble()) + roots(-i.toDouble()));
      }
    }
    return (.5 +
            1.65 * (locks / 16 - .5) +
            .16 *
                (_blendMips(
                        px * .42, py * .42, pz * .42, tuftLow, tuft - tuftLow) -
                    .5))
        .clamp(0.0, 1.0);
  }

  static double _blendMips(
      double x, double y, double z, int level, double mix) {
    final a = _volumeRead(x, y, z, level);
    return mix == 0 ? a : a + mix * (_volumeRead(x, y, z, level + 1) - a);
  }

  static double _volumeRead(double x, double y, double z, int level) {
    final side = 64 >> level;
    final mip = _mips[level];
    final mask = side - 1;
    final px = x * side - .5, py = y * side - .5, pz = z * side - .5;
    final ix = px.floor(), iy = py.floor(), iz = pz.floor();
    final fx = px - ix, fy = py - iy, fz = pz - iz;
    final x0 = ix & mask, x1 = (ix + 1) & mask;
    final y0 = (iy & mask) * side, y1 = ((iy + 1) & mask) * side;
    final z0 = (iz & mask) * side * side, z1 = ((iz + 1) & mask) * side * side;
    final a = mip[z0 + y0 + x0] * (1 - fx) + mip[z0 + y0 + x1] * fx;
    final b = mip[z0 + y1 + x0] * (1 - fx) + mip[z0 + y1 + x1] * fx;
    final c = mip[z1 + y0 + x0] * (1 - fx) + mip[z1 + y0 + x1] * fx;
    final d = mip[z1 + y1 + x0] * (1 - fx) + mip[z1 + y1 + x1] * fx;
    final lower = a * (1 - fy) + b * fy;
    final upper = c * (1 - fy) + d * fy;
    return (lower * (1 - fz) + upper * fz) / 255;
  }
}
