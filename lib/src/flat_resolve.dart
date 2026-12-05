import 'dart:ui';

import 'package:flutter/foundation.dart' show kIsWeb;

import 'render_resources.dart';

/// Resolves the flat body using the reference Canvas's rotated sample grid.
class FlatBodyResolver {
  FlatBodyResolver._(this._program);

  final FragmentProgram _program;
  static Future<RenderLoadResult<FlatBodyResolver>>? _pending;
  static const _asset = 'shaders/flat_resolve.frag';

  static Future<FlatBodyResolver?> load() async {
    final pending = _pending ??= loadInRenderZone(_load);
    final (resolver, _, _) = await pending;
    if (resolver == null && identical(_pending, pending)) _pending = null;
    return resolver;
  }

  static Future<FlatBodyResolver> _load() async {
    try {
      return FlatBodyResolver._(
          await FragmentProgram.fromAsset('packages/open_bot_avatar/$_asset'));
    } on Exception {
      return FlatBodyResolver._(await FragmentProgram.fromAsset(_asset));
    }
  }

  static Rect? pixelBounds(Rect extent, double density, Offset pixelPhase) {
    final pixels = Rect.fromLTRB(extent.left * density, extent.top * density,
            extent.right * density, extent.bottom * density)
        .shift(pixelPhase);
    if (!pixels.isFinite || pixels.isEmpty || density <= 0) return null;
    // Leave a transparent border and keep the two-by-two atlas within a
    // portable texture size even for very large images or custom poses.
    final bounds = Rect.fromLTRB(
      pixels.left.floorToDouble() - 1,
      pixels.top.floorToDouble() - 1,
      pixels.right.ceilToDouble() + 1,
      pixels.bottom.ceilToDouble() + 1,
    );
    return bounds.width <= 2048 && bounds.height <= 2048 ? bounds : null;
  }

  void paint(Canvas canvas, Picture body, Rect pixels, double density,
      Offset pixelPhase,
      {int? precision, bool roundCoverageUp = false}) {
    final atlas =
        _bake(body, pixels, density, pixelPhase, precision: precision);
    try {
      _paintAtlas(canvas, atlas, pixels, density, pixelPhase,
          roundCoverageUp: roundCoverageUp);
    } finally {
      atlas.dispose();
    }
  }

  static int sampleScale(Rect pixels, {int preferred = 3}) {
    // Odd scales keep each sample at the center of a texel without moving it.
    const atlasLimit = 2048;
    bool fits(int scale) =>
        pixels.width * 2 * scale <= atlasLimit &&
        pixels.height * 2 * scale <= atlasLimit;
    if (fits(preferred)) return preferred;
    return fits(3) ? 3 : 1;
  }

  Image _bake(Picture body, Rect pixels, double density, Offset pixelPhase,
      {int? precision}) {
    const offsets = [
      Offset(.125, .375),
      Offset(-.375, .125),
      Offset(-.125, -.375),
      Offset(.375, -.125),
    ];
    final atlas = PictureRecorder();
    final width = pixels.width, height = pixels.height;
    final scale = precision != null &&
            width * 2 * precision <= 2048 &&
            height * 2 * precision <= 2048
        ? precision
        : sampleScale(pixels);
    final target = Canvas(atlas)..scale(scale.toDouble());
    for (final (index, offset) in offsets.indexed) {
      final x = (index % 2) * width;
      final y = (index ~/ 2) * height;
      target.save();
      target.clipRect(Rect.fromLTWH(x, y, width, height), doAntiAlias: false);
      target.translate(x - pixels.left + pixelPhase.dx - offset.dx,
          y - pixels.top + pixelPhase.dy - offset.dy);
      target.scale(density);
      target.drawPicture(body);
      target.restore();
    }
    final tiled = atlas.endRecording();
    try {
      return tiled.toImageSync(
          (2 * width * scale).toInt(), (2 * height * scale).toInt());
    } finally {
      tiled.dispose();
    }
  }

  Image resolve(Picture body, Rect pixels, double density, Offset pixelPhase) {
    final atlas = _bake(body, pixels, density, pixelPhase);
    try {
      final shader =
          _shader(atlas, pixels, density, pixelPhase, roundCoverageUp: !kIsWeb);
      try {
        return _stamp(shader, pixels, density, pixelPhase);
      } finally {
        shader.dispose();
      }
    } finally {
      atlas.dispose();
    }
  }

  static Rect boundsOf(Rect pixels, double density, Offset pixelPhase) =>
      ((pixels.topLeft - pixelPhase) / density) &
      Size(pixels.width / density, pixels.height / density);

  FragmentShader _shader(
      Image atlas, Rect pixels, double density, Offset pixelPhase,
      {bool roundCoverageUp = false}) {
    final origin = (pixels.topLeft - pixelPhase) / density;
    return _program.fragmentShader()
      ..setFloat(0, pixels.width)
      ..setFloat(1, pixels.height)
      ..setFloat(2, origin.dx)
      ..setFloat(3, origin.dy)
      ..setFloat(4, density)
      ..setFloat(5, roundCoverageUp ? 1 : 0)
      ..setImageSampler(0, atlas);
  }

  void _paintAtlas(Canvas canvas, Image atlas, Rect pixels, double density,
      Offset pixelPhase,
      {required bool roundCoverageUp}) {
    final shader = _shader(atlas, pixels, density, pixelPhase,
        roundCoverageUp: roundCoverageUp);
    final bounds = boundsOf(pixels, density, pixelPhase);
    try {
      if (kIsWeb) {
        // CanvasKit retains the shader's uniform storage until it
        // rasterizes the command. Finish that draw before disposing it.
        final stamp = _stamp(shader, pixels, density, pixelPhase);
        try {
          canvas.drawImageRect(stamp, Offset.zero & pixels.size, bounds,
              Paint()..isAntiAlias = false);
        } finally {
          stamp.dispose();
        }
      } else {
        canvas.drawRect(bounds, Paint()..shader = shader);
      }
    } finally {
      shader.dispose();
    }
  }

  Image _stamp(
      FragmentShader shader, Rect pixels, double density, Offset pixelPhase) {
    final bounds = boundsOf(pixels, density, pixelPhase);
    final recorder = PictureRecorder();
    final target = Canvas(recorder)
      ..scale(density)
      ..translate(-bounds.left, -bounds.top);
    target.drawRect(bounds, Paint()..shader = shader);
    final resolved = recorder.endRecording();
    try {
      return resolved.toImageSync(pixels.width.toInt(), pixels.height.toInt());
    } finally {
      resolved.dispose();
    }
  }
}

// Owned by the mounted widget so it can release the last bitmap on disposal.
class FlatBodyBitmapCache {
  Object? _key;
  Image? _bitmap;

  Image? find(Object key) => _key == key ? _bitmap : null;

  void replace(Object key, Image bitmap) {
    clear();
    _key = key;
    _bitmap = bitmap;
  }

  void clear() {
    _bitmap?.dispose();
    _bitmap = null;
    _key = null;
  }
}
