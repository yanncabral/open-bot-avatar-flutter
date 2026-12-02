import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

/// Packs the repeating root volume and its mip levels in an opaque texture.
class FiberTexture {
  FiberTexture._();

  static const side = 512;
  static Future<Image>? _image;

  static Future<Image> get image => _image ??= _decode();

  static Future<Image> _decode() async {
    final pixels = atlas();
    final tile = await _socketTile();
    for (var y = 0; y < 128; y++) {
      for (var x = 0; x < 128; x++) {
        pixels[((384 + y) * side + 384 + x) * 4 + 1] =
            tile.getUint8((y * 128 + x) * 4);
      }
    }
    final result = Completer<Image>();
    decodeImageFromPixels(
        pixels, side, side, PixelFormat.rgba8888, result.complete);
    return result.future;
  }

  // The reference tile repeats across the seams of each planar projection.
  static Future<ByteData> _socketTile() async {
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
        return (await image.toByteData(format: ImageByteFormat.rawRgba))!;
      } finally {
        image.dispose();
      }
    } finally {
      picture.dispose();
    }
  }

  static Uint8List atlas() {
    final rgba = Uint8List(side * side * 4);
    for (var i = 3; i < rgba.length; i += 4) {
      rgba[i] = 255;
    }
    var seed = 73021;
    var volume = Uint8List(64 * 64 * 64);
    for (var i = 0; i < volume.length; i++) {
      // The product fits in the exact-integer range of a JavaScript double.
      seed = (seed * 1664525 + 1013904223).toUnsigned(32);
      volume[i] = seed >>> 24;
    }
    for (var level = 0, n = 64; level <= 6; level++, n ~/= 2) {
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
      if (n == 1) break;
      final half = n ~/ 2;
      final next = Uint8List(half * half * half);
      for (var z = 0; z < half; z++) {
        for (var y = 0; y < half; y++) {
          for (var x = 0; x < half; x++) {
            var sum = 0;
            for (var i = 0; i < 8; i++) {
              sum += volume[
                  ((2 * z + (i >> 2)) * n + 2 * y + ((i >> 1) & 1)) * n +
                      2 * x +
                      (i & 1)];
            }
            next[(z * half + y) * half + x] = (sum + 4) ~/ 8;
          }
        }
      }
      volume = next;
    }
    return rgba;
  }
}
