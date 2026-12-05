# Open Bot Avatar for Flutter

Display interactive avatars from the [Open Bot Avatar](https://github.com/DominikScholz/open-bot-avatar) JSON v1 format. The widget renders with Flutter's Canvas and includes its own Dart parser for the JSON v1 path format. It requires only the Flutter SDK. It runs wherever Flutter runs.

```sh
flutter pub add open_bot_avatar
```

```dart
import 'package:open_bot_avatar/open_bot_avatar.dart';

final controller = AvatarController();

final avatar = OpenBotAvatar(
  definition: getAvatarExample('mug')!,
  controller: controller,
  size: 144,
  material: AvatarMaterial.fluffy,
  followPointer: true,
);

// Update these whenever the bot's status changes.
controller.update(state: AvatarState.working, mood: AvatarMood.happy);
controller.state = AvatarState.done;
```

Create the controller in your owning widget's state and call `controller.dispose()` when the owner is disposed. The avatar can also take `state` and `mood` directly as widget properties.

For callers migrating from the original presets, `motion: AvatarMotion.thinking`
sets the initial state and `AvatarMotion.happy` sets the initial mood. An
explicit `state` or `mood` takes precedence over its corresponding preset default.
Use `isAvatarState` and `isAvatarMood` to validate stored names before passing
them to `resolveAvatarLook`.

| State | Animation |
| --- | --- |
| `idle` | Breathes, blinks, and looks around. Hops when happy. |
| `thinking` | Gives way to three hopping dots. |
| `working` | Looks down at the work and periodically sweeps ribbons. |
| `waiting` | Leans, sighs, and narrows its eyes to slits. |
| `blocked` | Gives way to a bouncing exclamation mark. |
| `done` | Spins with ribbons, rests, and repeats in the other direction. |

`AvatarMaterial.flat` draws cross-sections of the inferred volume and places the eyes on the face surface. `fluffy` renders layered 3D pile with directional lighting, hue-preserving dyes, and shaded eye sockets. `glass` uses a Flutter fragment shader over a 3D distance field for tinted refraction, internal reflection and studio lighting. The body uses the flat finish at zero depth. State marks have their own volume and can still use either finish. Shapes fall back to flat if their material cannot render. Native fur and glass use SwiftShader as the WebGL reference. Hardware WebGL can differ, particularly near grazing glass edges.

On the web, `fluffy` can rasterize the body and mark meshes with WebGL2 when the browser supports it. It falls back to the Dart rasterizer when WebGL2 is unavailable. The widget composites the resulting frame in Flutter.

## Custom materials

Pass an experimental `AvatarCustomMaterial` as `customMaterial` to
`OpenBotAvatar` or `renderAvatarImage`. Its synchronous `render` callback
receives the volume or capsule, view, colors, eyes and pixel density for one
shape. Return an image with its destination rectangle in model coordinates,
or return `null` to draw that shape with the flat finish. The material owns
its images and can cache them across frames. The painter applies body motion
and mark transforms, and draws the ribbons. Pass the same material to
`avatarExtent` to include its margin in an export.

## Importing definitions

`AvatarDefinition.fromJson` accepts JSON text or a decoded map. For user-provided JSON, use `validateAvatar(input)` to get the parsed value or validation errors. Both accept `normalizePath: true` to return the same absolute SVG path format as the reference validator. The seven starter definitions and the upstream gallery ship as `avatarExamples` and `avatarGallery`.

Use `avatarGalleryColors[definition.id]` for a bundled avatar's gallery color.

## Interaction and accessibility

Set `controller.lookAt` to an `Offset` with axes between −1 and 1. Clear it with `null` to allow pointer following or idle gaze again. `followPointer` follows input across the same Flutter view. Use `controller.holdGaze` to freeze the current target and `controller.view` to add yaw and pitch offsets in radians.

When building without a controller, set `lookAt`, `holdGaze`, and `view` directly on `OpenBotAvatar`.

Use `still: true` for a fixed pose. In still mode, use `lookAt` to set gaze explicitly. By default the widget respects Flutter's system animation preference. Override it with `reducedMotion`. The avatar's name is its default accessibility label. Pass an empty label to make the image decorative.

Custom behavior uses `AvatarStateDefinition` with a stable ID and a pose builder. The builder receives the animation time, state age, mood, and reduced-motion preference. Use `context.pose(yaw: .25)` to override just the fields you need while retaining the current mood. Use `context.rest()` when the pose should include the standard breathing and blinking. Read `context.explicitStateAge` when a custom pose needs to distinguish an omitted age from zero.

A custom behavior can replace the body with an animated mark. The layout
callback receives the mark unit, animation time and still-mode preference.

```dart
final warning = AvatarMarkDefinition(
  id: 'warning',
  builder: (_) => [
    AvatarMarkPart.svg('M0 -18L18 14H-18Z'),
  ],
);
controller.state = AvatarStateDefinition(
  id: 'warning',
  builder: (context) => context.base..showMark(warning),
);
```

Use `AvatarMarkPart.capsule` for circles and rounded bars. Keep an SVG outline
stable and animate its offset, rotation or scale in the layout callback so the
renderer can reuse its volume.
Pass `bounds` to `AvatarMarkPart.svg` to use an authored box for the material
model. The box uses the same local coordinates as the path.

For custom render loops, keep one `AvatarAnimator` per avatar. Call
`step(now: seconds, state: state, target: pointer)` to ease gaze and state
changes. Evaluate the result with `poseAt(avatarId: definition.id, time: seconds)`
and pass that pose to a renderer.

Use `resolveAvatarLook` to turn saved state and mood names into typed values.
The animator also exposes the resting yaw and pitch and the base celebration
timings through `avatarBaseYaw`, `avatarBasePitch`, `avatarDoneTurnSeconds`
and `avatarDoneCycleSeconds`.

Use `avatarPointerGaze` to convert pointer coordinates into the normalized
target for `AvatarAnimator.step`. For independent gaze control, initialize
with `avatarFollowRest`, advance with `stepAvatarFollow`, and read the
direction and eased weight with `avatarFollowGaze`.

## Capture a frame

Evaluate a pose at a fixed time and capture it as a Flutter image without
mounting a widget. Dispose the returned image after using it.

```dart
final definition = getAvatarExample('mug')!;
final pose = computeAvatarPose(
  avatarId: definition.id,
  state: AvatarState.working,
  time: 2.8,
);
final image = await renderAvatarImage(
  definition: definition,
  state: AvatarState.working,
  time: 2.8,
  size: 256,
);
```

Use `renderAvatarSvg(definition: definition, pose: pose)` for a standalone
vector export in the flat material. SVG output includes the pose's eyes, marks
and ribbon gradients. Use `buildAvatarFrame(definition: definition, pose: pose)` to inspect the ordered vector commands or replay them on a Canvas with `frame.paint(canvas)`. Pass `size` in logical pixels to select the same slices as a live widget of that size. Each path command exposes its local `svgPath` and `fillType` for use outside Flutter Canvas. Use `renderAvatarImage` to capture fluffy or glass. Set `pixelRatio: 2` to double the image dimensions while keeping `size` as the logical display size.
Pass `motionBlend: AvatarMotionBlend(state: AvatarState.working, stateAge: 2, progress: .5)`
to export a frame halfway through a transition from `working` into the chosen state.

Set `renderer: AvatarRenderer.scene` on `OpenBotAvatar` to use Flutter's
layered flat drawing with the scene's slice spacing, eye expressions, and state
marks. The default canvas renderer supports the Fluffy, Glass, and custom finishes.
Pass the same renderer to `renderAvatarImage` to capture a scene frame.
Use `still: true` when exporting the same pose and slice detail as a widget
thumbnail.

For a host that uses CSS 3D, `renderAvatarScene` provides the HTML layer
structure and `buildAvatarSceneFrame` samples its transforms and SVG effects.
The host applies `motion` and `view` to the corresponding layers, shows the
selected `stack` and visible `slices`, updates the eye layers, and puts `back`
and `front` inside the two `data-fx` SVGs. Both calls must use the same
definition and depth. The CSS scene uses the flat material.

Pass `viewBox: avatarExtent(definition, depth: depth)` to either export to
include room for wide turns and ribbons. For raster exports, also pass the
finish as `avatarExtent`'s `material` to include its drawing margin. The default
viewBox is 100 × 100. For a crop fitted to a specific flat pose, use
`buildAvatarFrame(definition: definition, pose: pose).bounds.inflate(1)` as
the view box.

## Run the example

From a checkout, run the demo in Chrome to try the materials, states, gallery
and pointer tracking.

```sh
cd example
flutter run -d chrome
```

### Verify WebAssembly materials

From `example/`, run `flutter build web --wasm` and serve `build/web` over
HTTP. In Chrome, try **Flat**, **Glass**, and **Fluffy**. The built application bundles
the package shaders under `assets/packages/open_bot_avatar/shaders/`.

To run the material tests in Chrome with Flutter 3.27 or 3.44, build the example first
and make its web-compiled assets available under the test server's `assets/`
route. From the repository root, with no existing `test/assets` directory or
link, run:

```sh
(
  set -e
  (cd example && flutter build web --wasm)
  test ! -e test/assets
  test ! -L test/assets
  ln -s ../example/build/web/assets test/assets
  trap 'unlink test/assets' EXIT
  flutter test --platform chrome --wasm test/glass_test.dart test/fluffy_test.dart
)
```

Use the assets from the web build. The shaders in `build/unit_test_assets`
are compiled for the native test runner. If the shader files are missing
after switching Flutter versions, run `flutter clean` in `example/` and rebuild.

With Flutter 3.27, the headless test runner can launch Chrome with
`--disable-gpu`. For a SwiftShader reference run, point `CHROME_EXECUTABLE`
to a Chrome wrapper that strips that flag and adds `--use-angle=swiftshader`
and `--enable-unsafe-swiftshader`.

The upstream starter silhouettes, gallery and animation model originate in Open Bot Avatar by Dominik Scholz, licensed under MIT.
