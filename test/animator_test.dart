import 'dart:math' as math;
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:open_bot_avatar/open_bot_avatar.dart';

void main() {
  test('custom animation loops can ease and prune transition history', () {
    expect(avatarMoodProgress(avatarMoodTransitionDuration / 2), .5);
    expect(avatarMoodProgress(avatarMoodTransitionDuration * 2), 1);
    const blend = AvatarMotionBlend(
      state: AvatarState.waiting,
      stateAge: .25,
      progress: .5,
      previous: AvatarMotionBlend(state: AvatarState.idle, progress: .98),
    );
    final settled = settleAvatarMotionBlend(blend)!;
    expect(settled.state, AvatarState.waiting);
    expect(settled.stateAge, .25);
    expect(settled.progress, .5);
    expect(settled.previous, isNull);
  });

  test('replacing a custom state keeps its age and uses the new definition',
      () {
    final animator = AvatarAnimator();
    final initial = AvatarStateDefinition(
        id: 'custom', startAge: 2, builder: (context) => AvatarPose(roll: 10));
    final replacement = AvatarStateDefinition(
        id: 'custom',
        startAge: 8,
        builder: (context) =>
            AvatarPose(roll: 20 + (context.mood == AvatarMood.happy ? 10 : 0)));
    animator.step(now: 1, state: initial, mood: AvatarMood.neutral);
    final update =
        animator.step(now: 1.25, state: replacement, mood: AvatarMood.neutral);
    expect(update.state, same(replacement));
    expect(update.stateAge, 2.25);
    expect(update.moving, isFalse);
    expect(update.poseAt(avatarId: 'mug', time: 1.25).roll, 20);

    final transition =
        animator.step(now: 1.5, state: replacement, mood: AvatarMood.happy);
    expect(transition.stateAge, 2.5);
    expect(transition.moving, isTrue);
    expect(transition.poseAt(avatarId: 'mug', time: 1.5).roll, 20);
    final settled =
        animator.step(now: 3, state: replacement, mood: AvatarMood.happy);
    expect(settled.poseAt(avatarId: 'mug', time: 3).roll, 30);
  });

  test('legacy presets participate in interrupted animator transitions', () {
    final animator = AvatarAnimator();
    final thinking = animator.step(now: 1, motion: AvatarMotion.thinking);
    expect(thinking.state, AvatarState.thinking);
    expect(thinking.mood, AvatarMood.neutral);
    expect(thinking.moving, isFalse);

    final happy = animator.step(now: 1.1, motion: AvatarMotion.happy);
    expect(happy.state, AvatarState.idle);
    expect(happy.mood, AvatarMood.happy);
    expect(happy.motionBlend?.state, AvatarState.thinking);
    expect(happy.motionBlend?.stateAge, closeTo(.1, 1e-12));

    final waiting = animator.step(
        now: 1.2, motion: AvatarMotion.happy, state: AvatarState.waiting);
    expect(waiting.state, AvatarState.waiting);
    expect(waiting.mood, AvatarMood.happy);
    expect(waiting.motionBlend?.previous?.state, AvatarState.thinking);
    expect(waiting.motionBlend?.previous?.progress,
        closeTo(.14307310225677572, 1e-12));

    final neutral = animator.step(
        now: 1.21,
        motion: AvatarMotion.thinking,
        state: AvatarState.waiting,
        mood: AvatarMood.neutral);
    expect(neutral.state, AvatarState.waiting);
    expect(neutral.mood, AvatarMood.neutral);
    expect(neutral.stateAge, closeTo(.01, 1e-12));
    expect(neutral.motionBlend?.state, AvatarState.waiting);
    expect(neutral.motionBlend?.mood, AvatarMood.happy);
  });

  test('pointer gaze respects eye origin and minimum reach', () {
    const bounds = Rect.fromLTWH(30, 45, 80, 80);
    const eyes = Offset(.25, .75);
    expect(
      avatarPointerGaze(const Offset(50, 105), bounds, origin: eyes),
      Offset.zero,
    );
    final gaze = avatarPointerGaze(
      const Offset(210, 105),
      bounds,
      origin: eyes,
    );
    expect(gaze.dx, closeTo(.7615941559557649, 1e-12));
    expect(gaze.dy, 0);
  });

  test('follow uses the reference interpolation when changing direction', () {
    final next = stepAvatarFollow(
        (direction: const Offset(.4, -.4), attention: .5),
        const Offset(-.7, .7),
        .1);
    final expected = .4 + (-.7 - .4) * (1 - math.exp(-.1 / .12));
    expect(next.state.direction, Offset(expected, -expected));
    expect(next.state.attention, closeTo(.6417343447131054, 1e-12));
    expect(next.moving, isTrue);
  });

  test('follow integrates elapsed time and supports immediate release', () {
    const target = Offset(.6, -.4);
    final first = stepAvatarFollow(avatarFollowRest, target, .05);
    final second = stepAvatarFollow(first.state, target, .05);
    final combined = stepAvatarFollow(avatarFollowRest, target, .1);
    expect(second.moving, isTrue);
    expect(
        second.state.direction.dx, closeTo(combined.state.direction.dx, 1e-12));
    expect(
        second.state.direction.dy, closeTo(combined.state.direction.dy, 1e-12));
    expect(
        avatarFollowGaze(second.state)!.weight, closeTo(.195507525245, 1e-12));
    final release =
        stepAvatarFollow(second.state, null, 0, reducedMotion: true);
    expect(release.moving, isFalse);
    expect(avatarFollowGaze(release.state), isNull);
  });

  test('gaze eases toward the supplied target before the pose clamps it', () {
    const target = Offset(2, -3);
    final follow = stepAvatarFollow(avatarFollowRest, target, .12);
    expect(follow.state.direction.dx, closeTo(1.130803582986, 1e-12));
    expect(follow.state.direction.dy, closeTo(-1.696205374479, 1e-12));
    final animator = AvatarAnimator();
    final step = animator.step(now: 0, target: target, reducedMotion: true);
    expect(step.gaze, target);
    expect(step.poseAt(avatarId: 'mug').gaze, const Offset(1, -1));
  });

  test('opposite finite gaze targets do not overflow during easing', () {
    final animator = AvatarAnimator();
    animator.step(now: 0, target: const Offset(1e308, 0), reducedMotion: true);
    final step = animator.step(now: .1, target: const Offset(-1e308, .5));
    expect(step.gaze!.isFinite, isTrue);
    expect(step.gaze!.dx, lessThan(-1));
    expect(step.poseAt(avatarId: 'mug').gaze.dx, closeTo(-.7, 1e-12));
  });

  test('animator matches the reference across interrupted transitions', () {
    final animator = AvatarAnimator();
    // age, gaze weight, transition, yaw, roll, arc, dots and bang from e10afe4.
    const expected = [
      [3.87, 0, 1, -.257436898809, -.848627839667, 0, 0, 0],
      [3.97, .195507525245, 1, -.179562359782, -.973263391074, 0, 0, 0],
      [4.03, .371331675393, 0, -.099465177981, -1.043914372358, 0, 0, 0],
      [
        0,
        .597543188735,
        0,
        -.130692178406,
        -1.143485989281,
        .118075801749,
        0,
        0
      ],
      [
        0,
        .444469783729,
        0,
        -.157943783759,
        -.965868398547,
        .166928745676,
        0,
        0
      ],
      [
        0,
        .444469783729,
        0,
        -.138419358765,
        -1.478858465878,
        .143045732176,
        .143073102257,
        0
      ],
      [
        0,
        .379358328496,
        0,
        -.149960531606,
        -1.478100355527,
        .844435252004,
        .140987488521,
        .014577259475
      ],
      [.44, .216159117195, 1, -.252019521151, .705548797561, 0, 0, 0],
      [0, 1, 1, -.3, 3, 0, 0, 0],
    ];
    const times = [0.0, .10, .16, .25, .31, .41, .44, .88, 1.1];
    const states = [
      AvatarState.done,
      AvatarState.done,
      AvatarState.done,
      AvatarState.working,
      AvatarState.thinking,
      AvatarState.blocked,
      AvatarState.idle,
      AvatarState.idle,
      AvatarState.working,
    ];
    final poses = <AvatarAnimationStep>[];
    for (final (i, now) in times.indexed) {
      final step = animator.step(
        now: now,
        state: states[i],
        mood: i == 2 || i == 3 ? AvatarMood.happy : AvatarMood.neutral,
        target: switch (i) {
          1 || 2 => const Offset(.6, -.4),
          3 => const Offset(-.8, .8),
          8 => const Offset(.5, .7),
          _ => null,
        },
        holdGaze: i == 5,
        reducedMotion: i == 8,
      );
      poses.add(step);
      final pose = step.poseAt(avatarId: 'mug', time: now);
      final actual = [
        step.stateAge,
        step.gazeWeight,
        step.transition,
        pose.yaw,
        pose.roll,
        pose.arc,
        pose.dots,
        pose.bang,
      ];
      for (final (field, value) in actual.indexed) {
        expect(value, closeTo(expected[i][field], 1e-10),
            reason: 'step $i, field $field');
      }
    }
    expect(poses.last.moving, isFalse);
    expect(poses.last.motionBlend, isNull);
    expect(poses.last.reducedMotion, isTrue);
    expect(poses.last.gaze, const Offset(.5, .7));
    final interrupted = poses[5];
    expect(interrupted.state, AvatarState.blocked);
    expect(interrupted.motionBlend?.state, AvatarState.thinking);
    expect(interrupted.motionBlend?.previous?.state, AvatarState.working);
    animator.reset();
    final replay = animator.step(now: 0, state: AvatarState.done);
    expect(replay.stateAge, poses.first.stateAge);
    expect(replay.gaze, isNull);
    expect(poses.first.poseAt(avatarId: 'mug').yaw,
        closeTo(expected.first[3], 1e-10));
  });
}
