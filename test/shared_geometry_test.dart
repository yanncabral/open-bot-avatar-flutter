import 'package:flutter_test/flutter_test.dart';
import 'package:open_bot_avatar/open_bot_avatar.dart';
import 'package:open_bot_avatar/src/painter.dart';

void main() {
  test('equivalent JSON definitions share geometry and keep distinct depths',
      () {
    final mug = getAvatarExample('mug')!;
    final copy = AvatarDefinition.fromJson(mug.toJson());
    final first = AvatarGeometry(mug);
    final second = AvatarGeometry(copy);
    expect(second, same(first));
    final shallow = first.volume(2);
    final regular = first.volume(6);
    expect(regular, isNot(same(shallow)));
    expect(second.volume(2), same(shallow));
    expect(second.volume(6), same(regular));

    final modified = AvatarGeometry(AvatarDefinition(
      id: mug.id,
      name: mug.name,
      path: mug.path,
      eyes: const AvatarEyes(x: 32, y: 49, spacing: 16, scale: 1.15),
    ));
    expect(modified, isNot(same(second)));
  });
}
