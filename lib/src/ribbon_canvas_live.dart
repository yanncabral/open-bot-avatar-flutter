import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'flat_canvas_stub.dart'
    if (dart.library.js_interop) 'flat_canvas_web.dart';
import 'painter.dart';
import 'render_resources.dart';
import 'ribbons.dart';

typedef RibbonBitmaps = Map<bool, ({Image image, Rect bounds})>;

Future<RibbonBitmaps> uploadRibbonLayers(
    FlatCanvasFrame frame, double density, Offset phase,
    {int? viewportSide}) async {
  final images = <bool, ({Image image, Rect bounds})>{};
  for (final front in [false, true]) {
    final layer = frame.ribbons(front: front, margin: 3);
    if (layer.draws.isEmpty) continue;
    final (texture, _, _) = await loadInRenderZone(() =>
        textureFlatCanvas(layer, density, phase, viewportSide: viewportSide));
    if (texture == null) {
      disposeRibbonLayers(images);
      return const {};
    }
    images[front] = (
      image: texture.image,
      bounds: (texture.pixelOffset / density) &
          (Size(texture.image.width.toDouble(),
                  texture.image.height.toDouble()) /
              density),
    );
  }
  return images;
}

void disposeRibbonLayers(RibbonBitmaps layers) {
  for (final layer in layers.values) {
    layer.image.dispose();
  }
}

typedef _RibbonFrameKey = (
  AvatarFrame,
  AvatarGeometry,
  double,
  Color,
  Color,
  double,
  double,
  Offset,
);

/// Presents both ribbon layers together, and only for their own pose.
class RibbonCanvasLive extends ChangeNotifier {
  RibbonBitmaps _images = const {};
  _RibbonFrameKey? _requested;
  bool _pending = false;
  bool _unavailable = false;
  bool _disposed = false;

  RibbonBitmaps resolve(
      AvatarPainter painter, double side, double density, Offset phase,
      {List<RibbonPiece>? ribbons}) {
    if (_unavailable) return const {};
    final key = (
      painter.frame.value,
      painter.geometry,
      painter.depth,
      painter.color,
      painter.eyeColor,
      side,
      density,
      phase,
    );
    if (_requested == key) return _images;
    if (_pending) return const {};

    clear();
    final frame = FlatCanvasFrame.capture(painter, side,
        ribbonsOnly: true, ribbonPieces: ribbons);
    if (frame == null || frame.draws.isEmpty) {
      return const {};
    }
    _requested = key;
    _pending = true;
    unawaited(_upload(frame, key, density, phase));
    return const {};
  }

  Future<void> _upload(FlatCanvasFrame frame, _RibbonFrameKey key,
      double density, Offset phase) async {
    final layers = await uploadRibbonLayers(frame, density, phase);
    _pending = false;
    if (_disposed || _requested != key) {
      disposeRibbonLayers(layers);
    } else {
      _images = layers;
      _unavailable = layers.isEmpty;
    }
    if (!_disposed) notifyListeners();
  }

  void clear() {
    _requested = null;
    disposeRibbonLayers(_images);
    _images = const {};
  }

  @override
  void dispose() {
    _disposed = true;
    clear();
    super.dispose();
  }
}
