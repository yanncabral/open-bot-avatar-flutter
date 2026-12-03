import 'dart:js_interop';
import 'dart:ui';

import 'painter.dart';
import 'render_resources.dart';

Future<Image>? rasterizeFlatCanvas(
    FlatCanvasFrame frame, int pixels, double scale) {
  try {
    final layout = frame.layout(scale, Offset.zero);
    final canvas = _canvas(layout.side);
    final ctx = canvas.getContext('2d');
    if (ctx == null) return null;
    ctx.lineCap = 'round';
    for (final draw in frame.draws) {
      final m = draw.transform;
      ctx.setTransform(m.a * scale, m.b * scale, m.c * scale, m.d * scale,
          m.x * scale - layout.left, m.y * scale - layout.top);
      final gradient = draw.gradient;
      final color = draw.color;
      if (draw.strokeWidth case final width?) {
        ctx.strokeStyle = _cssColor(color!);
        ctx.lineWidth = width;
        ctx.stroke(_path(draw.data!));
      } else {
        if (gradient != null) {
          final from = gradient.from, to = gradient.to;
          final fill = ctx.createLinearGradient(from.dx, from.dy, to.dx, to.dy);
          for (var i = 0; i < gradient.colors.length; i++) {
            fill.addColorStop(gradient.stops[i], _cssColor(gradient.colors[i]));
          }
          ctx.fillStyle = fill;
        } else {
          ctx.fillStyle = _cssColor(color!);
        }
        if (draw.pill case final pill?) {
          ctx.beginPath();
          ctx.roundRect(pill.left, pill.top, pill.width, pill.height,
              pill.shortestSide / 2);
          ctx.fill();
        } else {
          ctx.fill(_path(draw.data!), draw.evenOdd ? 'evenodd' : 'nonzero');
        }
      }
    }
    final output = _canvas(pixels).getContext('2d');
    if (output == null) return null;
    output.drawImage(canvas, layout.left, layout.top);
    final rgba = output.getImageData(0, 0, pixels, pixels).data.toDart;
    for (var i = 0; i < rgba.length; i += 4) {
      final alpha = rgba[i + 3];
      for (var channel = i; channel < i + 3; channel++) {
        rgba[channel] = (rgba[channel] * alpha + 127) ~/ 255;
      }
    }
    return decodeRenderPixels(
        rgba.buffer.asUint8List(rgba.offsetInBytes, rgba.lengthInBytes),
        pixels,
        pixels);
  } catch (_) {
    // Older browsers can lack Path2D or roundRect.
    return null;
  }
}

final _paths = <String, _Path>{};

_Path _path(String data) {
  if (_paths.length >= 1024 && !_paths.containsKey(data)) _paths.clear();
  return _paths.putIfAbsent(data, () => _Path(data));
}

JSString _cssColor(Color color) {
  final rgba = color.toARGB32();
  final rgb = (rgba & 0xffffff).toRadixString(16).padLeft(6, '0');
  final alpha = ((rgba >> 24) & 255).toRadixString(16).padLeft(2, '0');
  return '#$rgb$alpha'.toJS;
}

_Canvas _canvas(int side) => _document.createElement('canvas')
  ..width = side
  ..height = side;

@JS('document')
external _Document get _document;

extension type _Document(JSObject _) implements JSObject {
  external _Canvas createElement(String tag);
}

extension type _Canvas(JSObject _) implements JSObject {
  external set width(int value);
  external set height(int value);
  external _Context? getContext(String name);
}

@JS('Path2D')
extension type _Path._(JSObject _) implements JSObject {
  external _Path(String data);
}

extension type _Context(JSObject _) implements JSObject {
  external set fillStyle(JSAny value);
  external set strokeStyle(JSString value);
  external set lineCap(String value);
  external set lineWidth(double value);
  external void beginPath();
  external void roundRect(
      double x, double y, double width, double height, double radius);
  external void fill([_Path path, String rule]);
  external void stroke(_Path path);
  external void setTransform(
      double a, double b, double c, double d, double x, double y);
  external _Gradient createLinearGradient(
      double x0, double y0, double x1, double y1);
  external void drawImage(_Canvas image, int x, int y);
  external _ImageData getImageData(int x, int y, int width, int height);
}

extension type _Gradient(JSObject _) implements JSObject {
  external void addColorStop(double stop, JSString color);
}

extension type _ImageData(JSObject _) implements JSObject {
  external JSUint8ClampedArray get data;
}
