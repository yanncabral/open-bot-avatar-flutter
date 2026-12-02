// Lighting and swept pile adapted from Open Bot Avatar by Dominik Scholz (MIT).
#include <flutter/runtime_effect.glsl>
#define OBA_FULL_VOLUME
#include "surface.glsl"

out vec4 result;
uniform sampler2D rootVolume;

float hash(vec3 p) {
  p = fract(p * 0.1031);
  p += dot(p, p.yzx + 33.33);
  return fract((p.x + p.y) * p.z);
}

float rootTexel(vec3 cell, float side, float level) {
  vec3 ijk = mod(cell, side);
  vec2 tile = vec2(mod(ijk.z, 8.), floor(ijk.z / 8.)) * side;
  if (level > 2.) {
    tile += vec2(256., (level - 3.) * 8.);
    return texture(rootVolume, (tile + ijk.xy + .5) / 512.).g;
  }
  vec3 channels = texture(rootVolume, (tile + ijk.xy + .5) / 512.).rgb;
  return level < .5 ? channels.r : level < 1.5 ? channels.g : channels.b;
}

float sampleRootLevel(vec3 position, float level) {
  // Interpolate across the separate Z slices in the atlas explicitly.
  float side = 64. * exp2(-level);
  vec3 p = position * side - .5;
  vec3 cell = floor(p);
  vec3 f = fract(p);
  float lo = mix(mix(rootTexel(cell,side,level),
    rootTexel(cell + vec3(1.,0.,0.),side,level), f.x),
    mix(rootTexel(cell + vec3(0.,1.,0.),side,level),
    rootTexel(cell + vec3(1.,1.,0.),side,level), f.x), f.y);
  cell.z += 1.;
  float hi = mix(mix(rootTexel(cell,side,level),
    rootTexel(cell + vec3(1.,0.,0.),side,level), f.x),
    mix(rootTexel(cell + vec3(0.,1.,0.),side,level),
    rootTexel(cell + vec3(1.,1.,0.),side,level), f.x), f.y);
  return mix(lo, hi, f.z);
}

float roots(vec3 position) {
  float level = clamp(log2(max(1., 64. * pixelSize / 15.)), 0., 6.);
  // Blend the coarse levels so a small avatar can resize without jumping
  // between markedly different, low-resolution root patterns.
  if (level <= 2.) return sampleRootLevel(position, floor(level + .5));
  float lower = floor(level);
  float base = sampleRootLevel(position, lower);
  if (level == lower) return base;
  return mix(base, sampleRootLevel(position, lower + 1.), fract(level));
}

float brushedHeight(vec3 root, vec3 lean) {
  vec3 p = root / 15.;
  vec3 stepUV = lean * .019;
  float locks = 4. * roots(p);
  // At small sizes the two inner taps on either side resolve into one.
  if (pixelSize >= 1. / 1.28) {
    locks += 5. * (roots(p + 1.4 * stepUV) + roots(p - 1.4 * stepUV));
    locks += roots(p + 3. * stepUV) + roots(p - 3. * stepUV);
  } else {
    for (int i = 1; i <= 3; i++) {
      vec3 delta = float(i) * stepUV;
      locks += (4. - float(i)) * (roots(p + delta) + roots(p - delta));
    }
  }
  return clamp(.5 + 1.65 * (locks / 16. - .5) + .16 * (roots(.42 * p) - .5), 0., 1.);
}

// Interpolate between the four sections of the reference ribbon.
float strandProgress(float rise) {
  if (rise < .12) return rise / .36;
  if (rise < .28) return 1. / 3. + (rise - .12) / .48;
  return 2. / 3. + (rise - .28) / .60;
}

// Evaluate tapered cross-sections of individual strands at a given height.
// Roots are jittered in model space, so the same fibers remain attached to the
// coat as it turns. The grid orientations are blended near a planar seam.
vec4 strandSection(vec2 xy, vec2 lean, float surface, float altitude, float flow, vec3 tangent, vec3 bitangent,
                   vec3 normal, vec3 sweep, vec2 edge, float edgePull, float socket) {
  const float density = 1.82;
  float detail = min(1., 1. / (2.56 * pixelSize));
  float rootFraction = max(2., ceil(8. * sqrt(detail))) / 8.;
  // The shader samples round sections, so preserve area as roots are culled.
  float widthScale = inversesqrt(rootFraction);
  vec2 position = xy * density;
  // The reference strand starts above the body and rises quadratically.
  // Fur is packed down against the socket rim.
  float loft = mix(.07, 1., smoothstep(.75, 3.7, socket));
  float rise = max(0., altitude - (.52 * loft + .065));
  float middleProgress = strandProgress(rise / (2.7 * loft));
  vec2 footprint = position - density * middleProgress * 2.7 * loft * lean * .86;
  vec2 cell = floor(footprint);
  float coverage = 0.;
  vec3 samples = vec3(0.);
  // A curved strand can cross into this cell from either side of the
  // estimated footprint, including the corners.
  for (int i = 0; i < 9; i++) {
    vec2 id = cell + vec2(mod(float(i), 3.) - 1., floor(float(i) / 3.) - 1.);
    if (rootFraction < 1. && hash(vec3(id, surface + 47.)) >= rootFraction) continue;
    float variation = hash(vec3(id, surface));
    if (socket < .10 - .08 * variation) continue;
    float lengthSeed = hash(vec3(id.yx + 9.3, surface + 13.));
    float fiberLength = mix(1.6, 3.8, lengthSeed) * loft;
    float progress = strandProgress(rise / fiberLength);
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
    vec2 center = root + density * fiberLength * along;
    float width = (.073 + .11 * lengthSeed) * (1. - .94 * progress) * widthScale;
    vec2 delta = (position - center) / density;
    float crossDistance = length(delta);
    vec3 lateral = surface == 11. ? vec3(0., delta.y, delta.x) :
                   surface == 21. ? vec3(delta.x, 0., delta.y) :
                                    vec3(delta, 0.);
    vec2 screenDelta = (mat3(viewX, viewY, viewZ) * lateral).xy;
    // A grazing view compresses a model-space section into fewer pixels.
    float foreshortening = length(screenDelta) / max(.001, crossDistance);
    float aa = min(.19, pixelSize * .28 / max(.5, foreshortening));
    float strand = 1. - smoothstep(max(0., width - aa), width + aa, crossDistance);
    strand *= 1. - smoothstep(.89, 1., progress);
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
  return weights.x * strandSection(point.zy, lean.zy, 11., altitude, flow, tangent, bitangent, normal, lean, edge, edgePull, socket) +
         weights.y * strandSection(point.xz, lean.xz, 21., altitude, flow, tangent, bitangent, normal, lean, edge, edgePull, socket) +
         weights.z * strandSection(point.xy, lean.xy, 31., altitude, flow, tangent, bitangent, normal, lean, edge, edgePull, socket);
}

vec3 toLab(vec3 rgb) {
  vec3 linear = mix(rgb / 12.92, pow((rgb + .055) / 1.055, vec3(2.4)), step(vec3(.04045), rgb));
  vec3 lms = mat3(.41222147,.21190350,.08830246, .53633254,.68069955,.28171884, .05144599,.10739696,.62997870) * linear;
  return mat3(.21045426,1.97799850,.02590404, .79361779,-2.42859221,.78277177, -.00407205,.45059371,-.80867577) * pow(lms, vec3(1./3.));
}

vec3 fromLab(vec3 lab) {
  vec3 lms = mat3(1.,1.,1., .39633778,-.10556135,-.08948418, .21580376,-.06385417,-1.29148555) * lab;
  return mat3(4.07674166,-1.26843800,-.00419609, -3.30771159,2.60975740,-.70341861, .23096993,-.34131940,1.70761470) * (lms*lms*lms);
}

float shoulder(float distance, float room) {
  float knee = room * .5;
  return distance <= knee ? distance : room - knee * exp((knee - distance) / max(knee, 0.001));
}

vec3 dye(float exposure, float diffuse, float fiberLight, float fill) {
  vec3 lab = toLab(color);
  float value = max(color.r, max(color.g, color.b));
  vec3 hue = value > .001 ? color / value : vec3(1.);
  float weakest = min(hue.r, min(hue.g, hue.b));
  vec3 peak = hue + (1. - hue) * (.16 + .84 * (hue - weakest));
  float top = toLab(peak).x;
  float mid = clamp(lab.x, .16, max(.16, top - .025));
  float change = .82 * (pow(max(0., exposure), 1./3.) - 1.);
  float lightness = change < 0. ? mid - shoulder(-change, mid) : mid + shoulder(change, top - mid);
  vec2 chroma = lab.yz * min(1., mid / max(.001, lab.x)) * min(1., lightness / mid);
  vec3 rgb = fromLab(vec3(lightness, chroma));
  // Fit the dye into gamut by reducing chroma while retaining its hue.
  float low = 0., high = 1.;
  if (min(rgb.r,min(rgb.g,rgb.b)) < 0. || max(rgb.r,max(rgb.g,rgb.b)) > 1.) {
    for (int i = 0; i < 7; i++) {
      float k = .5 * (low + high);
      vec3 trial = fromLab(vec3(lightness, chroma * k));
      if (min(trial.r,min(trial.g,trial.b)) >= 0. && max(trial.r,max(trial.g,trial.b)) <= 1.) low = k;
      else high = k;
    }
    rgb = fromLab(vec3(lightness, chroma * low));
  }
  rgb = clamp(rgb, 0., 1.);
  rgb = mix(rgb * 12.92, 1.055 * pow(rgb, vec3(1./2.4)) - .055, step(vec3(.0031308), rgb));
  float hueAngle = atan(lab.z, lab.y) * 57.29578;
  float yellow = (1. - smoothstep(22., 32., abs(hueAngle - 90.))) *
      smoothstep(.025, .085, length(lab.yz)) * smoothstep(.54, .75, lab.x);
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
    if (d < .055) return t;
    if (d < nearest) {
      nearest = d;
      nearestT = t;
    }
    t += max(.07, d * .76);
    if (t > stop) break;
  }
  // Preserve subpixel silhouettes when the ray narrowly misses this layer.
  if (nearest < .5 * pixelSize) {
    coverage = .5 * (1. - smoothstep(.055, .5 * pixelSize, nearest));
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

vec3 coat(vec3 p, vec3 n, mat3 view, float layer, float height, float socket, vec3 local, vec2 outward,
          bool fiberOnly, vec3 fiberLightData, float pocketDepth) {
  vec3 normal = view * roundedNormal(p, n);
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
    float aa = clamp(.5 * pixelSize * (abs(screenGradient.x) + abs(screenGradient.y)),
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
  float padding = 3.05 + max(.055, .5 * pixelSize);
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
  vec4 acc = vec4(0.);
  for (int pass = 0; pass < 5; pass++) {
    // Sample the longer strands between the middle pile layers. At the
    // outermost layer the reference rise curve cannot reach the sample.
    bool fiberOnly = pass == 2;
    float layer = pass < 2 ? (3. - float(pass)) / 3. : fiberOnly ? 1.60 / 3.05 : (4. - float(pass)) / 3.;
    float layerCoverage;
    float t = surfaceHit(ro, rd, start, stop, 3.05 * layer, layerCoverage);
    if (t < 0.) continue;
    if (layerCoverage == 1.) start = max(start, t - .14);
    vec3 p = ro + rd * t;
    vec3 n = calcNormal(p);
    vec3 local;
    vec3 foot = p - 3.05 * layer * n;
    if (layer > 0.) {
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
    vec3 unseated = foot;
    vec2 outward;
    float socket = socketDistance(foot, n, local, outward);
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
    vec3 root = foot - 1.05 * layer * lean;
    float height = brushedHeight(root, lean);
    float alpha = layerCoverage;
    // Keep the lateral component after recomputing the normal at the root.
    float fiberAltitude = max(0., dot(p - foot, n));
    vec3 fiberSample = p - n * fiberAltitude;
    vec4 fibers = socket > .02
      ? strands(fiberSample, foot, n, lean, fiberAltitude, socket, local.xy)
      : vec4(0.);
    // Farther strands occupy less area than the shorter backing fibers.
    if (pass < 4) {
      float pile = fiberOnly ? 0. : smoothstep(.18 + .36 * layer, .32 + .36 * layer, height)
        * (.54 + .27 * layer);
      alpha *= pile * smoothstep(.1, 1.2, socket) + (1. - pile) * fibers.x * .72;
    }
    if (alpha < .001) continue;
    float seat = min(1.55, max(0., unseated.z) * .40);
    float pocketDepth = dot(unseated - p, n) / max(.01, seat);
    vec3 shade = coat(foot,n,view,layer,clamp(height + .28 * fibers.y, 0., 1.), socket, local, outward,
                      fiberOnly, fibers.yzw / max(.001, fibers.x), pocketDepth);
    acc += (1. - acc.a) * vec4(shade * alpha, alpha);
  }
  return acc;
}

void main() {
  vec2 xy = FlutterFragCoord().xy - pivot.xy;
  // Small coats are drawn on a 32-pixel bitmap in the reference renderer.
  if (2. * radius < 32. * pixelSize) {
    float rasterPixel = 2. * radius / 32.;
    vec2 uv = xy / rasterPixel - .5;
    vec2 base = (floor(uv) + .5) * rasterPixel;
    vec2 amount = fract(uv);
    vec2 dx = vec2(rasterPixel, 0.), dy = vec2(0., rasterPixel);
    vec4 top = mix(traceCoat(base), traceCoat(base + dx), amount.x);
    vec4 bottom = mix(traceCoat(base + dy), traceCoat(base + dx + dy), amount.x);
    result = mix(top, bottom, amount.y);
  } else {
    result = traceCoat(xy);
  }
  result *= tintAlpha;
}
