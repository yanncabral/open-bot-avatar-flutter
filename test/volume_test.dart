import 'package:flutter_test/flutter_test.dart';
import 'package:open_bot_avatar/open_bot_avatar.dart';
import 'package:open_bot_avatar/src/definition.dart';
import 'package:open_bot_avatar/src/volume.dart';

AvatarVolume volume(String id, [double depth = 6]) {
  final avatar = getAvatarExample(id)!;
  return AvatarVolume(parseAvatarPath(avatar.path), avatar.eyes, depth);
}

void main() {
  test('sets the eye plane on the rounded slab', () {
    final controller = volume('controller');
    expect(controller.eyePlanes.map((plane) => plane.height), [15, 15]);
    expect(controller.eyePlanes.every((plane) => plane.slope.distance == 0),
        isTrue);
    expect(controller.horizontalSlices, isNotEmpty);
  });

  test('projects the eyes on the mug face with opposing surface slopes', () {
    final mug = volume('mug');
    // Open Bot Avatar buildVolume at e10afe4, with its default volume factor.
    expect(mug.eyePlanes.first.height, closeTo(26.8328, .08));
    expect(mug.eyePlanes.last.height, closeTo(26.8328, .08));
    expect(mug.eyePlanes.first.slope.dx, closeTo(.29827, .01));
    expect(mug.eyePlanes.last.slope.dx, closeTo(-.29827, .01));
  });

  test('turns the barbell about the shared horizontal axis', () {
    final barbell = volume('barbell');
    expect(barbell.eyePlanes.first.height, closeTo(17, .08));
    final largest = barbell.horizontalSlices
        .map((slice) => slice.outline.getBounds().width)
        .reduce((a, b) => a > b ? a : b);
    expect(largest, closeTo(66, .08));
  });

  test('zero depth keeps the silhouette in the source plane', () {
    final flat = volume('mug', 0);
    expect(flat.horizontalSlices, isEmpty);
    expect(flat.depthSlices.single.at, 0);
    expect(flat.eyePlanes.every((plane) => plane.height == 0), isTrue);
  });
}
