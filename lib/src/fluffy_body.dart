import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/foundation.dart' show compute, kIsWeb;

import 'fiber_texture.dart';
import 'fluffy_frame.dart';
import 'fluffy_socket.dart';
import 'fluffy_strands.dart';
import 'motion.dart';
import 'painter.dart';
import 'surface_renderer.dart';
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
  SocketFibers? fibers,
});

final _meshes = Expando<Map<double, Future<FluffyStrands>>>();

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
  // The coat is rasterized before the body-to-mark transform is applied.
  final density = pixelsPerUnit;
  final pixels = (2 * radius * density).ceil().clamp(32, 1024);
  final eyes = ink.a == 0 ? const <Path>[] : geometry.eyeShapes(pose).toList();
  final sockets = [
    for (var i = 0; i < math.min(eyes.length, volume.eyePlanes.length); i++)
      FluffySocket(
          eyes[i],
          volume.socketDepth(volume.eyePlanes[i].center, geometry.eyeScale) +
              .8),
  ];
  final cell = _cellSize(density);
  final variants = _meshes[volume] ??= {};
  // The same cell width can be drawn with either set of body triangles
  // when the widget crosses the socket detail threshold.
  final pending = variants.putIfAbsent(
      cell,
      () => Zone.root.run(() async {
            final mesh = await FluffyMesh.bakeOffThread(volume,
                cell: cell, eyeScale: cell <= 2 ? geometry.eyeScale : null);
            return FluffyStrands(volume, mesh)..prepareGeometry();
          }));
  final FluffyStrands mesh;
  try {
    mesh = await pending;
  } catch (_) {
    if (identical(variants[cell], pending)) variants.remove(cell);
    rethrow;
  }
  return _renderImage((
    geometry: mesh,
    view: (yaw: pose.yaw, pitch: pose.pitch),
    color: color,
    ink: ink,
    pixels: pixels,
    radius: radius,
    density: density,
    sockets: sockets,
    fibers: sockets.isEmpty ? null : await FiberTexture.socket,
  ), Rect.fromCircle(center: volume.bounds.center, radius: radius));
}

Future<FluffyBodyImage> renderFluffyMark(
    AvatarVolume volume, Color color, double pixelsPerUnit) {
  final placement = volume.markPlacement!;
  final density = fluffyOutlineDensity(volume, pixelsPerUnit);
  final width = volume.bounds.width / 2, height = volume.bounds.height / 2;
  final depth = math.max(.55, volume.maxDepth / 2);
  final radius =
      (math.sqrt(width * width + height * height + depth * depth) + 4)
          .ceilToDouble();
  final cell = _cellSize(density);
  final mesh = FluffyStrands(volume, FluffyMesh.bake(volume, cell: cell));
  final center = placement.center +
      (volume.bounds.center - const Offset(50, 50)) / placement.scale;
  return _renderMark(mesh, radius, density, color,
      Rect.fromCircle(center: center, radius: radius / placement.scale));
}

Future<FluffyBodyImage> renderFluffyCapsule(
    Rect bounds, Color color, double pixelsPerUnit) {
  const radius = 12.0;
  final aspect = (1000 * bounds.height / bounds.width).round() / 1000;
  final halfHeight = radius * aspect;
  final stem = math.max(0.0, halfHeight - radius);
  final unit = bounds.width / (2 * radius);
  final density = fluffyCapsuleDensity(bounds, pixelsPerUnit);
  final extent = (math.sqrt(2 * radius * radius + halfHeight * halfHeight) + 4)
      .ceilToDouble();
  final mesh = FluffyStrands.capsule(
      radius, stem, FluffyMesh.capsule(radius, stem, cell: _cellSize(density)));
  return _renderMark(mesh, extent, density, color,
      Rect.fromCircle(center: bounds.center, radius: extent * unit));
}

double fluffyOutlineDensity(AvatarVolume volume, double pixelsPerUnit) =>
    SurfaceRenderer.markDensity(volume.markPlacement!.scale / pixelsPerUnit);

double fluffyCapsuleDensity(Rect bounds, double pixelsPerUnit) =>
    SurfaceRenderer.markDensity(24 / (pixelsPerUnit * bounds.width));

double _cellSize(double density) => density <= 1.2
    ? 3.0
    : density <= 3.4
        ? 2.0
        : 1.05;

Future<FluffyBodyImage> _renderMark(FluffyStrands mesh, double radius,
        double density, Color color, Rect bounds) =>
    _renderImage((
      geometry: mesh,
      view: (yaw: 0, pitch: 0),
      color: color,
      ink: const Color(0),
      pixels: (2 * radius * density).ceil().clamp(32, 1024),
      radius: radius,
      density: density,
      sockets: const [],
      fibers: null,
    ), bounds);

Future<FluffyBodyImage> _renderImage(_CoatJob job, Rect bounds) async {
  final Uint8List bytes;
  final mips = FiberTexture.rootMips;
  final bands = kIsWeb || job.pixels < 160 ? 1 : 4;
  if (bands == 1) {
    bytes = await compute(_renderBand, (job, mips, 0, job.pixels));
  } else {
    final tiles = await Future.wait([
      for (var i = 0; i < bands; i++)
        compute(_renderBand, (
          job,
          mips,
          i * job.pixels ~/ bands,
          (i + 1) * job.pixels ~/ bands
        )),
    ]);
    bytes = Uint8List(job.pixels * job.pixels * 4);
    var at = 0;
    for (final tile in tiles) {
      bytes.setRange(at, at + tile.length, tile);
      at += tile.length;
    }
  }
  final decoder = Completer<Image>();
  decodeImageFromPixels(
      bytes, job.pixels, job.pixels, PixelFormat.rgba8888, decoder.complete);
  return (image: await decoder.future, bounds: bounds);
}

Uint8List _renderBand((_CoatJob, List<Uint8List>, int, int) band) {
  final (job, mips, startRow, endRow) = band;
  return FluffyFrame(job.geometry, rootMips: mips).render(
    job.view,
    job.color,
    pixels: job.pixels,
    startRow: startRow,
    endRow: endRow,
    radius: job.radius,
    scale: job.density,
    fineSockets: job.density > 2.56 * .75,
    ink: job.ink,
    socketFibers: job.fibers,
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
}
