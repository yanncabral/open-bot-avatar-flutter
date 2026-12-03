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
      Offset pixelPhase) {
    final atlas = bake(body, pixels, density, pixelPhase);
    try {
      paintAtlas(canvas, atlas, pixels, density, pixelPhase);
    } finally {
      atlas.dispose();
    }
  }

  Image bake(Picture body, Rect pixels, double density, Offset pixelPhase) {
    const offsets = [
      Offset(.125, .375),
      Offset(-.375, .125),
      Offset(-.125, -.375),
      Offset(.375, -.125),
    ];
    final atlas = PictureRecorder();
    final target = Canvas(atlas);
    final width = pixels.width, height = pixels.height;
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
      return tiled.toImageSync((2 * width).toInt(), (2 * height).toInt());
    } finally {
      tiled.dispose();
    }
  }

  void paintAtlas(Canvas canvas, Image atlas, Rect pixels, double density,
      Offset pixelPhase) {
    final width = pixels.width, height = pixels.height;
    final origin = (pixels.topLeft - pixelPhase) / density;
    final shader = _program.fragmentShader();
    try {
      shader
        ..setFloat(0, width)
        ..setFloat(1, height)
        ..setFloat(2, origin.dx)
        ..setFloat(3, origin.dy)
        ..setFloat(4, density)
        ..setImageSampler(0, atlas);
      final bounds = origin & Size(width / density, height / density);
      if (kIsWeb) {
        // CanvasKit retains the shader's uniform storage until it
        // rasterizes the command. Finish that draw before disposing it.
        _paintWeb(canvas, shader, bounds, width, height, density);
      } else {
        canvas.drawRect(bounds, Paint()..shader = shader);
      }
    } finally {
      shader.dispose();
    }
  }

  void _paintWeb(Canvas canvas, FragmentShader shader, Rect bounds,
      double width, double height, double density) {
    final recorder = PictureRecorder();
    final target = Canvas(recorder)
      ..scale(density)
      ..translate(-bounds.left, -bounds.top);
    target.drawRect(bounds, Paint()..shader = shader);
    final resolved = recorder.endRecording();
    try {
      final stamp = resolved.toImageSync(width.toInt(), height.toInt());
      try {
        canvas.drawImageRect(stamp, Rect.fromLTWH(0, 0, width, height), bounds,
            Paint()..isAntiAlias = false);
      } finally {
        stamp.dispose();
      }
    } finally {
      resolved.dispose();
    }
  }
}

// Owned by the mounted widget so it can release the last atlas on disposal.
class FlatBodyAtlasCache {
  Object? _key;
  Image? _atlas;

  Image? find(Object key) => _key == key ? _atlas : null;

  void replace(Object key, Image atlas) {
    clear();
    _key = key;
    _atlas = atlas;
  }

  void clear() {
    _atlas?.dispose();
    _atlas = null;
    _key = null;
  }
}
