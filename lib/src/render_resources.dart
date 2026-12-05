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

/// Owns a fitted bitmap independently of the untransformed material texture.
class FittedMaterialBitmapCache {
  ({Object key, Image image})? _frame;

  Image obtain(Object key, int side, void Function(Canvas) paint) {
    final previous = _frame;
    if (previous?.key == key) return previous!.image;

    final recorder = PictureRecorder();
    Picture? picture;
    try {
      paint(Canvas(recorder));
      picture = recorder.endRecording();
      final image = picture.toImageSync(side, side);
      previous?.image.dispose();
      _frame = (key: key, image: image);
      return image;
    } finally {
      (picture ?? recorder.endRecording()).dispose();
    }
  }

  void clear() {
    _frame?.image.dispose();
    _frame = null;
  }
}

// When Canvas2D must clip a transformed bitmap quad against its fitted
// viewport, the texture coordinates follow the snapped triangle vertices.
bool drawMaterialQuad(
    Canvas canvas, Image image, Rect bounds, Rect viewport, Paint paint,
    {double pixelRatio = 1}) {
  final matrix = canvas.getTransform();
  final a = matrix[0] * pixelRatio, b = matrix[1] * pixelRatio;
  final c = matrix[4] * pixelRatio, d = matrix[5] * pixelRatio;
  final e = matrix[12] * pixelRatio, f = matrix[13] * pixelRatio;
  final determinant = a * d - b * c;
  if (determinant.abs() < 1e-12) return false;
  // Image quads can turn a nearly vanished coat into a fully covered pixel.
  // Keep area coverage when the projected texture shrinks to a few pixels.
  final area = determinant.abs() * bounds.width * bounds.height;
  if (area < 5) {
    final shader = ImageShader(
        image,
        TileMode.clamp,
        TileMode.clamp,
        Float64List.fromList([
          bounds.width / image.width,
          0,
          0,
          0,
          0,
          bounds.height / image.height,
          0,
          0,
          0,
          0,
          1,
          0,
          bounds.left,
          bounds.top,
          0,
          1,
        ]),
        filterQuality: FilterQuality.low);
    try {
      canvas.drawRect(
          bounds,
          paint
            ..shader = shader
            ..isAntiAlias = true);
    } finally {
      shader.dispose();
    }
    return true;
  }
  // Canvas2D samples axis-aligned image rectangles without snapping their
  // texture coordinates, including when the rectangle crosses the viewport.
  if (b == 0 && c == 0) return false;
  Offset project(Offset point) =>
      Offset(a * point.dx + c * point.dy + e, b * point.dx + d * point.dy + f);
  Offset unproject(Offset point) {
    final x = point.dx - e, y = point.dy - f;
    return Offset((d * x - c * y) / determinant, (a * y - b * x) / determinant);
  }

  final clipInside = [
    viewport.topLeft,
    viewport.topRight,
    viewport.bottomLeft,
    viewport.bottomRight,
  ].every((point) {
    final p = unproject(point);
    return p.dx >= bounds.left &&
        p.dx <= bounds.right &&
        p.dy >= bounds.top &&
        p.dy <= bounds.bottom;
  });
  if (clipInside) return false;
  double snap(double value) => (value * 16).round() / 16;
  final projected = [
    bounds.topLeft,
    bounds.topRight,
    bounds.bottomLeft,
    bounds.bottomRight,
  ].map(project);
  final corners = [
    for (final p in projected) unproject(Offset(snap(p.dx), snap(p.dy))),
  ];
  final width = image.width.toDouble(), height = image.height.toDouble();
  final vertices = Vertices(VertexMode.triangleStrip, corners,
      textureCoordinates: [
        Offset.zero,
        Offset(width, 0),
        Offset(0, height),
        Offset(width, height)
      ]);
  final shader = ImageShader(image, TileMode.clamp, TileMode.clamp,
      Float64List.fromList([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]),
      filterQuality: FilterQuality.low);
  try {
    canvas.drawVertices(vertices, BlendMode.src, paint..shader = shader);
  } finally {
    vertices.dispose();
    shader.dispose();
  }
  return true;
}
