import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/foundation.dart' show compute, kIsWeb;

import 'fiber_texture.dart';
import 'fluffy_detail.dart';
import 'fluffy_frame.dart';
import 'fluffy_socket.dart';
import 'fluffy_strands.dart';
import 'fluffy_webgl_stub.dart'
    if (dart.library.js_interop) 'fluffy_webgl.dart';
import 'motion.dart';
import 'painter.dart';
import 'render_resources.dart';
import 'srgb.dart';
import 'surface_renderer.dart';
import 'volume.dart';

export 'fluffy_webgl_stub.dart' if (dart.library.js_interop) 'fluffy_webgl.dart'
    show webFluffyCanAnimate, webFluffyContextEpoch;

typedef FluffyBodyImage = ({Image image, Rect bounds});

class _CoatCancelled implements Exception {
  const _CoatCancelled();
}

typedef _CoatFrame = ({
  AvatarView view,
  Color color,
  Color ink,
  int pixels,
  double radius,
  double density,
});

typedef _CoatJob = ({
  FluffyStrands geometry,
  List<FluffySocket> sockets,
  SocketFibers? fibers,
  _CoatFrame frame,
});

final _meshes = Expando<Map<double, Future<RenderLoadResult<FluffyStrands>>>>();
final _capsuleMeshes = <(double aspect, double cell), FluffyStrands>{};
final _eyeSockets = Expando<
    ({
      (double, double, double, double) key,
      Future<RenderLoadResult<List<FluffySocket>>> pending,
    })>();

Future<Uint8List?> _happySocketAlpha(
    AvatarGeometry geometry, int side, Rect bounds) async {
  const size = FluffySocket.tileSide;
  final scale = size / (bounds.longestSide + 2 * FluffySocket.padding);
  final recorder = PictureRecorder();
  final canvas = Canvas(recorder)
    ..translate(size / 2, size / 2)
    ..scale(scale, scale * FluffySocket.exposure(bounds.size))
    ..translate(-bounds.center.dx, -bounds.center.dy);
  canvas.drawPath(
      geometry.happySocketArc(side),
      Paint()
        ..color = const Color(0xffffffff)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4 * geometry.eyeScale * .6
        ..strokeCap = StrokeCap.round);
  final picture = recorder.endRecording();
  try {
    final image = picture.toImageSync(size, size);
    try {
      final pixels = await image.toByteData();
      if (pixels == null) return null;
      final alpha = Uint8List(size * size);
      for (var i = 0; i < alpha.length; i++) {
        alpha[i] = pixels.getUint8(i * 4 + 3);
      }
      return alpha;
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}

Future<List<FluffySocket>> _socketsFor(
    AvatarGeometry geometry, AvatarVolume volume, AvatarPose pose) async {
  final inputs = geometry.eyeShapeInputs(pose);
  // Gaze moves the socket region. Only its expression changes the distance tile.
  final key = (inputs.left, inputs.right, inputs.arc, inputs.slit);
  final previous = _eyeSockets[volume];
  final pending = previous?.key == key
      ? previous!.pending
      : loadInRenderZone(() async {
          final eyes = geometry
              .eyeShapes(pose, materialSockets: true, applyGaze: false)
              .toList();
          final webSockets = geometry.webMaterialSockets(pose);
          final bounds = geometry.happySocketBounds(pose, applyGaze: false);
          final sockets = <FluffySocket>[];
          final count = math.min(eyes.length, volume.eyePlanes.length);
          for (var i = 0; i < count; i++) {
            final Rect? box = webSockets?[i].bounds ?? bounds?[i];
            Uint8List? alpha;
            if (webSockets != null) {
              alpha = AvatarGeometry.materialSocketAlpha(webSockets[i]);
            } else if (box != null) {
              alpha = await _happySocketAlpha(geometry, i * 2 - 1, box);
            }
            sockets.add(FluffySocket(
                eyes[i],
                volume.socketDepth(
                        volume.eyePlanes[i].center, geometry.eyeScale) +
                    .8,
                bounds: box,
                plainPill: inputs.arc == 0 && inputs.slit == 0,
                canvasAlpha: alpha));
          }
          return sockets;
        });
  _eyeSockets[volume] = (key: key, pending: pending);
  final (sockets, error, stack) = await pending;
  if (sockets == null) {
    if (identical(_eyeSockets[volume]?.pending, pending)) {
      _eyeSockets[volume] = null;
    }
    Error.throwWithStackTrace(error!, stack!);
  }
  return [for (final socket in sockets) socket.shift(inputs.gaze)];
}

Future<FluffyBodyImage?> renderFluffyBody(
  AvatarGeometry geometry,
  AvatarVolume volume,
  AvatarPose pose,
  Color color,
  Color ink,
  double pixelsPerUnit, {
  bool Function()? isObsolete,
}) async {
  final bodyScale = AvatarPainter.scaleForBody(pose);
  if (bodyScale <= .001 ||
      !pixelsPerUnit.isFinite ||
      pixelsPerUnit <= 0 ||
      isObsolete?.call() == true) {
    return null;
  }
  final depth = math.max(.5, volume.maxDepth / 2);
  final width = volume.bounds.width / 2;
  final height = volume.bounds.height / 2;
  final radius =
      (math.sqrt(width * width + height * height + depth * depth) + 4)
          .ceilToDouble();
  // The coat is rasterized before the body-to-mark transform is applied.
  final density = pixelsPerUnit;
  final pixels = (2 * radius * density).ceil().clamp(32, 1024);
  final cell = fluffyDetail(density).cell;
  final variants = _meshes[volume] ??= {};
  // The same cell width can be drawn with either set of body triangles
  // when the widget crosses the socket detail threshold.
  final pending = variants.putIfAbsent(
      cell,
      () => loadInRenderZone(() async {
            final mesh = await FluffyMesh.bakeOffThread(volume,
                cell: cell, eyeScale: cell <= 2 ? geometry.eyeScale : null);
            final strands = FluffyStrands(volume, mesh);
            if (!kIsWeb) strands.prepareGeometry();
            return strands;
          }));
  // Texture decoding and mesh preparation are independent. Keep both alive
  // for other avatars even when this frame is superseded.
  final fiberTexture = ink.a == 0 || volume.eyePlanes.isEmpty
      ? null
      : loadInRenderZone(() => FiberTexture.socket);
  final sockets = ink.a == 0
      ? const <FluffySocket>[]
      : await _socketsFor(geometry, volume, pose);
  final (mesh, error, stack) = await pending;
  if (mesh == null) {
    if (identical(variants[cell], pending)) variants.remove(cell);
    Error.throwWithStackTrace(error!, stack!);
  }
  if (isObsolete?.call() == true) return null;
  SocketFibers? fibers;
  if (fiberTexture != null) {
    final (texture, error, stack) = await fiberTexture;
    if (texture == null) Error.throwWithStackTrace(error!, stack!);
    fibers = texture;
    if (isObsolete?.call() == true) return null;
  }
  return _renderImage((
    geometry: mesh,
    sockets: sockets,
    fibers: fibers,
    frame: (
      view: (yaw: pose.yaw, pitch: pose.pitch),
      color: srgbColor(color),
      ink: srgbColor(ink),
      pixels: pixels,
      radius: radius,
      density: density,
    ),
  ), Rect.fromCircle(center: volume.bounds.center, radius: radius),
      reuseWorker: true, isObsolete: isObsolete);
}

Future<FluffyBodyImage> renderFluffyMark(
    AvatarVolume volume, Color color, double pixelsPerUnit,
    {bool Function()? isObsolete}) async {
  if (isObsolete?.call() == true) throw const _CoatCancelled();
  final placement = volume.markPlacement!;
  final density = SurfaceRenderer.outlineDensity(volume, pixelsPerUnit);
  final width = volume.bounds.width / 2, height = volume.bounds.height / 2;
  final depth = math.max(.5, volume.maxDepth / 2);
  final radius =
      (math.sqrt(width * width + height * height + depth * depth) + 4)
          .ceilToDouble();
  final cell = fluffyDetail(density).cell;
  final mesh = FluffyStrands(volume, FluffyMesh.bake(volume, cell: cell));
  final center = placement.center +
      (volume.bounds.center - const Offset(50, 50)) / placement.scale;
  return _renderMark(mesh, radius, density, color,
      Rect.fromCircle(center: center, radius: radius / placement.scale),
      isObsolete: isObsolete);
}

Future<FluffyBodyImage> renderFluffyCapsule(
    Rect bounds, Color color, double pixelsPerUnit,
    {bool Function()? isObsolete}) async {
  if (isObsolete?.call() == true) throw const _CoatCancelled();
  const radius = 12.0;
  final aspect = (1000 * bounds.height / bounds.width).round() / 1000;
  final halfHeight = radius * aspect;
  final stem = math.max(0.0, halfHeight - radius);
  final unit = bounds.width / (2 * radius);
  final density = SurfaceRenderer.capsuleDensity(bounds, pixelsPerUnit);
  final extent = (math.sqrt(2 * radius * radius + halfHeight * halfHeight) + 4)
      .ceilToDouble();
  final cell = fluffyDetail(density).cell;
  // Scaled and recolored marks share the same canonical capsule mesh.
  final key = (aspect, cell);
  final mesh = _capsuleMeshes.remove(key) ??
      FluffyStrands.capsule(
          radius, stem, FluffyMesh.capsule(radius, stem, cell: cell));
  _capsuleMeshes[key] = mesh;
  if (_capsuleMeshes.length > 8) {
    _capsuleMeshes.remove(_capsuleMeshes.keys.first);
  }
  return _renderMark(mesh, extent, density, color,
      Rect.fromCircle(center: bounds.center, radius: extent * unit),
      isObsolete: isObsolete);
}

Future<FluffyBodyImage> _renderMark(FluffyStrands mesh, double radius,
        double density, Color color, Rect bounds,
        {bool Function()? isObsolete}) =>
    _renderImage((
      geometry: mesh,
      sockets: const [],
      fibers: null,
      frame: (
        view: (yaw: 0, pitch: 0),
        color: srgbColor(color),
        ink: const Color(0),
        pixels: (2 * radius * density).ceil().clamp(32, 1024),
        radius: radius,
        density: density,
      ),
    ), bounds, isObsolete: isObsolete);

Future<FluffyBodyImage> _renderImage(_CoatJob job, Rect bounds,
    {bool reuseWorker = false, bool Function()? isObsolete}) async {
  final pixels = job.frame.pixels;
  final Uint8List bytes;
  final mips = FiberTexture.rootMips;
  final bands = pixels < 160 ? 1 : 4;
  if (kIsWeb) {
    if (isObsolete?.call() == true) throw const _CoatCancelled();
    final frame = job.frame;
    final gpuPixels = renderWebFluffy(job.geometry, job.sockets, job.fibers,
        frame.view, frame.color, frame.ink, pixels, frame.radius, frame.density,
        trackBodySpeed: reuseWorker);
    if (gpuPixels != null) {
      return (
        image: await decodeRenderPixels(gpuPixels, pixels, pixels),
        bounds: bounds
      );
    }
    // Flutter compute runs on the browser's main isolate. Yield to its event
    // loop between stages while retaining the same visibility buffers.
    final steps = _renderSteps(
        job.geometry, job.sockets, job.fibers, job.frame, mips, 0, pixels);
    final slice = Stopwatch()..start();
    late Uint8List rendered;
    for (final step in steps) {
      if (step == null) {
        if (slice.elapsedMicroseconds >= 8000) {
          await Future<void>.delayed(Duration.zero);
          if (isObsolete?.call() == true) throw const _CoatCancelled();
          slice.reset();
        }
      } else {
        rendered = step;
      }
    }
    bytes = rendered;
  } else if (reuseWorker && bands == 1) {
    bytes = await _CoatWorker.render(job, mips);
  } else if (bands == 1) {
    bytes = await compute(_renderBand, (job, mips, 0, pixels));
  } else {
    final tiles = await Future.wait([
      for (var i = 0; i < bands; i++)
        compute(_renderBand,
            (job, mips, i * pixels ~/ bands, (i + 1) * pixels ~/ bands)),
    ]);
    bytes = Uint8List(pixels * pixels * 4);
    var at = 0;
    for (final tile in tiles) {
      bytes.setRange(at, at + tile.length, tile);
      at += tile.length;
    }
  }
  if (isObsolete?.call() == true) throw const _CoatCancelled();
  return (
    image: await decodeRenderPixels(bytes, pixels, pixels),
    bounds: bounds
  );
}

Uint8List _renderBand((_CoatJob, List<Uint8List>, int, int) band) {
  final (job, mips, startRow, endRow) = band;
  return _renderPixels(
      job.geometry, job.sockets, job.fibers, job.frame, mips, startRow, endRow);
}

Uint8List _renderPixels(
    FluffyStrands geometry,
    List<FluffySocket> sockets,
    SocketFibers? fibers,
    _CoatFrame frame,
    List<Uint8List> mips,
    int startRow,
    int endRow) {
  return _renderSteps(geometry, sockets, fibers, frame, mips, startRow, endRow)
      .last!;
}

Iterable<Uint8List?> _renderSteps(
    FluffyStrands geometry,
    List<FluffySocket> sockets,
    SocketFibers? fibers,
    _CoatFrame frame,
    List<Uint8List> mips,
    int startRow,
    int endRow) {
  return FluffyFrame(geometry, rootMips: mips).renderSteps(
    frame.view,
    frame.color,
    pixels: frame.pixels,
    startRow: startRow,
    endRow: endRow,
    radius: frame.radius,
    scale: frame.density,
    fineSockets: fluffyDetail(frame.density).fineSockets,
    ink: frame.ink,
    socketFibers: fibers,
    socket: sockets.isEmpty
        ? null
        : (point, z, normalZ, {withGradient = true}) {
            for (final socket in sockets) {
              final sample =
                  socket.sample(point, z, normalZ, withGradient: withGradient);
              if (sample != null) return sample;
            }
            return null;
          },
  );
}

typedef _WorkerRequest = (
  int,
  FluffyStrands?,
  List<FluffySocket>?,
  SocketFibers?,
  _CoatFrame
);

/// Retains one mesh for consecutive small body frames. Larger frames still
/// draw independent row bands so they can use several cores.
class _CoatWorker {
  _CoatWorker(List<Uint8List> mips) {
    _start(mips);
  }

  static _CoatWorker? _active;
  final _responses = ReceivePort();
  final _ready = Completer<SendPort>();
  final _pending = <int, Completer<Uint8List>>{};
  Isolate? _isolate;
  Timer? _idle;
  FluffyStrands? _geometry;
  List<FluffySocket>? _sockets;
  SocketFibers? _fibers;
  int _nextId = 0;
  bool _closed = false;

  static Future<Uint8List> render(_CoatJob job, List<Uint8List> mips) async {
    final (bytes, error, stack) = await loadInRenderZone(() {
      final worker = _active ??= _CoatWorker(mips);
      return worker._submit(job);
    });
    if (bytes == null) Error.throwWithStackTrace(error!, stack!);
    return bytes;
  }

  void _start(List<Uint8List> mips) {
    _responses.listen(_receive);
    Isolate.spawn(_run, (_responses.sendPort, mips),
            onExit: _responses.sendPort, onError: _responses.sendPort)
        .then(
      (isolate) {
        if (_closed) {
          isolate.kill();
        } else {
          _isolate = isolate;
        }
      },
      onError: (Object error, StackTrace trace) => _close(error, trace),
    );
  }

  Future<Uint8List> _submit(_CoatJob job) {
    _idle?.cancel();
    final output = Completer<Uint8List>();
    final id = ++_nextId;
    _pending[id] = output;
    _ready.future.then((port) {
      if (!_closed) {
        final geometry =
            identical(_geometry, job.geometry) ? null : job.geometry;
        try {
          final sockets = identical(_sockets, job.sockets) ? null : job.sockets;
          final fibers = identical(_fibers, job.fibers) ? null : job.fibers;
          port.send((id, geometry, sockets, fibers, job.frame));
          _fibers = job.fibers ?? _fibers;
          _geometry = job.geometry;
          _sockets = job.sockets;
        } catch (error, trace) {
          _pending.remove(id)?.completeError(error, trace);
        }
      }
    }, onError: (Object _, StackTrace __) {
      // Closing the worker completes every submitted frame.
    });
    return output.future;
  }

  void _receive(Object? message) {
    switch (message) {
      case SendPort port:
        _ready.complete(port);
      case (int id, TransferableTypedData bytes):
        _pending.remove(id)?.complete(bytes.materialize().asUint8List());
      case (int id, String error, String trace):
        _pending.remove(id)?.completeError(RemoteError(error, trace));
      case _:
        _close(StateError('Fluffy raster worker stopped.'), StackTrace.current);
    }
    if (_pending.isEmpty && !_closed) {
      _idle?.cancel();
      _idle = Timer(
          const Duration(seconds: 5),
          () => _close(
              StateError('Fluffy raster worker expired.'), StackTrace.current));
    }
  }

  void _close(Object error, StackTrace trace) {
    _closed = true;
    if (identical(_active, this)) _active = null;
    _idle?.cancel();
    _responses.close();
    _isolate?.kill();
    if (!_ready.isCompleted) _ready.completeError(error, trace);
    for (final output in _pending.values) {
      output.completeError(error, trace);
    }
    _pending.clear();
  }

  static void _run((SendPort, List<Uint8List>) config) {
    final (responses, mips) = config;
    final requests = ReceivePort();
    responses.send(requests.sendPort);
    FluffyStrands? cached;
    List<FluffySocket> cachedSockets = const [];
    SocketFibers? cachedFibers;
    requests.listen((message) {
      final (id, mesh, sockets, fibers, frame) = message as _WorkerRequest;
      if (mesh != null) cached = mesh;
      if (sockets != null) cachedSockets = sockets;
      if (fibers != null) cachedFibers = fibers;
      try {
        final bytes = _renderPixels(
            cached!, cachedSockets, cachedFibers, frame, mips, 0, frame.pixels);
        responses.send((id, TransferableTypedData.fromList([bytes])));
      } catch (error, trace) {
        responses.send((id, error.toString(), trace.toString()));
      }
    });
  }
}
