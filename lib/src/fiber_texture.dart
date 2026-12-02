import 'dart:async';
import 'dart:typed_data';
import 'dart:ui';

/// Packs the reference repeating root volume and its first two mip levels in
/// an opaque texture. Each level occupies its own color channel.
class FiberTexture {
  FiberTexture._();

  static const side = 512;
  static Future<Image>? _image;

  static Future<Image> get image => _image ??= _decode();

  static Future<Image> _decode() {
    final result = Completer<Image>();
    decodeImageFromPixels(
        atlas(), side, side, PixelFormat.rgba8888, result.complete);
    return result.future;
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
    for (var level = 0, n = 64; level < 3; level++, n ~/= 2) {
      for (var z = 0; z < n; z++) {
        final left = z % 8 * n;
        final top = z ~/ 8 * n;
        for (var y = 0; y < n; y++) {
          for (var x = 0; x < n; x++) {
            rgba[((top + y) * side + left + x) * 4 + level] =
                volume[(z * n + y) * n + x];
          }
        }
      }
      if (level == 2) break;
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
