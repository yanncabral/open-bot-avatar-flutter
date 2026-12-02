// Lighting and swept pile adapted from Open Bot Avatar by Dominik Scholz (MIT).
#include <flutter/runtime_effect.glsl>
#define OBA_FULL_VOLUME
#include "surface.glsl"

out vec4 result;
uniform sampler2D rootVolume;
uniform sampler2D dyeRamp;
uniform float yellow;

const float hitTolerance = .055;
const float pixelHalfDiagonal = .70710678;

float hash(vec3 p) {
  p = fract(p * 0.1031);
  p += dot(p, p.yzx + 33.33);
  return fract((p.x + p.y) * p.z);
}

float rootTexel(vec2 cell, float level) {
  vec3 channels = texture(rootVolume, (cell + .5) / 512.).rgb;
  return level == 0. ? channels.r : level == 2. ? channels.b : channels.g;
}

vec2 rootSlice(float slice, float side) {
  return vec2(mod(slice, 8.), floor(slice / 8.)) * side;
}

float sampleRootSlice(vec2 tile, vec4 corners, vec2 f, float level) {
  float top = mix(rootTexel(tile + corners.xy, level),
                  rootTexel(tile + corners.zy, level), f.x);
  float bottom = mix(rootTexel(tile + corners.xw, level),
                     rootTexel(tile + corners.zw, level), f.x);
  return mix(top, bottom, f.y);
}

float sampleRootLevel(vec3 position, float level) {
  vec2 origin = level > 2. ? vec2(256., (level - 3.) * 8.) : vec2(0.);
  if (level == 6.) return rootTexel(origin, level);
  // Adjacent Z slices share their wrapped XY addresses.
  float side = 64. * exp2(-level);
  vec3 p = position * side - .5;
  vec3 cell = floor(p);
  vec3 f = fract(p);
  vec4 corners = mod(vec4(cell.xy, cell.xy + 1.), side);
  float lo = sampleRootSlice(origin + rootSlice(mod(cell.z, side), side),
                             corners, f.xy, level);
  if (f.z == 0.) return lo;
  float hi = sampleRootSlice(origin + rootSlice(mod(cell.z + 1., side), side),
                             corners, f.xy, level);
  return mix(lo, hi, f.z);
}

float rasterFootprint() {
  return 2. * radius / clamp(ceil(2. * radius / pixelSize), 32., 1024.);
}

float roots(vec3 position, float level) {
  // Blend neighboring levels as scale and surface inclination change.
  float lower = floor(level);
  float base = sampleRootLevel(position, lower);
  if (level == lower) return base;
  return mix(base, sampleRootLevel(position, lower + 1.), fract(level));
}

float brushedHeight(vec3 root, vec3 lean, vec3 screenNormal) {
  vec3 p = root / 15.;
  // Project the pixel onto the local tangent plane. Cap the estimate
  // near a silhouette, where a single tangent plane is unreliable.
  float steepness = max(abs(screenNormal.x), abs(screenNormal.y))
    / max(.35, abs(screenNormal.z));
  float footprint = rasterFootprint() * sqrt(1. + steepness * steepness);
  float lod = log2(64. * footprint / 15.);
  float level = clamp(lod, 0., 6.);
  vec3 stepUV = lean * .019;
  float base = roots(p, level);
  float locks = 16. * base;
  // At small sizes the two inner taps on either side resolve into one.
  // The last level has one texel, so all of its brush taps are identical.
  if (level < 6.) {
    locks = 4. * base;
    if (pixelSize >= 1. / 1.28) {
      locks += 5. * (roots(p + 1.4 * stepUV, level) + roots(p - 1.4 * stepUV, level));
      locks += roots(p + 3. * stepUV, level) + roots(p - 3. * stepUV, level);
    } else {
      for (int i = 1; i <= 3; i++) {
        vec3 delta = float(i) * stepUV;
        locks += (4. - float(i)) * (roots(p + delta, level) + roots(p - delta, level));
      }
    }
  }
  // Scaling the texture coordinates also scales their pixel footprint.
  float tuftLevel = clamp(lod + log2(.42), 0., 6.);
  float tuft = tuftLevel == 6. ? base : roots(.42 * p, tuftLevel);
  return clamp(.5 + 1.65 * (locks / 16. - .5) + .16 * (tuft - .5), 0., 1.);
}

// Interpolate between the four sections of the reference ribbon.
float socketLoft(float distance) {
  return mix(.07, 1., smoothstep(.75, 3.7, distance));
}

float strandProgress(float rise) {
  if (rise < .12) return rise / .36;
  if (rise < .28) return 1. / 3. + (rise - .12) / .48;
  return 2. / 3. + (rise - .28) / .60;
}

const float strandDensity = 2.3854; // sqrt(3.3 / .58)

struct StrandSampling {
  float rise;
  float searchReach;
  float rootFraction;
  float widthScale;
  float pixelAA;
};

// Evaluate tapered cross-sections of individual strands at a given height.
// Roots are jittered in model space, so the same fibers remain attached to the
// coat as it turns. The grid orientations are blended near a planar seam.
vec4 strandSection(vec2 xy, vec2 lean, float surface, float flow, vec3 tangent, vec3 bitangent,
                   vec3 normal, vec3 sweep, vec2 edge, float edgePull, float socket, float loft,
                   StrandSampling sampling) {
  // Keep the grid fixed in model space and vary how many roots survive
  // the projection. Near a seam, three grids share the coverage.
  float facing = abs(surface == 11. ? normal.x :
                    surface == 21. ? normal.y : normal.z);
  const float minimumFacing = .58;
  float projectedFraction = minimumFacing / max(minimumFacing, facing);
  float activeFraction = sampling.rootFraction * projectedFraction;
  vec2 position = xy * strandDensity;
  vec2 footprint = position - sampling.searchReach * lean * .86;
  vec2 cell = floor(footprint);
  float coverage = 0.;
  vec3 samples = vec3(0.);
  // A curved strand can cross into this cell from either side of the
  // estimated footprint, including the corners.
  for (int i = 0; i < 9; i++) {
    vec2 id = cell + vec2(mod(float(i), 3.) - 1., floor(float(i) / 3.) - 1.);
    // Fade roots near the density threshold without moving their centers.
    float activation = 1.;
    if (activeFraction < 1.) {
      float seed = hash(vec3(id, surface + 47.));
      activation = smoothstep(seed - .04, min(1., seed + .04), activeFraction);
      if (activation <= 0.) continue;
    }
    float variation = hash(vec3(id, surface));
    if (socket < .10 - .08 * variation) continue;
    float lengthSeed = hash(vec3(id.yx + 9.3, surface + 13.));
    float fiberLength = mix(1.6, 3.8, lengthSeed) * loft;
    float progress = strandProgress(sampling.rise / fiberLength);
    if (progress >= 1.) continue;
    vec2 root = id + .5 + vec2(variation - .5, lengthSeed - .5) * .62;
    float angle = flow + (variation - .5) * 2.6;
    vec3 comb = sweep + .24 * (tangent * cos(angle) + bitangent * sin(angle));
    comb.xy = mix(comb.xy, edge * (dot(comb.xy, edge) < 0. ? -1. : 1.), edgePull);
    vec3 bend = cross(normal, comb) * (variation - .5) * .45;
    float segment = progress * 3.;
    float start = floor(segment) / 3.;
    float end = start + 1. / 3.;
    float squaredProgress = mix(start * start, end * end, fract(segment));
    vec3 offset = .93 * progress * comb + squaredProgress * (bend - .12 * comb);
    vec2 along = surface == 11. ? offset.zy :
                 surface == 21. ? offset.xz : offset.xy;
    vec2 center = root + strandDensity * fiberLength * along;
    float width = (.073 + .11 * lengthSeed) * (1. - .94 * progress) * sampling.widthScale;
    vec2 delta = (position - center) / strandDensity;
    float crossDistance = length(delta);
    vec3 lateral = surface == 11. ? vec3(0., delta.y, delta.x) :
                   surface == 21. ? vec3(delta.x, 0., delta.y) :
                                    vec3(delta, 0.);
    vec2 screenDelta = (mat3(viewX, viewY, viewZ) * lateral).xy;
    // A grazing view compresses a model-space section into fewer pixels.
    float foreshortening = length(screenDelta) / max(.001, crossDistance);
    float aa = min(.19, sampling.pixelAA / max(.5, foreshortening));
    float strand = 1. - smoothstep(max(0., width - aa), width + aa, crossDistance);
    strand *= activation * (1. - smoothstep(.89, 1., progress));
    float contribution = (1. - coverage) * strand;
    coverage += contribution;
    float edge = min(1., crossDistance / width);
    float glint = smoothstep(.08, .82, progress) * (1. - .32 * edge * edge);
    samples += contribution * vec3(variation - .5, progress,
                             (.012 + .20 * glint) * (.44 + .56 * variation));
  }
  return vec4(coverage, samples);
}

vec4 strands(vec3 point, vec3 foot, vec3 normal, vec3 lean, float altitude, float socket, vec2 local) {
  float loft = socketLoft(socket);
  // The reference strand starts above the body and rises quadratically.
  // Fur is packed down against the socket rim.
  float rise = max(0., altitude - (.52 * loft + .065));
  // No ribbon can reach beyond the tip of the longest possible strand.
  if (rise >= .48 * 3.8 * loft) return vec4(0.);
  // Above the average tip, center the search on a strand long enough
  // to reach this slice.
  float middleLength = max(2.7 * loft, rise / .48);
  float middleProgress = strandProgress(rise / middleLength);
  float searchReach = strandDensity * middleProgress * middleLength;
  float pixelAA = rasterFootprint() * .28;
  float detail = min(1., 1. / (2.56 * pixelSize));
  float passes = 8. * sqrt(detail);
  // Spread each density step over a narrow size interval to avoid a
  // simultaneous jump in the visible roots and their ribbon widths.
  float ramp = smoothstep(0., .12, fract(passes));
  float rootFraction = max(2., floor(passes) + ramp) / 8.;
  // The shader samples round sections, so preserve area as roots are culled.
  float widthScale = inversesqrt(rootFraction);
  vec3 weights = pow(abs(normal), vec3(5.));
  weights /= max(.001, dot(weights, vec3(1.)));
  vec3 tangent = normalize(cross(normal,
    abs(normal.y) < .93 ? vec3(0., 1., 0.) : vec3(1., 0., 0.)));
  vec3 bitangent = cross(normal, tangent);
  float flow = 2.3 * sin(.24 * foot.x + .13 * foot.z + sin(.22 * foot.y))
    + 1.3 * sin(.32 * foot.y - .15 * foot.x);
  vec2 radial = local * vec2(1.7, 1.) + vec2(.001);
  vec2 edge = vec2(-radial.y, radial.x) / max(length(radial), .001);
  float edgePull = .88 * (1. - smoothstep(.4, 3.5, socket));
  StrandSampling sampling = StrandSampling(rise, searchReach, rootFraction, widthScale, pixelAA);
  return weights.x * strandSection(point.zy, lean.zy, 11., flow, tangent, bitangent,
                                    normal, lean, edge, edgePull, socket, loft, sampling) +
         weights.y * strandSection(point.xz, lean.xz, 21., flow, tangent, bitangent,
                                    normal, lean, edge, edgePull, socket, loft, sampling) +
         weights.z * strandSection(point.xy, lean.xy, 31., flow, tangent, bitangent,
                                    normal, lean, edge, edgePull, socket, loft, sampling);
}

vec3 dye(float exposure, float diffuse, float fiberLight, float fill) {
  float samplePoint = clamp(exposure * 40. - .5, 0., 95.);
  float lo = floor(samplePoint);
  vec3 rgb = mix(texture(dyeRamp, vec2((lo + .5) / 96., .5)).rgb,
                 texture(dyeRamp, vec2((min(lo + 1., 95.) + .5) / 96., .5)).rgb,
                 fract(samplePoint));
  if (yellow <= 0.) return rgb;
  float value = max(color.r, max(color.g, color.b));
  vec3 hue = color / max(value, .001);
  float weakest = min(hue.r, min(hue.g, hue.b));
  vec3 scatter = (1. - hue) * (.09 + .91 * (hue - weakest)) * clamp(1.85 * fiberLight, 0., 1.);
  float brightness = clamp(value * diffuse + (.35 + .65 * value) * fiberLight, 0., 1.);
  return mix(rgb, (hue + scatter) * brightness * fill, yellow);
}

float surfaceHit(vec3 ro, vec3 rd, float start, float stop, float layer,
                 out float coverage) {
  coverage = 1.;
  float nearest = 1.e6;
  float nearestT = start;
  float t = start;
  for (int i = 0; i < 56; i++) {
    float d = mapSDF(ro + rd * t) - layer;
    if (d < hitTolerance) return t;
    if (d < nearest) {
      nearest = d;
      nearestT = t;
    }
    t += max(.07, d * .76);
    if (t > stop) break;
  }
  // Integrate the tangent half-plane over the square pixel. A diagonal
  // edge can cover a corner even when its center is more than half a
  // pixel from the surface.
  float footprint = rasterFootprint();
  if (nearest < hitTolerance + pixelHalfDiagonal * footprint) {
    vec3 normal = calcNormal(ro + rd * nearestT);
    vec2 projected = abs((mat3(viewX, viewY, viewZ) * normal).xy);
    float major = max(projected.x, projected.y) * footprint;
    float minor = min(projected.x, projected.y) * footprint;
    float span = .5 * (major + minor) - (nearest - hitTolerance);
    if (span <= 0.) return -1.;
    coverage = span < minor
      ? span * span / (2. * major * minor)
      : (span - .5 * minor) / major;
    return nearestT;
  }
  return -1.;
}

// The bead sits below the coat. Trace the local relief instead of painting
// the eye on the first unmodified hit, so the nearer rim can hide it in profile.
float socketRelief(float distance, vec3 local, float depth) {
  float seat = min(1.55, max(0., depth) * .40);
  float dome = sqrt(max(0., 1. - dot(local.xy, local.xy)));
  float cap = mix(smoothstep(0., 1.3, -distance), dome, local.z)
      * smoothstep(-.15, .38, -distance);
  float floorDepth = 1. - smoothstep(-.15, 1.65, distance);
  float lip = smoothstep(-.10, 1., distance) * (1. - smoothstep(1., 2.85, distance));
  return seat * (.56 * cap - .98 * floorDepth + .15 * lip);
}

float seatedHit(vec3 ro, vec3 rd, vec3 n, float hit, float stop) {
  float t = max(0., hit - .72);
  stop = min(stop, hit + 6.);
  for (int i = 0; i < 24; i++) {
    vec3 point = ro + rd * t;
    vec3 local;
    float d = socketDistance(point, n, local);
    float offset = socketRelief(d, local, point.z);
    float distance = mapSDF(point - vec3(0., 0., offset));
    if (distance < .04) return t;
    t += clamp(.70 * distance, .09, .60);
    if (t > stop) break;
  }
  // A nearly tangent ray can leave the body through a recessed corner.
  float coverage;
  float fallback = surfaceHit(ro, rd, min(t, stop), stop, 0., coverage);
  return coverage == 1. ? fallback : -1.;
}

vec3 roundedNormal(vec3 p, vec3 n) {
  // The volume grid begins three cells before the outline bounds.
  vec3 extent = max(vec3(pivot.xy - boxMin.xy - 3. * voxelStep.x, halfDepth), vec3(.001));
  if (isCapsule > .5) extent = vec3(capsuleDims.x, capsuleDims.x + capsuleDims.y, capsuleDims.x);
  return normalize(n + .78 * (p - pivot) / extent);
}

float socketFiberTexel(vec2 cell) {
  return texture(rootVolume, (mod(cell, 128.) + 384.5) / 512.).g;
}

float socketFiberTile(vec2 point) {
  vec2 samplePoint = point * 8. - .5;
  vec2 cell = floor(samplePoint), f = fract(samplePoint);
  return mix(mix(socketFiberTexel(cell), socketFiberTexel(cell + vec2(1., 0.)), f.x),
             mix(socketFiberTexel(cell + vec2(0., 1.)), socketFiberTexel(cell + 1.), f.x), f.y);
}

float socketFibers(vec3 p, vec3 normal) {
  vec3 weights = pow(abs(normal), vec3(5.));
  weights /= max(.001, dot(weights, vec3(1.)));
  return dot(weights, vec3(socketFiberTile(p.zy),
                          socketFiberTile(p.xz), socketFiberTile(p.xy)));
}

vec3 coat(vec3 p, vec3 n, mat3 view, float layer, float height, float socket, vec3 local,
          vec2 outward, vec3 lean, bool fiberOnly, vec3 fiberLightData, float pocketDepth) {
  vec3 shadingNormal = roundedNormal(p, n);
  // Free fibers catch light along the sweep of the coat, like the ribbons
  // in the mesh renderer.
  if (fiberOnly) shadingNormal = normalize(shadingNormal + .19 * lean);
  vec3 normal = view * shadingNormal;
  float diffuse = dot(normal, normalize(vec3(-.52, -.83, .62)));
  float wrap = clamp((diffuse + .65) / 1.65, 0., 1.);
  float facingLight = clamp(.66 + .34 * diffuse, 0., 1.);
  float diffuseLevel = (.87 + .13 * wrap) * (.895 + .16 * height + .035 * layer);
  float sheen = .014 * wrap * wrap + (.012 + .13 * smoothstep(.41,.86,height) + .022 * layer) * facingLight;
  float rimExposure = .80 + .34 * layer;
  if (fiberOnly) {
    float variation = .5 + fiberLightData.x;
    float tip = fiberLightData.y;
    diffuseLevel = (.87 + .13 * wrap) * (.935 + .11 * variation + .035 * tip);
    sheen = .014 * wrap * wrap + fiberLightData.z * facingLight;
    rimExposure = 1.;
  }
  float grazing = 1. - smoothstep(.09, .83, abs(normal.z));
  float backlit = smoothstep(-.20, .79, dot(normal.xy, vec2(.66, -.75)));
  float upper = dot(outward, normalize(vec2(.96, -.28)));
  float fibers = socket < 3.7 ? socketFibers(p, n) : .5;
  float buried = smoothstep(-.12, .82, pocketDepth);
  float crease = (1. - smoothstep(-.12, 1.65 + 1.30 * upper + .6 * (fibers - .5), socket))
    * mix(.24, 1., buried);
  float contact = (1. - smoothstep(-.04, .38, socket)) * mix(.35, 1., buried);
  float lip = smoothstep(.03,.49,socket) * (1. - smoothstep(1.10,3.65,socket));
  float gathered = clamp(.22 - .52 * outward.x + 1.14 * outward.y, 0., 1.22);
  float fiberLight = (sheen + .46 * grazing * backlit * rimExposure) * (1. - crease)
    + lip * (.14 + .22 * fibers) * gathered * mix(.40, 1., local.z);
  float pileRelief = fiberOnly
    ? ((fiberLightData.y - .46) * .16 + (fibers - .48) * .11)
        * (1. - smoothstep(1.5, 3.65, socket))
    : 0.;
  diffuseLevel = (diffuseLevel * (1. - .48 * crease * (.76 + .18 * upper)) + pileRelief)
    * (1. - (.36 + .04 * upper) * contact);
  float fill = .925 + .075 * smoothstep(.22, .81, height);
  float backing = diffuseLevel * fill;
  float exposure = backing * backing * (.72 + .39 * wrap) + 1.45 * fiberLight * fill;
  vec3 base = dye(exposure, diffuseLevel, fiberLight, fill);
  if (layer <= 0. && socket < 3.6) {
    // Project the signed-distance gradient onto one screen pixel. Near
    // the limb, the same pixel covers more of the eye's tangent plane.
    vec3 gradient = view * vec3(outward, 0.);
    vec3 surfaceNormal = view * n;
    float facing = surfaceNormal.z < 0. ? min(-.15, surfaceNormal.z) : max(.15, surfaceNormal.z);
    vec2 screenGradient = gradient.xy - gradient.z * surfaceNormal.xy / facing;
    float aa = clamp(.5 * rasterFootprint() * (abs(screenGradient.x) + abs(screenGradient.y)),
                     .075, 3.6);
    if (socket >= aa) return base;
    vec2 curve = local.xy * .94;
    vec3 beadN = normalize(view * vec3(curve, sqrt(max(.02, 1. - dot(curve, curve)))));
    vec2 key = beadN.xy - vec2(.59, -.865);
    key = vec2(key.x - .76 * key.y, key.y) / vec2(.55, .70);
    vec2 side = beadN.xy - vec2(.61, -.195);
    side = vec2(side.x - .37 * side.y, side.y) / vec2(.47, 1.01);
    float inkValue = max(ink.r, max(ink.g, ink.b));
    vec3 bead = ink * sqrt(inkValue) * (.40 + .24 * beadN.z + .24 * inkValue)
      + color * (.003 + .018 * pow(1. - clamp(beadN.z, 0., 1.), 1.6));
    bead += (mix(vec3(1.), color, .28) * .38 * exp(-dot(key,key))
      + mix(vec3(1.),color,.72) * .13 * exp(-dot(side,side))) * smoothstep(-.12,.55,-socket);
    float beadMask = 1. - smoothstep(-aa, aa, socket);
    base = mix(base, bead, inkAlpha * beadMask);
  }
  return base;
}

vec3 coatRoot(vec3 p, float altitude, inout vec3 n) {
  vec3 foot = p - altitude * n;
  if (altitude > 0.) {
    // The sampled field describes the body but is not a unit distance
    // everywhere. Correct the root along its normal before sampling pile.
    float residual = mapSDF(foot);
    float gradient = mapSDF(foot + .5 * n) - mapSDF(foot - .5 * n);
    vec3 projected = foot - n * clamp(residual / max(.25, gradient), -2., 2.);
    // A step can cross a thin appendage or a crease. Keep it only if
    // the sampled surface is closer at the new point.
    if (abs(mapSDF(projected)) < abs(residual)) {
      foot = projected;
    } else {
      vec3 midpoint = mix(foot, projected, .5);
      if (abs(mapSDF(midpoint)) < abs(residual)) foot = midpoint;
    }
    n = calcNormal(foot);
  }
  return foot;
}

vec4 traceCoat(vec2 xy) {
  mat3 view = mat3(viewX, viewY, viewZ);
  mat3 inv = mat3(vec3(viewX.x,viewY.x,viewZ.x), vec3(viewX.y,viewY.y,viewZ.y), vec3(viewX.z,viewY.z,viewZ.z));
  float span2 = radius * radius - dot(xy, xy);
  if (span2 <= 0.) {
    return vec4(0.);
  }
  float span = sqrt(span2);
  vec3 ro = pivot + inv * vec3(xy, radius);
  vec3 rd = inv * vec3(0.,0.,-1.);
  float start = radius - span, stop = radius + span;
  // Outside the packed field, mapSDF is bounded below by distance to
  // its box. Include the outer layer and its antialiasing in that bound.
  float padding = 3.05 + hitTolerance + pixelHalfDiagonal * rasterFootprint();
  vec3 low = boxMin - padding, high = boxMin + boxSpan + padding;
  if (isCapsule > .5) {
    vec3 extent = vec3(capsuleDims.x, capsuleDims.x + capsuleDims.y, capsuleDims.x);
    low = pivot - extent - padding;
    high = pivot + extent + padding;
  }
  for (int axis = 0; axis < 3; axis++) {
    if (abs(rd[axis]) < .00001) {
      if (ro[axis] < low[axis] || ro[axis] > high[axis]) return vec4(0.);
    } else {
      float a = (low[axis] - ro[axis]) / rd[axis];
      float b = (high[axis] - ro[axis]) / rd[axis];
      start = max(start, min(a, b));
      stop = min(stop, max(a, b));
    }
  }
  if (start > stop) return vec4(0.);
  vec4 samples[6];
  float depths[6];
  float previousDepth = 0.;
  bool needsSorting = false;
  for (int pass = 0; pass < 6; pass++) {
    samples[pass] = vec4(0.);
    depths[pass] = 1.e6;
    // Sample the long wisps between the outer layers and the shorter
    // fibers midway down the coat.
    bool fiberOnly = pass == 1 || pass == 3;
    float layer = pass == 0 ? 1. : pass == 1 ? 2.25 / 3.05 :
      pass == 2 ? 2. / 3. : pass == 3 ? 1.60 / 3.05 :
      (5. - float(pass)) / 3.;
    float layerCoverage;
    float t = surfaceHit(ro, rd, start, stop, 3.05 * layer, layerCoverage);
    if (t < 0.) continue;
    if (layerCoverage == 1.) start = max(start, t - .14);
    vec3 p = ro + rd * t;
    vec3 n = calcNormal(p);
    // Fade the extra wisp layer into a grazing view as the avatar turns.
    float wispCoverage = pass == 1
      ? 1. - smoothstep(.35, .60, abs(dot(n, rd)))
      : 1.;
    if (wispCoverage <= 0.) continue;
    vec3 local;
    float altitude = 3.05 * layer;
    vec3 foot = coatRoot(p, altitude, n);
    vec2 outward;
    float socket = socketDistance(foot, n, local, outward);
    if (layer > 0. && !fiberOnly && socket < 3.6) {
      // Raised pile packs down at the eye rim, just like individual fibers.
      float loft = socketLoft(socket);
      altitude *= loft;
      t = surfaceHit(ro, rd, start, stop, altitude, layerCoverage);
      if (t < 0.) continue;
      p = ro + rd * t;
      n = calcNormal(p);
      foot = coatRoot(p, altitude, n);
      socket = socketDistance(foot, n, local, outward);
    }
    vec3 unseated = foot;
    if (layer <= 0. && socket < 3.6) {
      t = seatedHit(ro, rd, n, t, stop);
      if (t < 0.) continue;
      p = ro + rd * t;
      foot = p;
      socket = socketDistance(p, n, local, outward);
    }
    float wave = .21 * sin(dot(foot, vec3(.11,.045,.08)))
      + .14 * sin(.13 * foot.y - .07 * foot.z);
    float angle = .22 + .94 * (view * roundedNormal(foot, n)).x + wave;
    vec3 sweep = inv * vec3(sin(angle),cos(angle),.18);
    vec3 lean = sweep - n * dot(n,sweep);
    float alpha = layerCoverage * wispCoverage;
    // Keep the lateral component after recomputing the normal at the root.
    float fiberAltitude = max(0., dot(p - foot, n));
    // A partially covered pixel still samples fibers on the actual shell.
    if (layerCoverage < 1.) fiberAltitude = min(altitude, fiberAltitude);
    vec3 fiberSample = p - n * fiberAltitude;
    // The solid backing uses the brush texture even when fibers cover it.
    vec4 fibers = layer > 0. && socket > .02
      ? strands(fiberSample, foot, n, lean, fiberAltitude, socket, local.xy)
      : vec4(0.);
    if (fiberOnly && alpha * (fibers.x * .72) < .001) continue;
    vec3 root = foot - (1.05 / 3.05) * altitude * lean;
    if (fiberOnly && fibers.x > .001) {
      float tip = fibers.z / fibers.x;
      float rise = max(0., fiberAltitude - (.52 * socketLoft(socket) + .065));
      float reach = rise / (.30 + .18 * tip);
      root = foot + .7 * reach * lean;
    }
    float height = brushedHeight(root, lean, view * n);
    // Farther strands occupy less area than the shorter backing fibers.
    if (layer > 0.) {
      float pile = fiberOnly ? 0. : smoothstep(.18 + .36 * layer, .32 + .36 * layer, height)
        * (.54 + .27 * layer);
      // At grazing angles the ray crosses more pile within the same layer.
      // Increase coverage only where this shell already contains fibers.
      float grazing = 1. - smoothstep(.10, .43, abs(dot(n, rd)));
      pile = mix(pile, 1., .20 * grazing * step(.01, pile));
      alpha *= pile * smoothstep(.1, 1.2, socket) + (1. - pile) * fibers.x * .72;
    }
    if (alpha < .001) continue;
    float seat = min(1.55, max(0., unseated.z) * .40);
    float pocketDepth = dot(unseated - p, n) / max(.01, seat);
    // Root variation lights individual fibers; the brush height comes
    // from the mipmapped root volume for both fibers and shells.
    vec3 shade = coat(foot, n, view, layer, height, socket, local, outward, lean,
                      fiberOnly, fibers.yzw / max(.001, fibers.x), pocketDepth);
    samples[pass] = vec4(shade * alpha, alpha);
    depths[pass] = t;
    needsSorting = needsSorting || t < previousDepth;
    previousDepth = t;
  }

  // A compressed shell can end up behind the next layer. Resolve the
  // visible samples by ray distance before blending their coverage.
  if (needsSorting) {
    for (int i = 0; i < 5; i++) {
      bool swapped = false;
      for (int j = 0; j < 5; j++) {
        if (j >= 5 - i) break;
        if (depths[j] <= depths[j + 1]) continue;
        float depth = depths[j];
        vec4 sampleColor = samples[j];
        depths[j] = depths[j + 1];
        samples[j] = samples[j + 1];
        depths[j + 1] = depth;
        samples[j + 1] = sampleColor;
        swapped = true;
      }
      if (!swapped) break;
    }
  }
  vec4 acc = vec4(0.);
  for (int i = 0; i < 6; i++) {
    acc += (1. - acc.a) * samples[i];
  }
  // The discrete shells miss some subpixel strand coverage at the fringe.
  // Compensate on partial pixels and preserve their premultiplied color.
  // Coarse pixels already gather more coverage from the shell footprint.
  float fringe = mix(1., .45, smoothstep(1.1, 2.75, rasterFootprint()));
  // Capsules use an analytic distance field with a smoother silhouette.
  if (isCapsule > .5) fringe = .15;
  return acc * (1. + fringe * (1. - acc.a));
}

void main() {
  result = traceCoat(FlutterFragCoord().xy - pivot.xy);
}
