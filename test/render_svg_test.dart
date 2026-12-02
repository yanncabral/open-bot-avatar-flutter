import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_bot_avatar/open_bot_avatar.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final definition = getAvatarExample('mug')!;

  test('standalone SVG preserves material color, opacity, size, and label', () {
    final svg = renderAvatarSvg(
      definition: definition,
      color: const Color(0x80ff6a1a),
      label: 'Mug & "tea" <hot>',
      size: 120,
      reducedMotion: true,
    );
    expect(svg, startsWith('<svg xmlns="http://www.w3.org/2000/svg"'));
    expect(svg, contains('viewBox="0 0 100 100" width="120" height="120"'));
    expect(svg, contains('aria-label="Mug &amp; &quot;tea&quot; &lt;hot&gt;"'));
    expect(svg, contains('<title>Mug &amp; "tea" &lt;hot&gt;</title>'));
    expect(svg, contains('<g opacity="0.50196">'));
    expect(svg, contains('fill="#ff6a1a"'));
    expect(svg, contains('fill="#151515"'));
    expect(svg, isNot(contains('<image')));
    expect(svg, isNot(contains('@@')));
    final ids =
        RegExp(r'id="([^"]+)"').allMatches(svg).map((m) => m[1]).toSet();
    for (final match in RegExp(r'href="#([^"]+)"').allMatches(svg)) {
      expect(ids, contains(match[1]));
    }
  });

  test('SVG exports gradients for ribbons and vectors for marks', () {
    final working = renderAvatarSvg(
      definition: definition,
      pose: computeAvatarPose(
          avatarId: definition.id, state: AvatarState.working, time: 2.8),
    );
    expect(working, contains('<linearGradient'));
    expect(working, contains('fill="url(#oba-'));
    final thinking = renderAvatarSvg(
      definition: definition,
      label: '',
      reducedMotion: true,
      pose: computeAvatarPose(
          avatarId: definition.id,
          state: AvatarState.thinking,
          reducedMotion: true),
    );
    expect(thinking, contains('aria-hidden="true"'));
    expect(thinking, isNot(contains('fill="#151515"')));
    expect(RegExp('<use ').allMatches(thinking), hasLength(3));
  });

  test('SVG clamps requested display dimensions like the reference', () {
    String render(double size) => renderAvatarSvg(
          definition: definition,
          size: size,
          reducedMotion: true,
        );

    expect(render(1), contains('width="8" height="8"'));
    expect(render(5000), contains('width="4096" height="4096"'));
    expect(render(0), isNot(contains(' width="0"')));
  });

  test('SVG resolves pose options like an explicit pose', () {
    const view = (yaw: .4, pitch: .25);
    final explicit = renderAvatarSvg(
      definition: definition,
      pose: computeAvatarPose(
        avatarId: definition.id,
        state: AvatarState.waiting,
        mood: AvatarMood.happy,
        view: view,
        reducedMotion: true,
      ),
      reducedMotion: true,
    );
    expect(
      renderAvatarSvg(
        definition: definition,
        state: AvatarState.waiting,
        mood: AvatarMood.happy,
        view: view,
        reducedMotion: true,
      ),
      explicit,
    );
  });

  test('SVG exposes the requested viewBox for a padded export', () {
    final svg = renderAvatarSvg(
      definition: definition,
      viewBox: const Rect.fromLTWH(-20, -30, 160, 140),
    );
    expect(svg, contains('viewBox="-20 -30 160 140"'));
  });
}
