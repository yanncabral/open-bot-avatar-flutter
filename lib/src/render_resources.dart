import 'dart:async';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/foundation.dart' show kIsWeb;

typedef RenderLoadResult<T> = (T?, Object?, StackTrace?);

// Share engine work across callers without letting an error escape into the
// root zone or leaving callers in other error zones waiting for it.
Future<RenderLoadResult<T>> loadInRenderZone<T>(Future<T> Function() load) =>
    Zone.root.run(() async {
      try {
        return (await load(), null, null);
      } catch (error, stack) {
        return (null, error, stack);
      }
    });

Future<Image> decodeRenderPixels(Uint8List pixels, int width, int height,
    {bool premultiplied = false}) async {
  if (kIsWeb && premultiplied) {
    // The web engine premultiplies RGBA input to ImageDescriptor.raw.
    // Supply straight RGB so it does not darken partially covered pixels.
    pixels = Uint8List.fromList(pixels);
    for (var i = 0; i < pixels.length; i += 4) {
      final alpha = pixels[i + 3];
      if (alpha == 0 || alpha == 255) continue;
      for (var channel = i; channel < i + 3; channel++) {
        pixels[channel] =
            ((pixels[channel] * 255 + alpha ~/ 2) ~/ alpha).clamp(0, 255);
      }
    }
  }
  final buffer = await ImmutableBuffer.fromUint8List(pixels);
  ImageDescriptor? descriptor;
  Codec? codec;
  try {
    descriptor = ImageDescriptor.raw(buffer,
        width: width, height: height, pixelFormat: PixelFormat.rgba8888);
    codec = await descriptor.instantiateCodec();
    return (await codec.getNextFrame()).image;
  } finally {
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}
