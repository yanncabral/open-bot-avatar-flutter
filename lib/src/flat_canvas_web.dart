import 'dart:js_interop';
import 'dart:ui';
import 'dart:typed_data';

import 'painter.dart';
import 'render_resources.dart';
import 'srgb.dart';

({int pixels, _Context context})? _socketRaster;

Uint8List? rasterizeEyeSocket(int pixels, Rect bounds, double exposure,
    {String? outline, double strokeWidth = 0, required double padding}) {
  try {
    var raster = _socketRaster;
    if (raster?.pixels != pixels) {
      final context = _canvas(pixels)
          .getContext('2d', _ContextOptions(willReadFrequently: true));
      if (context == null) return null;
      raster = _socketRaster = (pixels: pixels, context: context);
    }
    final context = raster!.context;

    final scale = pixels / (bounds.longestSide + 2 * padding);
    final center = bounds.center;
    context
      ..setTransform(1, 0, 0, 1, 0, 0)
      ..clearRect(0, 0, pixels.toDouble(), pixels.toDouble())
      ..setTransform(scale, 0, 0, scale, pixels / 2 - center.dx * scale,
          pixels / 2 - center.dy * scale)
      ..translate(center.dx, center.dy)
      ..scale(1, exposure)
      ..translate(-center.dx, -center.dy)
      ..fillStyle = '#fff'.toJS;
    if (outline == null) {
      context
        ..beginPath()
        ..roundRect(bounds.left, bounds.top, bounds.width, bounds.height,
            bounds.shortestSide / 2)
        ..fill();
    } else if (strokeWidth == 0) {
      context.fill(_path(outline));
    } else {
      context
        ..lineCap = 'round'
        ..strokeStyle = '#fff'.toJS
        ..lineWidth = strokeWidth
        ..stroke(_path(outline));
    }
    final rgba = context.getImageData(0, 0, pixels, pixels).data.toDart;
    final alpha = Uint8List(pixels * pixels);
    for (var i = 0; i < alpha.length; i++) {
      alpha[i] = rgba[i * 4 + 3];
    }
    return alpha;
  } catch (_) {
    return null;
  }
}

Future<Image>? rasterizeFlatCanvas(
    FlatCanvasFrame frame, int pixels, double scale,
    {Offset origin = Offset.zero, Rect? clip}) {
  try {
    // Bound zoomed exports to the output and apply the viewport clip once
    // to the composed avatar, including where multiple slices overlap.
    final bitmap = _paintBitmap(frame, scale, origin,
        viewportSide: clip == null ? null : pixels);
    if (bitmap == null) return null;
    final (canvas, left, top, _) = bitmap;
    return _exportBitmap(canvas, left, top, pixels, clip: clip);
  } catch (_) {
    // Older browsers can lack Path2D or roundRect.
    return null;
  }
}

Future<Image?> rasterizeMaterialCanvas(
    FlatCanvasFrame frame, int pixels, double scale,
    {required Offset origin, Rect? clip}) async {
  try {
    final images = await _materialSources(frame);
    if (images == null) return null;
    final bitmap = _paintBitmap(frame, scale, origin,
        viewportSide: clip == null ? null : pixels, images: images);
    if (bitmap == null) return null;
    final (canvas, left, top, _) = bitmap;
    return await _exportBitmap(canvas, left, top, pixels, clip: clip);
  } catch (_) {
    return null;
  }
}

// The clip and transform change more often than the coat or mark texture.
final _materialCanvases = Expando<_Canvas>();

Future<Map<Image, _Canvas>?> _materialSources(FlatCanvasFrame frame) async {
  final images = Map<Image, _Canvas>.identity();
  for (final draw in frame.draws) {
    final bitmap = draw.bitmap;
    if (bitmap == null || images.containsKey(bitmap.image)) continue;
    final image = bitmap.image;
    if (_materialCanvases[bitmap.owner] case final cached?) {
      images[image] = cached;
      continue;
    }
    final bytes = await image.toByteData(format: ImageByteFormat.rawRgba);
    if (bytes == null) return null;
    final source = _canvas(image.width)..height = image.height;
    final context = source.getContext('2d');
    if (context == null) return null;
    final rgba = Uint8ClampedList.fromList(
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
    // ImageData expects straight alpha. Skwasm can return premultiplied
    // channels even when toByteData requests rawStraightRgba.
    for (var i = 0; i < rgba.length; i += 4) {
      final alpha = rgba[i + 3];
      if (alpha == 0 || alpha == 255) continue;
      for (var channel = i; channel < i + 3; channel++) {
        rgba[channel] = (rgba[channel] * 255 + alpha ~/ 2) ~/ alpha;
      }
    }
    context.putImageData(
        _ImageData.fromBytes(rgba.toJS, image.width, image.height), 0, 0);
    _materialCanvases[bitmap.owner] = source;
    images[image] = source;
  }
  return images;
}

Future<Image>? _exportBitmap(_Canvas canvas, int left, int top, int pixels,
    {Rect? clip}) {
  final output = _canvas(pixels).getContext('2d');
  if (output == null) return null;
  if (clip != null) _clip(output, clip);
  output.drawImage(canvas, left, top);
  return _readBitmap(output, pixels);
}

void _clip(_Context ctx, Rect box) {
  ctx
    ..beginPath()
    ..rect(box.left, box.top, box.width, box.height)
    ..clip();
}

Future<Image?> rasterizeViewportMask(Rect clip, int pixels) async {
  try {
    final canvas = _canvas(pixels);
    final ctx = canvas.getContext('2d');
    if (ctx == null) return null;
    _clip(ctx, clip);
    ctx
      ..fillStyle = '#ffffff'.toJS
      ..fillRect(0, 0, pixels.toDouble(), pixels.toDouble());
    // On older Skwasm, importing the Canvas2D texture directly can drop
    // fractional clip coverage. Read back the same bytes used for exports.
    return await _readBitmap(ctx, pixels);
  } catch (_) {
    return null;
  }
}

Future<Image> _readBitmap(_Context output, int pixels) {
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
}

Future<Image?> rasterizeFlatThumbnail(FlatThumbnail frame, int pixels,
    {Rect? clip}) async {
  try {
    final canvas = await _paintThumbnail(frame);
    return canvas == null
        ? null
        : await _exportBitmap(canvas, frame.left, frame.top, pixels,
            clip: clip);
  } catch (_) {
    return null;
  }
}

Future<({Image image, Offset pixelOffset})?> textureFlatThumbnail(
    FlatThumbnail frame, Offset phase) async {
  final canvas = await _paintThumbnail(frame);
  if (canvas == null) return null;
  return _texture(canvas, frame.left, frame.top, frame.side, phase);
}

Future<_Canvas?> _paintThumbnail(FlatThumbnail frame) async {
  final image = _HtmlImage()
    ..src = 'data:image/svg+xml,${Uri.encodeComponent(frame.svg)}';
  await image.decode().toDart;
  final canvas = _canvas(frame.side);
  final ctx = canvas.getContext('2d');
  if (ctx == null) return null;
  ctx.drawImage(image, 0, 0);
  return canvas;
}

Future<({Image image, Offset pixelOffset})?> textureFlatCanvas(
    FlatCanvasFrame frame, double scale, Offset phase,
    {int? viewportSide}) async {
  final images = frame.hasImages
      ? await _materialSources(frame)
      : const <Image, _Canvas>{};
  if (images == null) return null;
  final bitmap = _paintBitmap(frame, scale, phase,
      viewportSide: viewportSide, images: images);
  if (bitmap == null) return null;
  final (canvas, left, top, side) = bitmap;
  return _texture(canvas, left, top, side, phase);
}

Future<({Image image, Offset pixelOffset})> _texture(
    _Canvas canvas, int left, int top, int side, Offset phase) async {
  // Use the same premultiplied bytes as the export path. Direct texture
  // interop in older Skwasm engines rounds Canvas2D edge coverage differently.
  final image = await _readBitmap(canvas.getContext('2d')!, side);
  return (image: image, pixelOffset: Offset(left - phase.dx, top - phase.dy));
}

(_Canvas, int, int, int)? _paintBitmap(
    FlatCanvasFrame frame, double scale, Offset phase,
    {int? viewportSide, Map<Image, _Canvas> images = const {}}) {
  final layout = viewportSide == null
      ? frame.layout(scale, phase)
      : (left: 0, top: 0, side: viewportSide);
  final canvas = _canvas(layout.side);
  final ctx = canvas.getContext('2d');
  if (ctx == null) return null;
  _drawFrame(ctx, frame, scale, phase, layout.side,
      left: layout.left, top: layout.top, images: images);
  return (canvas, layout.left, layout.top, layout.side);
}

void _drawFrame(
    _Context ctx, FlatCanvasFrame frame, double scale, Offset origin, int side,
    {int left = 0, int top = 0, Map<Image, _Canvas> images = const {}}) {
  _Canvas? scratch;
  _Context? layerContext;
  FlatCanvasLayer? layer;

  void compositeLayer() {
    if (layer case final active?) {
      ctx
        ..setTransform(1, 0, 0, 1, 0, 0)
        ..globalAlpha = active.opacity
        ..drawImage(scratch!, 0, 0)
        ..globalAlpha = 1;
    }
  }

  ctx.lineCap = 'round';
  for (final draw in frame.draws) {
    if (draw.layer != layer) {
      compositeLayer();
      layer = draw.layer;
      if (layer != null) {
        scratch ??= _canvas(side);
        layerContext ??= scratch.getContext('2d')!;
        layerContext
          ..setTransform(1, 0, 0, 1, 0, 0)
          ..clearRect(0, 0, side.toDouble(), side.toDouble())
          ..lineCap = 'round';
      }
    }
    final target = layer == null ? ctx : layerContext!;
    final m = draw.transform;
    target.setTransform(m.a * scale, m.b * scale, m.c * scale, m.d * scale,
        m.x * scale + origin.dx - left, m.y * scale + origin.dy - top);
    final gradient = draw.gradient;
    final color = draw.color;
    if (draw.bitmap case final bitmap?) {
      final source = bitmap.source, dest = bitmap.target;
      target
        ..globalAlpha = color!.a
        ..drawImageRect(
            images[bitmap.image]!,
            source.left,
            source.top,
            source.width,
            source.height,
            dest.left,
            dest.top,
            dest.width,
            dest.height)
        ..globalAlpha = 1;
    } else if (draw.strokeWidth case final width?) {
      target.strokeStyle = _cssColor(color!);
      target.lineWidth = width;
      target.stroke(_path(draw.data!));
    } else {
      if (gradient != null) {
        final from = gradient.from, to = gradient.to;
        final fill =
            target.createLinearGradient(from.dx, from.dy, to.dx, to.dy);
        for (var i = 0; i < gradient.colors.length; i++) {
          fill.addColorStop(gradient.stops[i], _cssColor(gradient.colors[i]));
        }
        target.fillStyle = fill;
      } else {
        target.fillStyle = _cssColor(color!);
      }
      if (draw.polygon case final points?) {
        target.beginPath();
        target.moveTo(points.first.dx, points.first.dy);
        for (var i = 1; i < points.length; i++) {
          target.lineTo(points[i].dx, points[i].dy);
        }
        target.closePath();
        target.fill();
      } else if (draw.pill case final pill?) {
        target.beginPath();
        target.roundRect(pill.left, pill.top, pill.width, pill.height,
            pill.shortestSide / 2);
        target.fill();
      } else {
        target.fill(_path(draw.data!), draw.evenOdd ? 'evenodd' : 'nonzero');
      }
    }
  }
  compositeLayer();
}

final _paths = <String, _Path>{};

_Path _path(String data) {
  if (_paths.length >= 1024 && !_paths.containsKey(data)) _paths.clear();
  return _paths.putIfAbsent(data, () => _Path(data));
}

JSString _cssColor(Color color) =>
    '#${srgbHexByte(color.r)}${srgbHexByte(color.g)}'
            '${srgbHexByte(color.b)}${srgbHexByte(color.a)}'
        .toJS;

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
  external _Context? getContext(String name, [_ContextOptions? options]);
}

extension type _ContextOptions._(JSObject _) implements JSObject {
  external _ContextOptions({bool willReadFrequently});
}

@JS('Path2D')
extension type _Path._(JSObject _) implements JSObject {
  external _Path(String data);
}

extension type _Context(JSObject _) implements JSObject {
  external set fillStyle(JSAny value);
  external set strokeStyle(JSString value);
  external set lineCap(String value);
  external set globalAlpha(double value);
  external set lineWidth(double value);
  external void beginPath();
  external void rect(double x, double y, double width, double height);
  external void fillRect(double x, double y, double width, double height);
  external void clearRect(double x, double y, double width, double height);
  external void clip();
  external void moveTo(double x, double y);
  external void lineTo(double x, double y);
  external void closePath();
  external void roundRect(
      double x, double y, double width, double height, double radius);
  external void fill([_Path path, String rule]);
  external void stroke(_Path path);
  external void translate(double x, double y);
  external void scale(double x, double y);
  external void setTransform(
      double a, double b, double c, double d, double x, double y);
  external _Gradient createLinearGradient(
      double x0, double y0, double x1, double y1);
  external void drawImage(JSObject image, int x, int y);
  @JS('drawImage')
  external void drawImageRect(JSObject image, double sx, double sy, double sw,
      double sh, double dx, double dy, double dw, double dh);
  external void putImageData(_ImageData image, int x, int y);
  external _ImageData getImageData(int x, int y, int width, int height);
}

extension type _Gradient(JSObject _) implements JSObject {
  external void addColorStop(double stop, JSString color);
}

@JS('ImageData')
extension type _ImageData._(JSObject _) implements JSObject {
  external _ImageData.fromBytes(
      JSUint8ClampedArray data, int width, int height);
  external JSUint8ClampedArray get data;
}

@JS('Image')
extension type _HtmlImage._(JSObject _) implements JSObject {
  external _HtmlImage();
  external set src(String value);
  external JSPromise<JSAny?> decode();
}
