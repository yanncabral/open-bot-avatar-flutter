// Lighting and swept pile adapted from Open Bot Avatar by Dominik Scholz (MIT).
#include <flutter/runtime_effect.glsl>
#include "surface.glsl"

out vec4 result;

float hash(vec3 p) {
  p = fract(p * 0.1031);
  p += dot(p, p.yzx + 33.33);
  return fract((p.x + p.y) * p.z);
}

float roots(vec3 p) {
  vec3 i = floor(p), f = fract(p);
  f = f * f * (3. - 2. * f);
  return mix(
    mix(mix(hash(i), hash(i + vec3(1.,0.,0.)), f.x),
        mix(hash(i + vec3(0.,1.,0.)), hash(i + vec3(1.,1.,0.)), f.x), f.y),
    mix(mix(hash(i + vec3(0.,0.,1.)), hash(i + vec3(1.,0.,1.)), f.x),
        mix(hash(i + vec3(0.,1.,1.)), hash(i + vec3(1.,1.,1.)), f.x), f.y), f.z);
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

float surfaceHit(vec3 ro, vec3 rd, float start, float stop, float layer) {
  float t = start;
  for (int i = 0; i < 56; i++) {
    float d = mapSDF(ro + rd * t) - layer;
    if (d < .055) return t;
    t += max(.07, d * .76);
    if (t > stop) break;
  }
  return -1.;
}

vec3 coat(vec3 p, vec3 n, mat3 view, float layer, float height, float socket, vec3 local) {
  vec3 extent = max(vec3((boxSpan.xy - 9.) * .5, halfDepth), vec3(1.));
  if (isCapsule > .5) extent = vec3(capsuleDims.x, capsuleDims.x + capsuleDims.y, capsuleDims.x);
  vec3 normal = normalize(view * normalize(n + .78 * (p - pivot) / extent));
  float diffuse = dot(normal, normalize(vec3(-.52, -.83, .62)));
  float wrap = clamp((diffuse + .65) / 1.65, 0., 1.);
  float facingLight = clamp(.66 + .34 * diffuse, 0., 1.);
  float diffuseLevel = (.87 + .13 * wrap) * (.895 + .16 * height + .035 * layer);
  float sheen = .014 * wrap * wrap + (.012 + .13 * smoothstep(.41,.86,height) + .022 * layer) * facingLight;
  float grazing = 1. - smoothstep(.09, .83, abs(normal.z));
  float backlit = smoothstep(-.20, .79, dot(normal.xy, vec2(.66, -.75)));
  float crease = (1. - smoothstep(-.12, 2.55, socket));
  float contact = 1. - smoothstep(-.04, .38, socket);
  float lip = smoothstep(.03,.49,socket) * (1. - smoothstep(1.10,3.65,socket));
  float fiberLight = (sheen + .46 * grazing * backlit * (.80 + .34 * layer)) * (1. - crease)
    + lip * (.12 + .19 * height) * clamp(.25 + local.y, 0., 1.);
  diffuseLevel *= (1. - .39 * crease) * (1. - .36 * contact);
  float fill = .925 + .075 * smoothstep(.22, .81, height);
  float backing = diffuseLevel * fill;
  // The packed undercoat shades the roots while raised fibers catch the light.
  float exposure = max(.02, backing * backing * (.72 + .39 * wrap)
    + 1.20 * fiberLight * fill - mix(.15, .015, height));
  vec3 base = dye(exposure, diffuseLevel, fiberLight, fill);
  if (layer <= 0. && socket < .55) {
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
    base = mix(bead, base, 1. - inkAlpha * (1. - smoothstep(-max(.16, pixelSize * .14),max(.16, pixelSize * .14),socket)));
  }
  return base;
}

void main() {
  mat3 view = mat3(viewX, viewY, viewZ);
  mat3 inv = mat3(vec3(viewX.x,viewY.x,viewZ.x), vec3(viewX.y,viewY.y,viewZ.y), vec3(viewX.z,viewY.z,viewZ.z));
  vec2 xy = FlutterFragCoord().xy - pivot.xy;
  float span2 = radius * radius - dot(xy, xy);
  if (span2 <= 0.) {
    result = vec4(0.);
    return;
  }
  float span = sqrt(span2);
  vec3 ro = pivot + inv * vec3(xy, radius);
  vec3 rd = inv * vec3(0.,0.,-1.);
  float start = radius - span, stop = radius + span;
  vec4 acc = vec4(0.);
  for (int pass = 0; pass < 4; pass++) {
    float layer = (3. - float(pass)) / 3.;
    float t = surfaceHit(ro, rd, start, stop, 3.05 * layer);
    if (t < 0.) continue;
    start = max(start, t - .14);
    vec3 p = ro + rd * t;
    vec3 n = calcNormal(p);
    vec3 local;
    float socket = socketDistance(p, n, local);
    float wave = .21 * sin(dot(p, vec3(.11,.045,.08))) + .14 * sin(.13 * p.y - .07 * p.z);
    float angle = .22 + .94 * (view * n).x + wave;
    vec3 sweep = inv * vec3(sin(angle),cos(angle),.18);
    vec3 lean = sweep - n * dot(n,sweep);
    vec3 root = p - layer * (3.05 * n + 1.05 * lean);
    vec3 comb = normalize(lean + vec3(.0001, .0002, .0003));
    // Stretch the fine grain along the comb direction while keeping the
    // underlying locks attached to the solid as it turns.
    vec3 grain = (root - comb * dot(root, comb) * .54) * 2.4;
    float locks = .60 * roots(root * 1.28) + .26 * roots(grain)
      + .14 * roots(grain + .45 * comb);
    float height = clamp(.5 + 1.65 * (locks - .5) + .16 * (roots(root * .62) - .5), 0., 1.);
    float alpha = 1.;
    if (pass < 3) {
      alpha = smoothstep(.18 + .36 * layer, .32 + .36 * layer, height)
        * smoothstep(.1, 1.2, socket) * (.54 + .27 * layer);
    }
    if (alpha < .001) continue;
    vec3 shade = coat(p,n,view,layer,height,socket,local);
    acc += (1. - acc.a) * vec4(shade * alpha, alpha);
  }
  result = acc * tintAlpha;
}
