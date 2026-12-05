import 'dart:ui';
import 'dart:typed_data';

import 'painter.dart';

Uint8List? rasterizeEyeSocket(int pixels, Rect bounds, double exposure,
        {String? outline, double strokeWidth = 0, required double padding}) =>
    null;

Future<Image>? rasterizeFlatCanvas(
        FlatCanvasFrame frame, int pixels, double scale,
        {Offset origin = Offset.zero, Rect? clip}) =>
    null;

Future<({Image image, Offset pixelOffset})?> textureFlatCanvas(
        FlatCanvasFrame frame, double scale, Offset phase,
        {int? viewportSide}) async =>
    null;

Future<Image?> rasterizeFlatThumbnail(FlatThumbnail frame, int pixels,
        {Rect? clip}) async =>
    null;

Future<({Image image, Offset pixelOffset})?> textureFlatThumbnail(
        FlatThumbnail frame, Offset phase) async =>
    null;

Future<Image?> rasterizeViewportMask(Rect clip, int pixels) async => null;

Future<Image?> rasterizeMaterialCanvas(
        FlatCanvasFrame frame, int pixels, double scale,
        {required Offset origin, Rect? clip}) async =>
    null;
