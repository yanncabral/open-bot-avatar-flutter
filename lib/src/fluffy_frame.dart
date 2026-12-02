import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'dye_ramp.dart';
import 'fiber_texture.dart';
import 'fluffy_lighting.dart';
import 'fluffy_raster.dart';
import 'fluffy_strands.dart';
import 'motion.dart';

/// Renders the depth-tested coat into a straight RGBA image.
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
      StrandSocketSampler? socket,
      Color ink = const Color(0xff151515)}) {
    final raster = FluffyRaster(pixels, radius);
    final lighting = FluffyLighting(color, DyeRamp(color));
    final detail = math.min(1.0, scale / 2.56);
    final shells = math.max(2, (5 * detail).ceil());
    final drawn = scale <= 2.56 ? shells - 1 : shells;
    final mip = math.log(128 * radius / (15 * pixels)) / math.ln2;

    CoatVertex capture(List<double> into, {Float32List? heights}) {
      return (i, nx, ny, nz, x, y, z, lx, ly, lz) {
        final height = _height(x, y, z, lx, ly, lz, mip, detail <= .5);
        into.addAll([nx, ny, nz, height]);
        if (heights != null) heights[i] = height;
      };
    }

    final cy = math.cos(view.yaw), sy = math.sin(view.yaw);
    final cp = math.cos(view.pitch), sp = math.sin(view.pitch);
    final pixelWidth = 2 * radius / pixels;
    final mesh = geometry.mesh;
    ({StrandSocket eye, double pocket})? sampleEye(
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
      if (!relief) return (eye: eye, pocket: 0);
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
      return (eye: eye, pocket: pocket);
    }

    CoatCoverage? keepCoat({bool strand = false}) {
      if (socket == null) return null;
      return (sample, depth, a, b, c, wb, wc) {
        final section =
            sampleEye(sample, depth, a, b, c, wb, wc, strand: strand);
        final cutoff = strand ? .10 - .08 * mesh.roots[a ~/ 8 * 8 + 6] : .10;
        return section == null || section.eye.distance >= cutoff;
      };
    }

    final faces = mesh.indices.length ~/ 3;
    final bodyFaces = mesh.bodyIndices.length ~/ 3;
    final bodyAttributes = <double>[];
    final shellAttributes = <double>[];
    final shellHeights = Float32List(mesh.coarseVertices);
    final projected = geometry.projectSurfaces(view, shells, drawn,
        socket: socket,
        bodyVertex: capture(bodyAttributes),
        shellVertex: capture(shellAttributes, heights: shellHeights));
    raster.addSurface(projected.first, mesh.bodyIndices);
    final keepShell = keepCoat();
    for (var i = 1; i <= drawn; i++) {
      raster.addSurface(projected[i], mesh.indices,
          idOffset: bodyFaces + (i - 1) * faces,
          heights: shellHeights,
          cutoff: .21 + .59 * i / shells,
          accepts: keepShell);
    }
    // Both vertices in a cross-section share the lighting attributes.
    final hair = Float64List(geometry.strandCount(scale) * 4 * 9);
    final hairMesh = geometry.project(view, scale, socket: socket,
        shadeSection: (i, nx, ny, nz, x, y, z, lx, ly, lz) {
      final at = i * 9;
      hair[at] = nx;
      hair[at + 1] = ny;
      hair[at + 2] = nz;
      hair[at + 3] = x;
      hair[at + 4] = y;
      hair[at + 5] = z;
      hair[at + 6] = lx;
      hair[at + 7] = ly;
      hair[at + 8] = lz;
    });
    raster.addStrands(hairMesh, accepts: keepCoat(strand: true));
    final hairHeights = Float64List(hair.length ~/ 9)
      ..fillRange(0, hair.length ~/ 9, -1);
    double hairHeight(int vertex) {
      final section = vertex ~/ 2;
      final cached = hairHeights[section];
      if (cached >= 0) return cached;
      final i = section * 9;
      return hairHeights[section] = _height(
          hair[i + 3],
          hair[i + 4],
          hair[i + 5],
          hair[i + 6],
          hair[i + 7],
          hair[i + 8],
          mip,
          detail <= .5);
    }

    final pixelsRgba = Uint8List(pixels * pixels * 4);
    for (var pixel = 0; pixel < pixelsRgba.length; pixel += 4) {
      var red = 0.0, green = 0.0, blue = 0.0, coverage = 0;
      final first = raster.triangle[pixel];
      final singleTriangle = first == raster.triangle[pixel + 1] &&
          first == raster.triangle[pixel + 2] &&
          first == raster.triangle[pixel + 3];
      if (singleTriangle && first == -1) continue;
      final sampleCount = singleTriangle ? 1 : 4;
      double atSample(Float32List values, int s) => singleTriangle
          ? (values[s] + values[s + 1] + values[s + 2] + values[s + 3]) / 4
          : values[s];
      for (var s = pixel; s < pixel + sampleCount; s++) {
        final id = raster.triangle[s];
        if (id == -1) continue;
        final int a, b, c;
        final List<double> attributes;
        final double layer;
        ({double tip, double across, double variation})? strand;
        final wb = atSample(raster.weightB, s),
            wc = atSample(raster.weightC, s);
        final wa = 1 - wb - wc;
        if (id >= 0) {
          a = id;
          b = a + 1;
          c = a + 2;
          attributes = hair;
          layer = 0;
          strand = (
            tip:
                (wa * (a % 8 ~/ 2) + wb * (b % 8 ~/ 2) + wc * (c % 8 ~/ 2)) / 3,
            across: (a.isEven ? -1 : 1) * (1 - 2 * wb),
            variation: mesh.roots[a ~/ 8 * 8 + 6],
          );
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
        }
        final ia = id >= 0 ? 9 * (a ~/ 2) : 4 * a;
        final ib = id >= 0 ? 9 * (b ~/ 2) : 4 * b;
        final ic = id >= 0 ? 9 * (c ~/ 2) : 4 * c;
        double attribute(int k) =>
            wa * attributes[ia + k] +
            wb * attributes[ib + k] +
            wc * attributes[ic + k];

        final nx = attribute(0), ny = attribute(1), nz = attribute(2);
        final socketSample = sampleEye(
            s, atSample(raster.depth, s), a, b, c, wb, wc,
            strand: id >= 0, relief: true, center: singleTriangle);
        final eye = socketSample?.eye;
        final pocket = socketSample?.pocket ?? 0;
        final d = eye?.distance ?? 4.0;
        final outward = eye?.outward ?? Offset.zero;
        final upper = (.96 * outward.dx - .28 * outward.dy);
        final buried = _smooth(-.12, .82, pocket);
        final height = id >= 0
            ? wa * hairHeight(a) + wb * hairHeight(b) + wc * hairHeight(c)
            : attribute(3);
        final crease =
            (1 - _smooth(-.12, 1.65 + 1.30 * upper + .6 * (height - .5), d)) *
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
                : ((strand.tip - .46) * .16 + (height - .48) * .11) *
                    (1 - _smooth(1.5, 3.65, d)),
            upper: upper,
            contact: (1 - _smooth(-.04, .38, d)) * (.35 + .65 * buried),
            lipLight: (.14 + .22 * height) *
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
        red += r;
        green += g;
        blue += bColor;
        coverage++;
      }
      if (coverage == 0) continue;
      pixelsRgba[pixel] = (255 * red / coverage).round();
      pixelsRgba[pixel + 1] = (255 * green / coverage).round();
      pixelsRgba[pixel + 2] = (255 * blue / coverage).round();
      pixelsRgba[pixel + 3] = (255 * coverage / sampleCount).round();
    }
    return pixelsRgba;
  }

  static double _smooth(double low, double high, double value) {
    final t = ((value - low) / (high - low)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  static double _height(double x, double y, double z, double lx, double ly,
      double lz, double lod, bool fewerReads) {
    double read(double offset, double scale, int level) {
      final side = 64 >> level;
      final mip = _mips[level];
      final mask = side - 1;
      final px = (x / 15 * scale + lx * offset * .019) * side - .5;
      final py = (y / 15 * scale + ly * offset * .019) * side - .5;
      final pz = (z / 15 * scale + lz * offset * .019) * side - .5;
      final ix = px.floor(), iy = py.floor(), iz = pz.floor();
      final fx = px - ix, fy = py - iy, fz = pz - iz;
      final x0 = ix & mask, x1 = (ix + 1) & mask;
      final y0 = (iy & mask) * side, y1 = ((iy + 1) & mask) * side;
      final z0 = (iz & mask) * side * side;
      final z1 = ((iz + 1) & mask) * side * side;
      double plane(int z) {
        final row0 = mip[z + y0 + x0] * (1 - fx) + mip[z + y0 + x1] * fx;
        final row1 = mip[z + y1 + x0] * (1 - fx) + mip[z + y1 + x1] * fx;
        return row0 * (1 - fy) + row1 * fy;
      }

      return (plane(z0) * (1 - fz) + plane(z1) * fz) / 255;
    }

    final pileLevel = lod.clamp(0.0, 6.0);
    final tuftLevel = (lod + _tuftLodOffset).clamp(0.0, 6.0);
    double blend(double offset, double scale, double level) {
      final low = level.floor();
      final fraction = level - low;
      final a = read(offset, scale, low);
      if (fraction == 0) return a;
      return a + fraction * (read(offset, scale, low + 1) - a);
    }

    double roots(double offset) => blend(offset, 1, pileLevel);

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
            .16 * (blend(0, .42, tuftLevel) - .5))
        .clamp(0.0, 1.0);
  }
}
