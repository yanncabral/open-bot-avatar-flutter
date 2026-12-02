import 'dart:async';
import 'dart:typed_data';
import 'dart:ui';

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
