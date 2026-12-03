import 'package:flutter_test/flutter_test.dart';
import 'package:open_bot_avatar/open_bot_avatar.dart';
import 'package:open_bot_avatar/src/painter.dart';

void main() {
  test('eye enlargement accounts for the wider happy arc', () {
    final mug = getAvatarExample('mug')!;
    // Open Bot Avatar e10afe4 boostedEyeScale for eyes near the left rim.
    final nearRim = AvatarGeometry(AvatarDefinition(
      id: mug.id,
      name: mug.name,
      path: mug.path,
      eyes: const AvatarEyes(x: 31, y: 49, spacing: 16, scale: 1.15),
    ));
    expect(nearRim.eyeScale, closeTo(1.403, 1e-9));
    expect(nearRim.eyeOffset(const Offset(-1, 0)).dx,
        closeTo(-1.403 * 1.5 * .8, 1e-9));
  });

  test('eye enlargement follows the reference at a touching contour', () {
    final geometry = AvatarGeometry(const AvatarDefinition(
      id: 'touching-arc',
      name: 'Touching arc',
      path: 'M12 20H66V80H12Z',
      eyes: AvatarEyes(x: 49.084, y: 50, spacing: 16, scale: 1),
    ));
    expect(geometry.eyeScale, 1.38);
    expect(geometry.eyeOffset(const Offset(1, 0)).dx,
        closeTo(1.38 * .8 * 1.5, 1e-9));
  });

  test('gaze clearance is independent on each direction and axis', () {
    final mug = getAvatarExample('mug')!;
    final geometry = AvatarGeometry(AvatarDefinition(
      id: mug.id,
      name: mug.name,
      path: mug.path,
      eyes: const AvatarEyes(x: 32, y: 49, spacing: 16, scale: 1.15),
    ));
    expect(geometry.eyeScale, closeTo(1.6675, 1e-9));
    final lookLeft = geometry.eyeOffset(const Offset(-1, 1));
    final lookRight = geometry.eyeOffset(const Offset(1, -1));
    expect(lookLeft.dx, closeTo(-1.6675 * 1.5 * .6, 1e-9));
    expect(lookLeft.dy, closeTo(1.6675 * 1.1, 1e-9));
    expect(lookRight.dx, closeTo(1.6675 * 1.5, 1e-9));
    expect(lookRight.dy, closeTo(-1.6675 * 1.1, 1e-9));
  });
}
