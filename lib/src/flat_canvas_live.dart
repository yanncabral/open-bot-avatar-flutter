import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'flat_canvas_stub.dart'
    if (dart.library.js_interop) 'flat_canvas_web.dart';
import 'painter.dart';
import 'motion.dart';
import 'render_resources.dart';

typedef _FlatTexture = ({Image image, Offset pixelOffset});
typedef _FlatLayout = (
  AvatarGeometry,
  double,
  Color,
  Color,
  Size,
  double,
  bool,
  bool,
);

/// Keeps one fitted browser texture and at most one texture upload in flight.
class FlatCanvasLive extends ChangeNotifier {
  _FlatTexture? _texture;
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
    if (_unavailable || painter.color.a < 1) return false;
    final ratio = painter.devicePixelRatio;
    final side = size.shortestSide;
    final layout = (
      painter.geometry,
      painter.depth,
      painter.color,
      painter.eyeColor,
      size,
      ratio,
      painter.flatThumbnail,
      retainedView != null,
    );
    if (layout != _layout) {
      clear();
      _layout = layout;
    }

    final inset = (Offset(size.width, size.height) - Offset(side, side)) / 2;
    final Object key = retainedView ?? painter.frame.value;
    if (!_pending && _requested != key) {
      final phase = Offset((inset.dx * ratio) % 1, (inset.dy * ratio) % 1);
      final scale = side * ratio / 100;
      final Future<_FlatTexture?> Function() upload;
      if (painter.flatThumbnail) {
        final thumbnail = captureFlatThumbnail(painter, scale, phase);
        if (thumbnail == null) return false;
        upload = () => textureFlatThumbnail(thumbnail, phase);
      } else {
        final capture =
            FlatCanvasFrame.capture(painter, side, retainedView: retainedView);
        if (capture == null) return false;
        upload = () => textureFlatCanvas(capture, scale, phase);
      }
      _requested = key;
      _pending = true;
      unawaited(_upload(upload, _generation));
    }

    final texture = _texture;
    if (texture == null) return false;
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

  Future<void> _upload(
      Future<_FlatTexture?> Function() upload, int generation) async {
    final (texture, _, _) = await loadInRenderZone(upload);
    _pending = false;
    if (_disposed || _generation != generation) {
      texture?.image.dispose();
    } else if (texture != null) {
      _texture?.image.dispose();
      _texture = texture;
    } else {
      _unavailable = true;
      _texture?.image.dispose();
      _texture = null;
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
  }

  @override
  void dispose() {
    _disposed = true;
    clear();
    super.dispose();
  }
}
