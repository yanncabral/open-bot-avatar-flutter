import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_bot_avatar/open_bot_avatar.dart';
import 'package:open_bot_avatar/src/painter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('flat canvas layout follows the projected slice bounds', () {
    const cases = [
      ('controller', .65, 0.0, (left: 0, top: 2, side: 95)),
      ('mug', .65, 0.0, (left: 4, top: 6, side: 89)),
      ('paint-brush', -1.15, .6, (left: -3, top: -7, side: 107)),
    ];
    for (final (id, yaw, pitch, layout) in cases) {
      final definition = [...avatarExamples, ...avatarGallery]
          .firstWhere((entry) => entry.id == id);
      final frame = ValueNotifier(AvatarFrame(
          computeAvatarPose(
            avatarId: id,
            view: (yaw: yaw, pitch: pitch),
            time: 1.25,
            stateAge: 1.25,
          ),
          1.25,
          false));
      addTearDown(frame.dispose);
      final capture = FlatCanvasFrame.capture(
          AvatarPainter(
            geometry: AvatarGeometry(definition),
            frame: frame,
            color: avatarGalleryColors[id]!,
            eyeColor: avatarDefaultEyeColor,
            depth: 6,
            material: AvatarMaterial.flat,
          ),
          96)!;
      expect(capture.layout(.96, Offset.zero), layout, reason: id);
      expect(capture.draws, isNotEmpty, reason: id);
    }
  });

  test('flat canvas keeps the reference ribbon vertices before SVG rounding',
      () {
    final definition = getAvatarExample('mug')!;
    final frame = ValueNotifier(AvatarFrame(
        computeAvatarPose(
          avatarId: definition.id,
          state: AvatarState.working,
          view: (yaw: .65, pitch: .26),
          time: 2,
          stateAge: 2,
        ),
        2,
        false));
    addTearDown(frame.dispose);
    final capture = FlatCanvasFrame.capture(
        AvatarPainter(
          geometry: AvatarGeometry(definition),
          frame: frame,
          color: avatarGalleryColors[definition.id]!,
          eyeColor: avatarDefaultEyeColor,
          depth: 6,
          material: AvatarMaterial.flat,
        ),
        96)!;
    final ribbon = capture.draws.firstWhere((draw) => draw.polygon != null);
    final vertex = ribbon.polygon!.first;
    expect(vertex.dx, closeTo(92.15490357771344, 1e-8));
    expect(vertex.dy, closeTo(59.698024976732256, 1e-8));
    expect(capture.layout(.96, Offset.zero), (left: -13, top: -13, side: 122));
  });
}
