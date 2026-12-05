import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_bot_avatar/open_bot_avatar.dart';

List<double> values(AvatarPose p) => [
      p.yaw,
      p.pitch,
      p.roll,
      p.lift,
      p.sx,
      p.sy,
      p.gaze.dx,
      p.gaze.dy,
      p.blink,
      p.squintLeft,
      p.squintRight,
      p.arc,
      p.slit,
      p.ribbons,
      p.cage,
      p.sweep,
      p.dots,
      p.bang,
    ];

void main() {
  test('custom states receive signed explicit ages during pose sampling', () {
    AvatarStateDefinition state(String id) => AvatarStateDefinition(
          id: id,
          startAge: 2,
          builder: (context) => context.pose(lift: context.stateAge),
        );
    final current = state('current');
    final previous = state('previous');
    expect(
        computeAvatarPose(avatarId: 'mug', state: current, stateAge: -.75).lift,
        -.75);
    expect(computeAvatarPose(avatarId: 'mug', state: current).lift, 2);
    expect(
        computeAvatarPose(
          avatarId: 'mug',
          state: current,
          stateAge: 1,
          motionBlend: AvatarMotionBlend(
            state: previous,
            mood: AvatarMood.neutral,
            stateAge: -3,
            progress: .5,
          ),
        ).lift,
        -1);
  });

  test('custom states can distinguish an unspecified age from zero', () {
    final providedAges = <double?>[];
    final state = AvatarStateDefinition(
      id: 'optional-age',
      builder: (context) {
        providedAges.add(context.explicitStateAge);
        return context.base;
      },
    );
    computeAvatarPose(
      avatarId: 'mug',
      state: state,
      motionBlend: AvatarMotionBlend(
        state: state,
        stateAge: 5,
        progress: .5,
      ),
    );
    computeAvatarPose(avatarId: 'mug', state: state, stateAge: 0);
    expect(providedAges, [null, null, 0]);
  });

  test('custom eye arcs use upstream gaze interpolation', () {
    for (final (arc, expected) in [(1.2, .28), (-.2, 1.12)]) {
      final pose = computeAvatarPose(
        avatarId: 'mug',
        state: AvatarStateDefinition(
          id: 'custom-arc',
          builder: (context) => context.base
            ..arc = arc
            ..gaze = const Offset(.4, 0),
        ),
        reducedMotion: true,
        lookAt: const Offset(1, 0),
      );
      expect(pose.gaze.dx, closeTo(expected, 1e-12));
    }
  });

  test('built-in names can be validated before resolving a stored look', () {
    for (final state in AvatarState.values) {
      expect(isAvatarState(state), isTrue);
      expect(isAvatarState(state.name), isTrue);
    }
    for (final mood in AvatarMood.values) {
      expect(isAvatarMood(mood), isTrue);
      expect(isAvatarMood(mood.name), isTrue);
    }
    final custom = AvatarStateDefinition(id: 'custom', builder: (c) => c.base);
    for (final invalid in [null, '', 'Idle', ' idle', 'happy', 0, custom]) {
      expect(isAvatarState(invalid), isFalse);
    }
    for (final invalid in [null, '', 'Happy', 'happy ', 'thinking', 0]) {
      expect(isAvatarMood(invalid), isFalse);
    }
  });

  test('look values from storage resolve independently of the legacy preset',
      () {
    expect(resolveAvatarLook(state: 'done', mood: 'unknown', motion: 'happy'),
        (state: AvatarState.done, mood: AvatarMood.happy));
    expect(resolveAvatarLook(state: 0, mood: 'neutral', motion: 'thinking'),
        (state: AvatarState.thinking, mood: AvatarMood.neutral));
    expect(resolveAvatarLook(),
        (state: AvatarState.idle, mood: AvatarMood.neutral));
    final custom = AvatarStateDefinition(id: 'custom', builder: (c) => c.base);
    expect(resolveAvatarLook(state: custom, mood: AvatarMood.happy),
        (state: custom, mood: AvatarMood.happy));
  });

  test('exported pose timings and resting view are used by built-in motion',
      () {
    final rest = AvatarPose();
    expect(rest.yaw, avatarBaseYaw);
    expect(rest.pitch, avatarBasePitch);
    expect(AvatarState.done.startAge, avatarDoneTurnSeconds);
    expect(avatarDoneCycleSeconds, 6.2);
    AvatarPose sample(double age) => computeAvatarPose(
        avatarId: 'mug', state: AvatarState.done, stateAge: age);
    expect(sample(avatarDoneTurnSeconds - .1).ribbons, greaterThan(0));
    expect(sample(avatarDoneTurnSeconds).ribbons, 0);
  });

  test('partial custom poses preserve base values for the current mood', () {
    final state = AvatarStateDefinition(
      id: 'turn',
      builder: (context) => context.pose(yaw: .25),
    );
    final pose = computeAvatarPose(
      avatarId: 'mug',
      state: state,
      mood: AvatarMood.happy,
      reducedMotion: true,
    );
    expect(pose.yaw, .25);
    expect(pose.pitch, AvatarPose().pitch);
    expect(pose.arc, 1);
  });

  test('pose parity across state, mood, clock, gaze and accessibility', () {
    final entries =
        (jsonDecode(_reference) as List<Object?>).cast<Map<String, Object?>>();
    for (final sample in entries) {
      final look = sample['look'] == true;
      final actual = values(computeAvatarPose(
        avatarId: sample['id']! as String,
        state: AvatarState.values.byName(sample['state']! as String),
        mood: AvatarMood.values.byName(sample['mood']! as String),
        time: (sample['time']! as num).toDouble(),
        stateAge: (sample['stateAge'] as num?)?.toDouble(),
        reducedMotion: sample['reducedMotion']! as bool,
        lookAt: look ? const Offset(.75, -.33) : null,
        gazeWeight: .61,
        view: look ? (yaw: 1.2, pitch: -.3) : null,
      ));
      final expected = (sample['expected']! as List<Object?>).cast<num>();
      for (var i = 0; i < actual.length; i++) {
        expect(actual[i], closeTo(expected[i], 1e-10),
            reason:
                '${sample['id']} ${sample['state']} ${sample['mood']} ${sample['time']} ${sample['reducedMotion']} field $i');
      }
    }
  });
  test('custom pose fallbacks preserve the input pose', () {
    final source = AvatarPose(
        yaw: double.nan,
        roll: double.infinity,
        gaze: const Offset(double.nan, .5))
      ..showMark(AvatarMark.dots, .8);
    final state = AvatarStateDefinition(id: 'custom', builder: (_) => source);
    final pose = computeAvatarPose(
        avatarId: 'mug', state: state, lookAt: const Offset(.5, 0));
    expect(pose.yaw, closeTo(.16, 1e-10));
    expect(pose.roll, 0);
    expect(pose.gaze, const Offset(.35, 0));
    expect(pose.dots, .8);
    expect(source.yaw.isNaN, isTrue);
    expect(source.gaze.dy, .5);
  });

  test('explicit pose blends also work with motion reduced', () {
    final outgoing = AvatarStateDefinition(
      id: 'outgoing',
      builder: (context) => context.pose(yaw: context.live == 0 ? .2 : .9),
    );
    final incoming = AvatarStateDefinition(
      id: 'incoming',
      builder: (context) => context.pose(yaw: context.live == 0 ? .6 : 1.4),
    );
    final pose = computeAvatarPose(
      avatarId: 'mug',
      state: incoming,
      reducedMotion: true,
      motionBlend: AvatarMotionBlend(state: outgoing, progress: .25),
    );
    expect(pose.yaw, closeTo(.3, 1e-10));
  });

  test('pose blend preserves reference yaw interpolation and ribbon direction',
      () {
    final active = AvatarPose(yaw: -3, sweep: 30, ribbons: 1, cage: 1);
    final idle = AvatarPose(yaw: 3);
    final mid = AvatarPose.blend(active, idle, .5);
    expect(mid.yaw, 0);
    expect(mid.ribbons, .5);
    expect(mid.sweep, 30);
    expect(mid.cage, 1);
    expect(AvatarPose.blend(active, idle, 2).yaw, 3);

    final hidden = AvatarPose(ribbons: -.2, sweep: -5, cage: .4);
    final fading = AvatarPose.blend(active, hidden, .5);
    expect(fading.sweep, active.sweep);
    expect(fading.cage, active.cage);

    final hiddenDestination = AvatarPose(sweep: 8, cage: .8);
    final hiddenBlend = AvatarPose.blend(hidden, hiddenDestination, .5);
    expect(hiddenBlend.sweep, hiddenDestination.sweep);
    expect(hiddenBlend.cage, hiddenDestination.cage);
  });

  test('pose blend uses the reference arithmetic for each gaze axis', () {
    final a = AvatarPose(gaze: const Offset(.4, -.4));
    final b = AvatarPose(gaze: const Offset(-.7, .7));
    expect(AvatarPose.blend(a, b, .7).gaze, const Offset(-.37, .37));
  });
}

// Numeric pose vectors from Open Bot Avatar e10afe4.
const _reference = r'''[
{"id":"mug","state":"idle","mood":"neutral","time":2.8,"stateAge":2.8,"reducedMotion":false,"look":false,"expected":[-0.359326962521,0.188599101848,0.635929838497,-0.58761288528,0.997553548706,1.003669676941,0,0,0.826206107875,0,0,0,0,0,0,0,0,0]},
{"id":"mug","state":"idle","mood":"happy","time":0.42,"stateAge":0.42,"reducedMotion":true,"look":true,"expected":[0.9,-0.1,0,0,1,1,0,0,0,0,0,1,0,0,0,0,0,0]},
{"id":"mug","state":"thinking","mood":"neutral","time":2.8,"stateAge":2.8,"reducedMotion":false,"look":false,"expected":[-0.191438809714,0.28,-6.394694750502,-0.225071765098,1,1,0.556117016985,-0.8,0,0.22,0.252112594476,0,0,0,0,0,1,0]},
{"id":"mug","state":"thinking","mood":"happy","time":0.42,"stateAge":0.42,"reducedMotion":true,"look":true,"expected":[1.02,-0.02,-5,0,1,1,0.55,-0.8,0,0.22,0.32,1,0,0,0,0,1,0]},
{"id":"mug","state":"working","mood":"neutral","time":2.8,"stateAge":2.8,"reducedMotion":false,"look":false,"expected":[-0.326057010326,0.15,3.136507554288,-0.189986195762,1.005812045886,0.988700726582,0.011568161575,0.216509614505,0,0.25,0.25,0,0,0.534637389705,0,6.257143206001,0,0]},
{"id":"mug","state":"working","mood":"happy","time":0.42,"stateAge":0.42,"reducedMotion":true,"look":true,"expected":[0.9,-0.15,3,0,1.005,0.99,0.15,0.3,0,0.25,0.25,1,0,0,0,0,0,0]},
{"id":"mug","state":"waiting","mood":"neutral","time":2.8,"stateAge":2.8,"reducedMotion":false,"look":false,"expected":[-0.304006840317,0.22,7.518764689767,-0.345304404454,1,1,0.61058238284,0.1,0,0,0,0,1,0,0,0,0,0]},
{"id":"mug","state":"waiting","mood":"happy","time":0.42,"stateAge":0.42,"reducedMotion":true,"look":true,"expected":[0.9,-0.08,7,0,1,1,0.5,0.1,0,0,0,1,0,0,0,0,0,0]},
{"id":"mug","state":"blocked","mood":"neutral","time":2.8,"stateAge":2.8,"reducedMotion":false,"look":false,"expected":[-0.3,0.2,0,0,0.99,1.02,0,0,0,0,0,0,0,0,0,0,0,1]},
{"id":"mug","state":"blocked","mood":"happy","time":0.42,"stateAge":0.42,"reducedMotion":true,"look":true,"expected":[0.9,-0.1,0,0,0.99,1.02,0,0,0,0,0,1,0,0,0,0,0,1]},
{"id":"mug","state":"done","mood":"neutral","time":2.8,"stateAge":2.8,"reducedMotion":false,"look":false,"expected":[-1.236925967169,0.216719318301,0.116705286342,-2.417319712861,0.994883988704,1.038211181989,0,0,0.826206107875,0,0,0,0,1,1,53.700142892858,0,0]},
{"id":"mug","state":"done","mood":"happy","time":0.42,"stateAge":0.42,"reducedMotion":true,"look":true,"expected":[0.9,-0.1,0,0,1,1,0,0,0,0,0,1,0,0,0,0,0,0]},
{"id":"barbell","state":"done","mood":"happy","time":7.5,"stateAge":7.5,"reducedMotion":false,"look":false,"expected":[0.205962098226,0.168632339324,-0.214227181948,-2.635638398807,0.992674272249,1.043235250041,0.129583795834,-0.138552818564,0,0,0,1,0,1,1,-17.223792903627,0,0]},
{"id":"shield","state":"idle","mood":"happy","time":-14.8,"reducedMotion":false,"look":false,"expected":[-0.200126924427,0.2,3.837274425613,-2.808238766678,0.986836380781,1.026327238438,0,0,0,0,0,1,0,0,0,0,0,0]},
{"id":"controller","state":"waiting","mood":"neutral","time":-8,"stateAge":-8,"reducedMotion":false,"look":true,"expected":[1.208276504493,-0.104766,6.671747737315,-0.48658886082,1,1,0.457992057286,-0.10191,0.53339193994,0,0,0,1,0,0,0,0,0]},
{"id":"rocket","state":"working","mood":"happy","time":2.6,"reducedMotion":false,"look":true,"expected":[1.314208392241,-0.174766,3.989847945533,-0.483580490434,1.008464371543,0.984457005531,0.944435853331,0.364279970347,0,0.25,0.25,1,0,1,0,5.898060724017,0,0]},
{"id":"barbell","state":"done","mood":"neutral","time":80.2,"reducedMotion":false,"look":false,"expected":[-0.277768897728,0.204496549542,0.050672538785,-0.885813048738,0.992252212467,1.0116216813,-0.180016676802,-0.296789738117,0,0,0,0,0,0,0,0,0,0]}
]''';
