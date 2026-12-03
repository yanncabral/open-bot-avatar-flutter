import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'render_resources.dart';

/// Packs the repeating root volume and its mip levels in an opaque texture.
class FiberTexture {
  FiberTexture._();

  static const side = 512;
  // The tile is process-wide. Keep its engine callback independent of the
  // zone of whichever widget or offscreen export requests it first.
  static Future<RenderLoadResult<SocketFibers>>? _socket;
  static Future<RenderLoadResult<Image>>? _image;

  static Future<SocketFibers> get socket async {
    final pending = _socket ??= loadInRenderZone(_buildSocketTile);
    final (tile, error, stack) = await pending;
    if (tile != null) return tile;
    if (identical(_socket, pending)) _socket = null;
    Error.throwWithStackTrace(error!, stack!);
  }

  static Future<Image> get image async {
    final pending = _image ??= loadInRenderZone(_decode);
    final (texture, error, stack) = await pending;
    if (texture != null) return texture;
    if (identical(_image, pending)) _image = null;
    Error.throwWithStackTrace(error!, stack!);
  }

  static Future<Image> _decode() async {
    final pixels = atlas();
    final tile = (await socket).levels.first;
    for (var y = 0; y < 128; y++) {
      for (var x = 0; x < 128; x++) {
        pixels[((384 + y) * side + 384 + x) * 4 + 1] = tile[y * 128 + x];
      }
    }
    return decodeRenderPixels(pixels, side, side);
  }

  // The reference tile repeats across the seams of each planar projection.
  static Future<SocketFibers> _buildSocketTile() async {
    const size = 128;
    const span = size * 1.0;
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawColor(const Color(0xff252525), BlendMode.src);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    var seed = 9213;
    double random() {
      seed = (seed * 1664525 + 1013904223).toUnsigned(32);
      return seed / 4294967296;
    }

    for (var i = 0; i < 1400; i++) {
      final x = span * random(), y = span * random();
      final angle = 2.4 * math.sin(y * math.pi / 32) +
          1.4 * math.cos(x * math.pi / 32) +
          (random() - .5) * 3.3;
      final direction = Offset.fromDirection(angle);
      final length = 3 + random() * 8;
      final curl = (random() - .5) * length;
      final gray = (55 + 200 * random()).round();
      paint
        ..color = Color.fromARGB(255, gray, gray, gray)
        ..strokeWidth = .8 + random() * 1.5;
      final end = direction * length;
      final control = end * .5 + Offset(-direction.dy, direction.dx) * curl;
      for (final ox in [-span, 0.0, span]) {
        for (final oy in [-span, 0.0, span]) {
          final start = Offset(x + ox, y + oy);
          if (start.dx < -12 ||
              start.dx > span + 12 ||
              start.dy < -12 ||
              start.dy > span + 12) continue;
          canvas.drawPath(
            Path()
              ..moveTo(start.dx, start.dy)
              ..quadraticBezierTo(start.dx + control.dx, start.dy + control.dy,
                  start.dx + end.dx, start.dy + end.dy),
            paint,
          );
        }
      }
    }

    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(size, size);
      try {
        final data = (await image.toByteData(format: ImageByteFormat.rawRgba))!;
        final tile = Uint8List(size * size);
        for (var i = 0; i < tile.length; i++) {
          tile[i] = data.getUint8(i * 4);
        }
        return SocketFibers(tile);
      } finally {
        image.dispose();
      }
    } finally {
      picture.dispose();
    }
  }

  // The CPU rasterizer and shader atlas use the same immutable mip chain.
  static final rootMips = List<Uint8List>.unmodifiable(_buildRootMips());

  static List<Uint8List> _buildRootMips() {
    final levels = <Uint8List>[];
    var seed = 73021;
    var volume = Uint8List(64 * 64 * 64);
    for (var i = 0; i < volume.length; i++) {
      // The product fits in the exact-integer range of a JavaScript double.
      seed = (seed * 1664525 + 1013904223).toUnsigned(32);
      volume[i] = seed >>> 24;
    }
    // Keep the source sum so upper mips average the original texels.
    var sums = Int32List.fromList(volume);
    var samples = 1;
    for (var n = 64; n >= 1; n ~/= 2) {
      levels.add(volume.asUnmodifiableView());
      if (n == 1) break;
      final half = n ~/ 2;
      final next = Uint8List(half * half * half);
      final nextSums = Int32List(next.length);
      samples *= 8;
      for (var z = 0; z < half; z++) {
        for (var y = 0; y < half; y++) {
          for (var x = 0; x < half; x++) {
            var sum = 0;
            for (var i = 0; i < 8; i++) {
              sum += sums[
                  ((2 * z + (i >> 2)) * n + 2 * y + ((i >> 1) & 1)) * n +
                      2 * x +
                      (i & 1)];
            }
            final index = (z * half + y) * half + x;
            nextSums[index] = sum;
            final value = sum ~/ samples;
            final remainder = sum % samples;
            // The reference R8 reduction resolves half values toward 128.
            next[index] = value +
                (2 * remainder > samples ||
                        (2 * remainder == samples && value < 128)
                    ? 1
                    : 0);
          }
        }
      }
      volume = next;
      sums = nextSums;
    }
    return levels;
  }

  static Uint8List atlas() {
    final rgba = Uint8List(side * side * 4);
    for (var i = 3; i < rgba.length; i += 4) {
      rgba[i] = 255;
    }
    for (var level = 0, n = 64; level < rootMips.length; level++, n ~/= 2) {
      final volume = rootMips[level];
      for (var z = 0; z < n; z++) {
        final left = z % 8 * n + (level > 2 ? 256 : 0);
        final top = z ~/ 8 * n + (level > 2 ? (level - 3) * 8 : 0);
        final channel = level > 2 ? 1 : level;
        for (var y = 0; y < n; y++) {
          for (var x = 0; x < n; x++) {
            rgba[((top + y) * side + left + x) * 4 + channel] =
                volume[(z * n + y) * n + x];
          }
        }
      }
    }
    return rgba;
  }
}

/// The repeating fiber tile and its mip levels for model-space socket shading.
class SocketFibers {
  SocketFibers(Uint8List tile) : levels = [tile] {
    for (var side = 128; side > 1; side ~/= 2) {
      final previous = levels.last;
      final half = side ~/ 2;
      final next = Uint8List(half * half);
      for (var y = 0; y < half; y++) {
        for (var x = 0; x < half; x++) {
          final a = 2 * (y * side + x);
          next[y * half + x] = (previous[a] +
                  previous[a + 1] +
                  previous[a + side] +
                  previous[a + side + 1] +
                  2) ~/
              4;
        }
      }
      levels.add(next);
    }
  }

  final List<Uint8List> levels;

  double sample(
      double x,
      double y,
      double z,
      double nx,
      double ny,
      double nz,
      ({double x, double y, double z}) dx,
      ({double x, double y, double z}) dy) {
    double read(
        double a, double b, double ax, double bx, double ay, double by) {
      // The tile repeats every 16 model units, or eight texels per unit.
      final footprint = 64 * math.max(ax * ax + bx * bx, ay * ay + by * by);
      if (footprint <= 1) {
        const side = 128;
        final tx = a * 8 - .5, ty = b * 8 - .5;
        final ix = tx.floor(), iy = ty.floor();
        final fx = tx - ix, fy = ty - iy;
        double texel(int x, int y) =>
            levels.first[(y & (side - 1)) * side + (x & (side - 1))] / 255;
        final top = texel(ix, iy) * (1 - fx) + texel(ix + 1, iy) * fx;
        final bottom =
            texel(ix, iy + 1) * (1 - fx) + texel(ix + 1, iy + 1) * fx;
        return top * (1 - fy) + bottom * fy;
      }
      final lod = (math.log(footprint) / (2 * math.ln2)).clamp(0.0, 7.0);
      final low = lod.floor();
      final fraction = lod - low;
      double nearest(int level) {
        final side = 128 >> level;
        final tx = (a * side / 16).floor() & (side - 1);
        final ty = (b * side / 16).floor() & (side - 1);
        return levels[level][ty * side + tx] / 255;
      }

      final base = nearest(low);
      return fraction == 0 ? base : base + fraction * (nearest(low + 1) - base);
    }

    double weight(double v) {
      final a = v.abs();
      return a * a * a * a * a;
    }

    final wx = weight(nx), wy = weight(ny), wz = weight(nz);
    return (wx * read(z, y, dx.z, dx.y, dy.z, dy.y) +
            wy * read(x, z, dx.x, dx.z, dy.x, dy.z) +
            wz * read(x, y, dx.x, dx.y, dy.x, dy.y)) /
        math.max(.00001, wx + wy + wz);
  }
}
