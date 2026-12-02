import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'definition.dart';
import 'fluffy_body.dart';
import 'motion.dart';
import 'painter.dart';
import 'surface_renderer.dart';
import 'volume.dart';

/// Rasterizes a frame with the same painter as the OpenBotAvatar widget.
///
/// Pass a [pose] from [computeAvatarPose] to capture a fixed point in an
/// animation. Without a [pose], state, mood, and view compute the frame.
/// [time] is in seconds and controls the mark layout. The caller
/// owns the resulting image and should dispose it after use. Pass a [viewBox]
/// from [avatarExtent] to fit the full animation envelope inside the image.
/// The view box is clipped and centered in the square output.
Future<Image> renderAvatarImage({
  required AvatarDefinition definition,
  AvatarPose? pose,
  AvatarBehavior state = AvatarState.idle,
  AvatarMood mood = AvatarMood.neutral,
  AvatarView? view,
  double? stateAge,
  Offset? lookAt,
  double gazeWeight = 1,
  AvatarMaterial material = AvatarMaterial.flat,
  Color color = const Color(0xffff6a1a),
  Color eyeColor = const Color(0xff151515),
  int size = 100,
  double depth = 6,
  double time = 0,
  bool reducedMotion = false,
  Rect? viewBox,
}) async {
  if (size < 1) throw ArgumentError.value(size, 'size', 'Must be positive.');
  final box = viewBox ?? const Rect.fromLTWH(0, 0, 100, 100);
  if (box.isEmpty || !box.isFinite)
    throw ArgumentError.value(
        viewBox, 'viewBox', 'Must be a finite nonempty rectangle.');
  final scale = size / box.longestSide;
  final logicalSize = 100 * scale;
  if (!depth.isFinite || depth < 0 || depth > 14) {
    throw ArgumentError.value(depth, 'depth', 'Must be between 0 and 14.');
  }
  final clock = time.isFinite ? time : 0.0;
  final geometry = AvatarGeometry(definition);
  final current = AvatarFrame(
    pose ??
        computeAvatarPose(
            avatarId: definition.id,
            state: state,
            mood: mood,
            view: view,
            stateAge: stateAge,
            lookAt: lookAt,
            gazeWeight: gazeWeight,
            time: clock,
            reducedMotion: reducedMotion),
    clock,
    reducedMotion,
  );
  final volume = geometry.volume(depth);
  final marks = current.layoutMarks(volume.bounds, geometry.seed);
  final frame = ValueNotifier(
      AvatarFrame(current.pose, clock, reducedMotion, placedMarks: marks));
  SurfaceRenderer? surface;
  FluffyBodyImage? bodyImage;
  final markImages = <Object, FluffyBodyImage>{};
  final markSurfaces = <String, SurfaceRenderer>{};
  try {
    if (material != AvatarMaterial.flat && depth > 0) {
      final fluffy = material == AvatarMaterial.fluffy;
      final highQuality = logicalSize >= 140;
      Future<SurfaceRenderer?> prepare(
          AvatarVolume volume, bool highQuality) async {
        try {
          return await SurfaceRenderer.load(volume,
              highQuality: highQuality, fluffy: fluffy);
        } catch (_) {
          return null;
        }
      }

      if (fluffy) {
        bodyImage = await renderFluffyBody(
            geometry, volume, current.pose, color, eyeColor, scale);
      } else {
        surface = await prepare(volume, highQuality);
      }
      if (surface != null || fluffy) {
        final outlines = <String, ({Path path, double pixelsPerUnit})>{};
        final capsules = <Rect, double>{};
        for (final (:part, :growth) in marks) {
          final partScale = part.scale.isFinite ? part.scale : 1.0;
          final pixelsPerUnit = scale * (partScale * growth).abs();
          if (!pixelsPerUnit.isFinite || pixelsPerUnit <= 0) continue;
          final capsule = part.capsule;
          if (fluffy &&
              capsule != null &&
              !capsule.isEmpty &&
              capsule.isFinite) {
            if (capsule.height / capsule.width > 32) {
              surface ??= await prepare(volume, highQuality);
              continue;
            }
            if (pixelsPerUnit > (capsules[capsule] ?? 0)) {
              capsules[capsule] = pixelsPerUnit;
            }
            continue;
          }
          final key = part.svg;
          final path = part.outline;
          if (key == null || path == null || path.getBounds().isEmpty) continue;
          if (pixelsPerUnit > (outlines[key]?.pixelsPerUnit ?? 0)) {
            outlines[key] = (path: path, pixelsPerUnit: pixelsPerUnit);
          }
        }
        for (final MapEntry(key: capsule, value: density) in capsules.entries) {
          markImages[capsule] =
              await renderFluffyCapsule(capsule, color, density);
        }
        for (final MapEntry(key: svg, value: (:path, :pixelsPerUnit))
            in outlines.entries) {
          final model = AvatarVolume.forMark(path, svg: svg);
          if (model == null) continue;
          if (fluffy) {
            markImages[svg] =
                await renderFluffyMark(model, color, pixelsPerUnit);
          } else {
            final renderer = await prepare(
                model, SurfaceRenderer.markHighQuality(model, pixelsPerUnit));
            if (renderer != null) markSurfaces[svg] = renderer;
          }
        }
      }
    }
    final recorder = PictureRecorder();
    final outputCenter = Offset(size / 2, size / 2);
    final canvas = Canvas(recorder)
      ..clipRect(Rect.fromCenter(
        center: outputCenter,
        width: box.width * scale,
        height: box.height * scale,
      ))
      ..translate(
          size / 2 - box.center.dx * scale, size / 2 - box.center.dy * scale);
    final picture = _paintFrame(
        canvas,
        recorder,
        AvatarPainter(
          geometry: geometry,
          frame: frame,
          depth: depth,
          material: material,
          color: color,
          eyeColor: eyeColor,
          surface: surface,
          bodyImage: bodyImage,
          markSurfaces: markSurfaces,
          markImages: markImages,
        ),
        logicalSize);
    try {
      return await picture.toImage(size, size);
    } finally {
      picture.dispose();
    }
  } finally {
    surface?.dispose();
    bodyImage?.image.dispose();
    for (final mark in markImages.values) {
      mark.image.dispose();
    }
    for (final renderer in markSurfaces.values) {
      renderer.dispose();
    }
    frame.dispose();
  }
}

Picture _paintFrame(Canvas canvas, PictureRecorder recorder,
    AvatarPainter painter, double size) {
  try {
    painter.paint(canvas, Size.square(size));
  } catch (_) {
    recorder.endRecording().dispose();
    rethrow;
  }
  return recorder.endRecording();
}
