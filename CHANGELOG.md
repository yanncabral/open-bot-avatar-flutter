## 0.7.13

- Expose strict validators for built-in state and mood values and names.
- Validate typed definitions before exporting SVG, vector frames, or CSS scenes.
- Validate typed definitions when mounting or updating the avatar widget.
- Reuse the validated definition and canonical outline when importing an avatar for display or export.
- Match upstream JSON validation for empty paths and SVG coordinates immediately below a rounding midpoint.
- Apply the same midpoint rounding to SVG coordinates and Scene transforms.
- Share native subpixel coverage between the flat body and custom capsule marks during transitions.
- Match Canvas2D edge sampling for native animated custom capsule marks after they replace the body.
- Match native custom capsule thumbnails to the reference SVG's edge samples.
- Match the reference conic subdivision for small custom capsules.
- Keep cropped capsule exports responsive at extreme zoom by rasterizing the original curve.
- Preserve authored capsule dimensions in SVG exports at fractional sizes.
- Rasterize native fluffy happy eyes with the reference open curve and rounded stroke caps.
- Preserve full distance-field interpolation weights for native glass, matching the SwiftShader reference.
- Match Canvas2D sampling for clipped glass and fluffy textures in native exports and live widgets.
- Keep the last compatible native fluffy coat visible while its replacement renders.
- Match Canvas2D eye coverage in the native flat widget’s retained frames.
- Resolve finer native flat export samples while preserving the cropped atlas and its size limit.
- Resolve overlapping ribbon polygons together in each native animation layer.
- Share coverage between the native flat body and ribbons where they overlap.
- Composite native glass and fluffy textures between ribbon samples on the same grid.
- Match subpixel coverage along generated native flat slice curves.
- Match the SVG sample coverage of built-in marks in native flat thumbnails.
- Preserve glass and fluffy edge colors when uploading textures to Canvas2D on Flutter Web.
- Replace cached Web frames when ribbon visibility changes so old ribbons clear immediately.
- Draw the current pose while a Web texture with a different ribbon position uploads.
- Match Canvas2D edge coverage for animated flat state marks on native Flutter.
- Share coverage between the native flat body and built-in marks during transitions.
- Keep native ribbon coverage shared while celebration replaces a state mark.
- Match live Canvas2D texture coverage to Web exports on older Skwasm versions.
- Apply fractional native export clips once to the completed frame.
- Preserve fractional Scene export clips on Flutter 3.27 WebAssembly.
- Preserve fractional texture coordinates for axis-aligned clipped material images.
- Preserve fractional coverage as native glass and fluffy bodies shrink into state marks.
- Load the glass and fluffy body atlas when the body first becomes visible.
- Use an empty atlas for analytic capsule marks in image exports, including the fluffy shader fallback.
- Bind a one-pixel texture for analytic capsule marks in widgets and exports.


## 0.7.12

- Align native fluffy multisample depth testing with the software WebGL reference so the correct coat layers remain visible.


## 0.7.11

- Match reference mipmap generation and filter each native fluffy brush sample at its own texture footprint.


## 0.7.10

- Align native fluffy coverage and shading with the reference rasterizer’s subpixel grid.


## 0.7.9

- Sample native ribbon edges separately before compositing, improving coverage in working and done animations.


## 0.7.8

- Match the reference Canvas2D eye socket coverage in the Web fluffy and glass materials, including intermediate eyelid shapes.


## 0.7.7

- Match the reference transform composition for Canvas2D material marks, preserving its image sampling near axis-aligned frames.


## 0.7.6

- Use fitted Canvas2D textures for live fluffy and glass widgets on Web, invalidate stale textures on state or mood changes, and retain them during continuous view updates.
- Keep the last fluffy frame visible while its replacement coat is rendering.


## 0.7.5

- Composite fluffy and glass state-mark textures in Canvas2D for Web exports, including frames where the marks replace the body.


## 0.7.4

- Composite Web glass exports with the same fitted Canvas2D bounds as the source renderer when the body is visible and no state marks are present.


## 0.7.3

- Composite fluffy Web image exports in Canvas2D using the reference bitmap bounds and material margin.


## 0.7.2

- Match the browser’s R16F interpolation precision when sampling the glass distance field.


## 0.7.1

- Match the reference SVG slice trace order and relative coordinates, eliminating edge coverage differences in the tested flat Web animation frames.


## 0.7.0

- Reuse SVG contour data and bounds across frames for immutable volume slices.
- Expose source SVG path data and fill rules on vector frame commands for custom renderers.
- Use the upstream SVG coordinate precision for ribbons in the layered scene renderer.
- Preserve group opacity for translucent flat Web avatars in live views, thumbnails, and image exports.
- Apply fractional Web viewport coverage to the complete material image so the margins agree across Flutter renderers.
- Keep the Canvas2D ribbon coverage in cropped and zoomed glass and fluffy Web exports.
- Composite fitted Canvas2D ribbon textures in live glass and fluffy Web avatars.
- Use Canvas2D ribbon coverage in Web image exports of glass and fluffy avatars.
- Keep custom Web export viewports on the browser rasterizer, including fractional crops and flat thumbnails.
- Render flat Web thumbnails from the standalone SVG used by the reference still mode.
- Use the reference Canvas2D rasterization for zero-depth flat Web avatars and image exports.
- Preserve full ribbon vertex precision when drawing flat frames on Canvas2D.
- Display fitted Canvas2D textures in the live flat Web widget while keeping controller updates and Flutter compositing.
- Match the reference Canvas2D bitmap layout and path rasterization for opaque flat image exports on Flutter Web.
- Add `AvatarRenderer.scene` to the widget for layered flat rendering with the reference scene's slice spacing, eye transforms, backface visibility, and state marks.
- Match upstream identifiers for CSS scenes and opaque SVG ribbon gradients.
- Match upstream placement rounding for rotated state marks in Scene rendering and CSS and SVG exports.
- Match the reference phase arithmetic and spacing for animated state marks.
- Accept compact SVG arc flags and explicitly closed continuation contours in custom state marks.
- Normalize authored silhouettes before measuring, rendering, and building slices.
- Reuse silhouette measurements when computing export extents at different depths.
- Match the reference arithmetic for lateral slice rims and padded CSS boxes.
- Use the reference even-odd fill rule for each generated slice in Scene rendering and SVG exports.
- Match the reference contour start and straight-edge commands for generated slices.
- Round standalone SVG body motion and projection matrices separately, as in the reference, and cancel the root transform for ribbons and marks.
- Export layered Scene frames through `renderAvatarImage`, including fractional pixel ratios.
- Keep the full visible slice detail in flat thumbnails, use the same thumbnail rasterization for Scene and Canvas, and expose thumbnail mode in image exports.
- Pause animation and pointer tracking outside the visible area, and resume from the current pointer and animation time as the avatar returns.
- Release pointer gaze when a device leaves the view or a touch or pen lifts, even if another device supplied the last position.
- Reuse the flat bitmap for small live turns and root motion, and improve native edge coverage at the reference sample positions.
- Preserve partial eye coverage when resolving flat samples, including enlarged sample atlases on Flutter Web.
- Match the glass live view cache thresholds and reuse material eye contours while gaze moves.
- Cancel superseded material surface requests when changing finishes or depth.
- Export glass outline marks independently of the body's glass texture.
- Match the reference root transform precision when compositing live material bitmaps.
- Match the reference silhouette winding test for eye size and gaze clearance.
- Match the reference classification of overlapping contours as cutouts or parts.
- Match the reference symmetry test on fractional contour edges in multipart avatars.
- Reject exterior fluffy triangle samples before interpolating them.
- Use the reference fiber tile for shading around fluffy eyes and align its mip reduction.
- Match the brush texture mipmaps more closely to the reference WebGL renderer.
- Apply the visible gaze limit after easing toward an explicit target.
- Preserve a held gaze when resuming live animation after a still pose.
- Keep the animation clock advancing between still poses and live rendering.
- Share a continuous pose clock across avatar mounts while keeping each avatar's state age independent.
- Match reference gaze interpolation in tracking and pose transitions, and retain the destination ribbon layout when both blended poses hide ribbons.
- Match the reference eye opening for custom poses with signed or extended blink and squint values.

## 0.6.8

- Match the reference rounding when resolving flat body colors.
- Align flat subsamples to the output pixel grid when a crop has a fractional origin.
- Size the flat sample texture to the visible crop when exporting close-ups.
- Resolve four subpixel samples on opaque flat body edges in widgets and raster exports.
- Retain custom material sprites for repeated mark outlines at the same color and density.
- Keep the valid coordinate of a custom state mark when its other coordinate is non-finite.
- Match the upstream name trimming and unknown body field diagnostics for JSON imports.
- Keep still widget updates independent of the live animator.
- Let custom poses distinguish an omitted state age from an explicit zero.
- Decode the packed glass distance field accurately before interpolating it.
- Match WebGL color quantization before resolving fluffy antialiasing on native Flutter.
- Avoid an extra texture pixel at exact material raster sizes.
- Match the original order of pixel-density calculations at material detail thresholds.
- Support authored model bounds on custom SVG marks and cache each outline with its bounds.
- Pass explicit negative frame times relative to state entry through to custom poses.
- Preserve the upstream gaze interpolation for custom eye arcs.
- Match upstream eye clearance when an eye touches the silhouette boundary.
- Accept a final SVG close command at the upstream drawing-segment limit.
- Preserve the glass distance field beyond the old atlas limits without reducing surface precision.
- Match fractional-density widget captures when exporting without a custom view box.
- Preserve glass and fluffy rendering in Flutter 3.27 Web with direct RGBA uploads.
- Refresh retained fluffy coats and marks when the browser restores WebGL.
- Match the reference glass texture interpolation more closely at grazing angles.
- Reuse fluffy capsule meshes across marks of the same aspect and detail.
- Report the offending edges, dimensions, and fill area of invalid silhouettes.
- Share the reference fluffy detail thresholds across native and web rendering.
- Reduce eye socket rasterization work for animated material finishes.

## 0.6.7

- Match Flutter widget captures at fractional image pixel ratios.
- Match the reference arc precision for built-in flat mark outlines.
- Keep standalone SVG ribbon gradient IDs stable across unrelated pose changes.
- Retain nonzero mark scales during the first moments of their growth.
- Support legacy motion presets in custom animation loops.
- Round standalone SVG display dimensions to match the original renderer.

## 0.6.6

- Preserve the shrinking body until it fully disappears behind a state mark.
- Export circle and capsule marks with the original semicircular contours.

## 0.6.5

- Support high-density image exports with a fixed logical display size.
- Refine eye socket coverage sampling to better match material eye edges.

## 0.6.4

- Keep CSS ribbon gradient identifiers stable when unrelated state marks change.
- Inline CSS scene ribbon and mark paths, keeping IDs only for gradients.
- Match reference affine matrix precision for CSS scene mark overlays.
- Let CSS scene state marks inherit the host theme color.
- Skip custom mark parts with empty or non-finite bounds across all renderers.
- Replace or clear state marks by ID when custom and built-in definitions share it.
- Apply legacy motion presets through controller updates with explicit state and mood overrides.
- Expose the original default body and eye colors as Flutter constants.

## 0.6.3

- Export resting and blinking pill eyes as native rounded SVG rectangles.
- Match live flat eye morph geometry to the reference coordinate precision.
- Sample the reference rounded stroke for happy eye sockets in glass and fluffy.
- Draw fully happy eyes as rounded quadratic strokes in flat rendering, vector captures, and standalone SVG.

## 0.6.2

- Match the reference precision of eye morph paths in CSS scene frames and standalone SVG.
- Keep translucent flat bodies in one compositing run when their eyes are invisible.
- Match flat raster colors to the SVG export for Display P3 and extended sRGB inputs.
- Convert pigments and eye colors to sRGB before shading glass and fluffy materials.
- Convert Display P3 and clip extended sRGB colors when exporting SVG fills.
- Convert wide-gamut colors to sRGB before deriving ribbon gradients.
- Match reference ribbon path and gradient coordinate precision in SVG and CSS scene markup.

## 0.6.1

- Give each shared edge sample one owner in fluffy software rasterization.
- Interpolate fluffy socket pocket depth per vertex, matching the shader.
- Match the reference socket normals and lip lighting on the software fluffy renderer.
- Use the reference socket bounds for happy eyes and rounded contours for eye morphs in fluffy and glass finishes.

## 0.6.0

- Preserve the constant gradient on very short ribbon pieces in SVG and vector frames.
- Include the material margin in export extents at zero body depth.
- Expose per-frame vector bounds for fitting exports around ribbons and state marks.
- Skip distance atlas work for superseded glass mark textures.
- Cancel pending fluffy mark textures when a shape disappears or changes raster density.
- Preserve the selected material for every visible part of a complex state mark.

## 0.5.0

- Match the reference resolution at power-of-two density boundaries for material marks.
- Use reference fill and perimeter sampling to scale SVG state marks for raster materials.
- Keep geometric contours separate when explicit SVG drawing commands follow a close command.
- Match the reference tessellation of rotated SVG arcs when their radii expand to fit the endpoints.
- Validate canonical silhouette geometry and report the first eye sample that falls outside it.
- Compute pointer gaze from the transformed bounds of the avatar and preserve mouse gaze when a click is canceled.
- Allow vector frame captures to choose the live slice detail for a display size.
- Clamp finite depth values and use the default for non-finite values, matching the reference.

## 0.4.0

- Preserve antialiased eye coverage when reshaping the distance tiles used by glass and fluffy materials.
- Sample seated glass eyes from distance tiles for smoother contours and matching highlights.
- Match the reference glass distance field by sampling signed distances from the tessellated contours.
- Resolve saved looks and expose resting view and celebration timing constants.
- Keep fluffy and glass finishes on state marks when the avatar body has zero depth.
- Add experimental custom raster materials for avatar bodies and state marks.

## 0.3.0

- Trace slice crossings in the same order and grid coordinates as the reference.
- Preserve the original part layers and their cutouts at zero depth.
- Match the reference simplification of side slice contours.
- Match the reference CSS scene placement by using contour bounds for slice viewports.
- Defer live fluffy raster requests while the widget ticker is muted.
- Match the reference half-unit depth steps across widgets and exports.
- Export flat CSS 3D scene markup and the corresponding per-frame animation data with upstream CSS precision.
- Honor explicitly sampled blends under reduced motion and preserve ribbon placement when a custom pose hides them.
- Support the legacy idle, thinking, and happy motion presets in widget, controller, pose, transition, and export APIs.
- Retain more glass distance precision in the existing RGBA atlas.
- Match the reference glass distance field’s half-precision truncation before uploading the atlas.
- Refine the sampled eye contours in the glass shader.
- Sample glass edges and eye antialiasing with the actual raster pixel spacing.
- Write compact SVG commands for consecutive curves in volume slices.
- Export capsule marks as rounded SVG arcs instead of sampled polygons.
- Keep the original ribbon polygon vertices in exported SVG frames.
- Export eye capsules and morph outlines as curved SVG paths.
- Keep authored outer contours and cutouts in central SVG slices of volumetric avatars.
- Preserve the rounded contours of generated side and depth slices in SVG exports.
- Keep authored curve commands in SVG exports of depth-zero bodies and custom marks.
- Match upstream eye and socket placement when custom eyes sit on separate parts.
- Match the reference slice selection at shallow depths and preserve the order of slices at equal depths.
- Match upstream volume sampling by using the tessellated outline for both fill and distance.
- Use the explicit look target in still mode, matching upstream thumbnails.
- Share the current pointer position among avatars in the same Flutter view.
- Release pointer tracking when the avatar view loses focus or the app leaves the foreground.
- Prepare fluffy meshes and socket textures concurrently and skip rasterization for superseded frames.
- Preserve curved SVG edges when composing flat silhouettes with reversed contours.

## 0.2.0

- Report independent JSON definition validation errors together.
- Restore fluffy GPU rendering after temporary WebGL context loss.
- Follow system reduced-motion changes even outside a MediaQuery.
- Expose mood transition easing and history pruning for custom animation loops.
- Expose pointer coordinate mapping and gaze smoothing for custom renderers.
- Reuse the fluffy root texture across mesh jobs and the runtime shader.

- Expose flat frames as drawable and inspectable vector commands, including fills, gradients, and opacity layers.

- Rasterize a depth-tested fluffy mesh with seeded strands, shell layers, and eye sockets for image exports and stable widget poses.
- Render fluffy capsules and custom SVG marks with the same mesh in exports and widgets, and cache the widget sprites across animation.

- Accept state, mood, view, and gaze options directly in SVG and raster exports.
- Clip raster output to the requested viewBox and include finish margins in export extents.
- Select glass texture resolution from the laid-out widget size and update it when pixel density changes.
- Keep avatar accessibility labels available in trees without ambient directionality.
- Account for small cutouts in volume classification and measure clearance from generated cross-sections.
- Adjust fluffy strand density, direction, and shading for output size and eye contours.

- Match upstream redraw cadence for small, calm, and high-refresh avatars.
- Share the reference animator between widgets and custom render loops, including interrupted transitions.
- Expose avatarExtent and optional export viewBoxes to capture turns and ribbons without cropping.
- Interpolate side-profile rims and use continuous cross-sections for revolved bodies.
- Refine volume cross-sections locally around thin appendages and their edges.
- Cull hidden cross-sections and match the reference size-dependent slice selection.
- Parse JSON v1 SVG paths directly in Dart, including implicit closes and strict arc flags, with no external runtime dependencies.
- Make the gallery and controller example runnable as a Flutter web app.
- Share identical avatar geometry and distance textures across live widgets without sharing mutable shaders.
- Sample the fluffy volume on the reference 1.05-unit lattice, including both sides of depth.
- Match the reference 40-point eye morph and its depth ordering on turning bodies.
- Export flat frames as standalone SVG with vector paths, marks, and ribbon gradients.
- Give fluffy eye sockets physical relief so their rims can occlude the beads as the avatar turns.
- Use the reference seeded 3D root texture and directional filter for fluffy shading.
- Match the reference eye enlargement and directional gaze clearance near the silhouette.
- Sample tapered, individually rooted fibers along the fluffy fringe.
- Improve fluffy outline coverage and directional fiber shading using upstream frame comparisons.
- Evaluate poses and rasterize individual frames without mounting a widget.
- Match reference pose interpolation and celebration yaw.
- Let custom states replace the body with animated SVG and capsule marks in any material.
- Match working and celebration ribbon orbits, lane timing, gradients and front/back ordering.
- Render fluffy bodies and state marks as layered, lit 3D pile with seated eyes.
- Render glass bodies and state marks using the upstream optical model in a Flutter fragment shader.
- Infer rounded and revolved volumes for the flat material and project eyes onto the face surface.
- Track mouse and touch input across the hosting Flutter view.

## 0.1.0

- Add the Flutter avatar widget and controller with six animated states and two moods.
- Add flat, fluffy, and glass Canvas materials.
- Support Open Bot Avatar JSON v1, starter and gallery definitions, custom poses, and reduced motion.
