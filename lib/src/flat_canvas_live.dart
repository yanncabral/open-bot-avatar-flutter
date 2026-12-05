import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'flat_canvas_stub.dart'
    if (dart.library.js_interop) 'flat_canvas_web.dart';
import 'painter.dart';
import 'motion.dart';
import 'render_resources.dart';
import 'ribbons.dart';

typedef _FlatTexture = ({Image image, Offset pixelOffset});
typedef _FlatLayout = (
  AvatarGeometry,
  AvatarMaterial,
  double,
  Color,
  Color,
  Size,
  double,
  bool,
  bool,
  bool,
);

/// Keeps one fitted browser texture and at most one texture upload in flight.
class FlatCanvasLive extends ChangeNotifier {
  _FlatTexture? _texture;
  RibbonPlacement? _textureRibbons;
  _FlatLayout? _layout;
  Object? _requested;
  bool _pending = false;
  int _generation = 0;
  bool _disposed = false;
  bool _unavailable = false;

  @visibleForTesting
  bool get hasTexture => _texture != null;

  bool paint(AvatarPainter painter, Canvas canvas, Size size,
      {AvatarPose? retainedView, void Function(Canvas)? applyRoot}) {
    final material = painter.material;
    final coat = painter.liveBodyImage?.call() ?? painter.bodyImage;
    final waitingForCoat = material == AvatarMaterial.fluffy &&
        coat == null &&
        painter.depth > 0 &&
        AvatarPainter.scaleForBody(painter.frame.value.pose) > .001;
    final hasMaterial = coat != null ||
        painter.surface != null ||
        painter.capsuleSurface != null ||
        painter.markImages.isNotEmpty ||
        painter.markSurfaces.isNotEmpty;
    final keepPreviousCoat =
        waitingForCoat && (painter.liveCoatPending?.call() ?? false);
    if (!keepPreviousCoat &&
        (waitingForCoat || (material != AvatarMaterial.flat && !hasMaterial))) {
      clear();
      return false;
    }
    final ratio = painter.devicePixelRatio;
    final side = size.shortestSide;
    final frame = painter.frame.value;
    // A fitted material bitmap contains the ribbons. Discard it as soon as
    // their visibility changes so the direct painter shows the current pose
    // while the browser uploads a replacement.
    final ribbons = frame.still ? null : ribbonPlacementOf(frame.pose);
    final layout = (
      painter.geometry,
      material,
      painter.depth,
      painter.color,
      painter.eyeColor,
      size,
      ratio,
      painter.flatThumbnail,
      retainedView != null,
      ribbons != null,
    );
    if (layout != _layout) {
      clear();
      _layout = layout;
      _unavailable = false;
    }
    if (_unavailable) return false;

    final inset = (Offset(size.width, size.height) - Offset(side, side)) / 2;
    final Object key = material == AvatarMaterial.flat
        ? retainedView ?? frame
        : (
            frame,
            coat?.image,
            painter.surface,
            painter.capsuleSurface,
            Object.hashAll(painter.markImages.values.map((mark) => mark.image)),
            Object.hashAll(painter.markSurfaces.values),
          );
    if (!waitingForCoat && !_pending && _requested != key) {
      final phase = Offset((inset.dx * ratio) % 1, (inset.dy * ratio) % 1);
      final scale = side * ratio / 100;
      final Future<_FlatTexture?> Function() upload;
      if (painter.flatThumbnail) {
        final thumbnail = captureFlatThumbnail(painter, scale, phase);
        upload = () => textureFlatThumbnail(thumbnail, phase);
      } else {
        final capture = FlatCanvasFrame.capture(painter, side,
            retainedView: retainedView, materialDensity: scale);
        upload = () async {
          try {
            return await textureFlatCanvas(capture, scale, phase);
          } finally {
            capture.disposeImages();
          }
        };
      }
      _requested = key;
      _pending = true;
      unawaited(_upload(upload, _generation, ribbons));
    }

    final texture = _texture;
    if (texture == null || _textureRibbons != ribbons) return false;
    canvas
      ..save()
      ..translate(inset.dx, inset.dy);
    applyRoot?.call(canvas);
    canvas
      ..scale(1 / ratio)
      ..drawImage(texture.image, texture.pixelOffset,
          Paint()..filterQuality = FilterQuality.low)
      ..restore();
    return true;
  }

  Future<void> _upload(Future<_FlatTexture?> Function() upload, int generation,
      RibbonPlacement? ribbons) async {
    final (texture, _, _) = await loadInRenderZone(upload);
    _pending = false;
    if (_disposed || _generation != generation) {
      texture?.image.dispose();
    } else if (texture != null) {
      _texture?.image.dispose();
      _texture = texture;
      _textureRibbons = ribbons;
    } else {
      _unavailable = true;
      _texture?.image.dispose();
      _texture = null;
      _textureRibbons = null;
    }
    if (!_disposed) notifyListeners();
  }

  void clear() {
    if (_layout == null) return;
    _generation++;
    _layout = null;
    _requested = null;
    _texture?.image.dispose();
    _texture = null;
    _textureRibbons = null;
  }

  @override
  void dispose() {
    _disposed = true;
    clear();
    super.dispose();
  }
}
