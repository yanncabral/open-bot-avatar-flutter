import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/foundation.dart' show compute;

import 'fluffy_frame.dart';
import 'fluffy_socket.dart';
import 'fluffy_strands.dart';
import 'motion.dart';
import 'painter.dart';
import 'volume.dart';

typedef FluffyBodyImage = ({Image image, Rect bounds});

typedef _CoatJob = ({
  FluffyStrands geometry,
  AvatarView view,
  Color color,
  Color ink,
  int pixels,
  double radius,
  double density,
  List<FluffySocket> sockets,
});

final _meshes = Expando<Map<(double, double?), FluffyStrands>>();

Future<FluffyBodyImage?> renderFluffyBody(
    AvatarGeometry geometry,
    AvatarVolume volume,
    AvatarPose pose,
    Color color,
    Color ink,
    double pixelsPerUnit) async {
  final bodyScale = AvatarPainter.scaleForBody(pose);
  if (bodyScale <= .001 || !pixelsPerUnit.isFinite || pixelsPerUnit <= 0) {
    return null;
  }
  final depth = math.max(.55, volume.maxDepth / 2);
  final width = volume.bounds.width / 2;
  final height = volume.bounds.height / 2;
  final radius =
      (math.sqrt(width * width + height * height + depth * depth) + 4)
          .ceilToDouble();
  final density = pixelsPerUnit * bodyScale;
  final pixels = (2 * radius * density).ceil().clamp(32, 1024);
  final eyes = ink.a == 0 ? const <Path>[] : geometry.eyeShapes(pose).toList();
  final sockets = [
    for (var i = 0; i < math.min(eyes.length, volume.eyePlanes.length); i++)
      FluffySocket(
          eyes[i],
          volume.socketDepth(volume.eyePlanes[i].center, geometry.eyeScale) +
              .8),
  ];
  final cell = density <= 1.2
      ? 3.0
      : density <= 3.4
          ? 2.0
          : 1.05;
  final variants = _meshes[volume] ??= {};
  final eyeScale = density > 2.56 * .75 ? geometry.eyeScale : null;
  final mesh = variants.putIfAbsent(
      (cell, eyeScale),
      () => FluffyStrands(
          volume, FluffyMesh.bake(volume, cell: cell, eyeScale: eyeScale)));
  final bytes = await compute(_renderCoat, (
    geometry: mesh,
    view: (yaw: pose.yaw, pitch: pose.pitch),
    color: color,
    ink: ink,
    pixels: pixels,
    radius: radius,
    density: density,
    sockets: sockets,
  ));
  final decoder = Completer<Image>();
  decodeImageFromPixels(
      bytes, pixels, pixels, PixelFormat.rgba8888, decoder.complete);
  return (
    image: await decoder.future,
    bounds: Rect.fromCircle(center: volume.bounds.center, radius: radius)
  );
}

Uint8List _renderCoat(_CoatJob job) => FluffyFrame(job.geometry).render(
      job.view,
      job.color,
      pixels: job.pixels,
      radius: job.radius,
      scale: job.density,
      ink: job.ink,
      socket: job.sockets.isEmpty
          ? null
          : (point, z, normalZ) {
              for (final socket in job.sockets) {
                final sample = socket.sample(point, z, normalZ);
                if (sample != null) return sample;
              }
              return null;
            },
    );
