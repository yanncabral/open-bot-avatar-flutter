import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_bot_avatar/open_bot_avatar.dart';
import 'package:open_bot_avatar/src/painter.dart' show AvatarPainter;

void main() {
  final definition = getAvatarExample('mug')!;

  testWidgets('limits drawing to 30 Hz for a small avatar and 60 Hz at 120 Hz',
      (tester) async {
    var evaluations = 0;
    final state = AvatarStateDefinition(
        id: 'counter',
        builder: (context) {
          evaluations++;
          return context.base;
        });
    Future<int> frames(double size, Duration vsync) async {
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
            child: OpenBotAvatar(
                definition: definition, state: state, size: size)),
      ));
      await tester.pump(vsync);
      evaluations = 0;
      for (var i = 0; i < 24; i++) {
        await tester.pump(vsync);
      }
      final frames = evaluations;
      await tester.pumpWidget(const SizedBox());
      return frames;
    }

    expect(await frames(100, const Duration(microseconds: 16667)),
        inInclusiveRange(11, 13));
    expect(await frames(200, const Duration(microseconds: 8333)),
        inInclusiveRange(11, 13));
    expect(await frames(200, const Duration(microseconds: 11111)), 24);
  });

  testWidgets('a muted ticker stops drawing but resumes on the advanced clock',
      (tester) async {
    var last = 0.0;
    var draws = 0;
    final state = AvatarStateDefinition(
        id: 'clock',
        builder: (context) {
          last = context.time;
          draws++;
          return context.base;
        });
    final controller = AvatarController(state: state);
    addTearDown(controller.dispose);
    Widget widget(bool enabled) => Directionality(
          textDirection: TextDirection.ltr,
          child: TickerMode(
              enabled: enabled,
              child: OpenBotAvatar(
                definition: definition,
                controller: controller,
                size: 200,
              )),
        );
    await tester.pumpWidget(widget(true));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pumpWidget(widget(false));
    final paused = draws;
    final before = last;
    await tester.pump(const Duration(seconds: 2));
    expect(draws, paused);
    controller.mood = AvatarMood.happy;
    expect(draws, greaterThan(paused));
    expect(last, before);
    await tester.pumpWidget(widget(true));
    await tester.pump(const Duration(milliseconds: 16));
    expect(last, greaterThanOrEqualTo(before + 2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('reduced motion samples host clocks on a controller update',
      (tester) async {
    final samples = <(double, double)>[];
    final controller = AvatarController(
      state: AvatarStateDefinition(
        id: 'reduced-clock',
        startAge: .25,
        builder: (context) {
          samples.add((context.time, context.stateAge));
          return context.base;
        },
      ),
    );
    addTearDown(controller.dispose);
    Widget avatar(bool reducedMotion) => Center(
          child: OpenBotAvatar(
            definition: definition,
            controller: controller,
            reducedMotion: reducedMotion,
          ),
        );
    await tester.pumpWidget(avatar(true));
    expect(samples.last, (0.0, .25));
    tester.binding.scheduleFrame();
    await tester.pump(const Duration(seconds: 2));
    controller.mood = AvatarMood.happy;
    expect(samples.last.$1, closeTo(2, .001));
    expect(samples.last.$2, closeTo(2.25, .001));
    await tester.pumpWidget(avatar(false));
    expect(samples.last.$1, closeTo(2, .001));
    await tester.pump(const Duration(milliseconds: 50));
    expect(samples.last.$1, greaterThan(2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('calm scenes keep their cadence as idle eyes move',
      (tester) async {
    Future<int> count(AvatarRenderer renderer) async {
      await tester.pumpWidget(Center(
        child: OpenBotAvatar(
          key: ValueKey(renderer),
          definition: definition,
          renderer: renderer,
          size: 200,
        ),
      ));
      final painter = tester
          .widget<CustomPaint>(find.byType(CustomPaint))
          .painter! as AvatarPainter;
      var draws = 0;
      painter.frame.addListener(() => draws++);
      for (var i = 0; i < 180; i++) {
        await tester.pump(const Duration(microseconds: 16667));
      }
      return draws;
    }

    final scene = await count(AvatarRenderer.scene);
    final canvas = await count(AvatarRenderer.canvas);
    expect(scene, inInclusiveRange(89, 92));
    expect(canvas, greaterThan(scene));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('offscreen avatars sample only on changes until they scroll near',
      (tester) async {
    var draws = 0;
    var clock = 0.0;
    final state = AvatarStateDefinition(
        id: 'viewport-clock',
        builder: (context) {
          draws++;
          clock = context.time;
          return context.base;
        });
    final avatar = AvatarController(state: state);
    final scroll = ScrollController();
    addTearDown(avatar.dispose);
    addTearDown(scroll.dispose);
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 200,
          height: 200,
          child: SingleChildScrollView(
            controller: scroll,
            child: Column(
              children: [
                const SizedBox(height: 360),
                OpenBotAvatar(
                  definition: definition,
                  controller: avatar,
                  size: 96,
                ),
                const SizedBox(height: 200),
              ],
            ),
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 50));
    final offscreen = draws;
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pump(const Duration(seconds: 2));
    expect(draws, offscreen);
    expect(tester.binding.transientCallbackCount, 0);
    avatar.mood = AvatarMood.happy;
    expect(draws, greaterThan(offscreen));
    final updated = draws;
    // The window's prewarm margin does not extend a scroll container's clip.
    scroll.jumpTo(100);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
    expect(draws, updated);
    // The top of the avatar is now 10 px inside the scroll viewport.
    scroll.jumpTo(170);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
    expect(draws, greaterThan(updated));
    expect(clock, greaterThanOrEqualTo(2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('avatars share pose time but mount with independent state ages',
      (tester) async {
    final samples = <String, (double, double)>{};
    Widget avatar(String id) => OpenBotAvatar(
          key: ValueKey(id),
          definition: definition,
          state: AvatarStateDefinition(
            id: id,
            builder: (context) {
              samples[id] = (context.time, context.stateAge);
              return context.base;
            },
          ),
        );
    Widget group(bool second) => Directionality(
          textDirection: TextDirection.ltr,
          child: Row(children: [avatar('first'), if (second) avatar('second')]),
        );
    await tester.pumpWidget(group(false));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(group(true));
    expect(samples['first']!.$1, samples['second']!.$1);
    expect(samples['first']!.$2, closeTo(1, .001));
    expect(samples['second']!.$2, 0);
    final before = samples['second']!.$1;
    await tester.pumpWidget(const SizedBox());
    tester.binding.scheduleFrame();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpWidget(group(false));
    expect(samples['first']!.$1, closeTo(before + 2, .001));
    expect(samples['first']!.$2, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('offstage avatars resume when their parent paints them again',
      (tester) async {
    var draws = 0;
    final controller = AvatarController(
      state: AvatarStateDefinition(
        id: 'offstage',
        builder: (context) {
          draws++;
          return context.base;
        },
      ),
    );
    final offstage = ValueNotifier(true);
    addTearDown(controller.dispose);
    addTearDown(offstage.dispose);
    await tester.pumpWidget(ValueListenableBuilder<bool>(
      valueListenable: offstage,
      builder: (_, hidden, child) => Offstage(offstage: hidden, child: child),
      child: OpenBotAvatar(definition: definition, controller: controller),
    ));
    await tester.pump(const Duration(milliseconds: 50));
    final hiddenDraws = draws;
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pump(const Duration(seconds: 1));
    expect(draws, hiddenDraws);

    offstage.value = false;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(draws, greaterThan(hiddenDraws));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('prewarms animation just beyond the root view', (tester) async {
    var draws = 0;
    final state = AvatarStateDefinition(
        id: 'prewarm',
        builder: (context) {
          draws++;
          return context.base;
        });
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: [
          Positioned(
            top:
                tester.view.physicalSize.height / tester.view.devicePixelRatio +
                    60,
            left: 0,
            child:
                OpenBotAvatar(definition: definition, state: state, size: 96),
          ),
        ],
      ),
    ));
    final initial = draws;
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
    expect(draws, greaterThan(initial));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('offscreen reduced-motion followers defer pointer changes',
      (tester) async {
    var draws = 0;
    var sway = 1.0;
    final state = AvatarStateDefinition(
        id: 'offscreen-pointer',
        builder: (context) {
          draws++;
          sway = context.sway;
          return context.base;
        });
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          height: 200,
          child: SingleChildScrollView(
            controller: scroll,
            child: Column(
              children: [
                const SizedBox(height: 360),
                OpenBotAvatar(
                  definition: definition,
                  state: state,
                  followPointer: true,
                  reducedMotion: true,
                ),
                const SizedBox(height: 200),
              ],
            ),
          ),
        ),
      ),
    ));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(400, 30));
    final offscreen = draws;
    await mouse.moveTo(const Offset(410, 30));
    await tester.pump();
    expect(draws, offscreen);
    scroll.jumpTo(170);
    await tester.pumpAndSettle();
    expect(sway, closeTo(.3, .001));
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    final hidden = draws;
    await mouse.removePointer();
    expect(draws, hidden);
    scroll.jumpTo(170);
    await tester.pumpAndSettle();
    expect(sway, 1);
    await tester.pumpWidget(const SizedBox());
  });
}
