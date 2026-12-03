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

Future<Image> decodeRenderPixels(
    Uint8List pixels, int width, int height) async {
  if (kIsWeb) {
    // Decode directly into the renderer's premultiplied pixel format. The
    // web ImageDescriptor.raw path can return images backed by the browser
    // image codec that CanvasKit cannot draw.
    final image = Completer<Image>();
    decodeImageFromPixels(
        pixels, width, height, PixelFormat.rgba8888, image.complete);
    return image.future;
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
