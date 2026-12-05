uniform sampler2D volumeField;
uniform vec4 atlas; // grid X, Y, Z and tiles per row
uniform vec2 atlasSize;
uniform vec3 boxMin;                 // (x0, y0, z0) in viewBox units
uniform vec3 boxSpan;                // (spanX, spanY, spanZ) in viewBox units
uniform vec2 voxelStep;              // (stepXY, stepZ) for smooth normal gradients
uniform vec3 pivot;                  // (cx, cy, 0) in viewBox units
uniform float radius;                // half-size of orthographic render square, viewBox units
uniform float halfDepth;             // max half depth, viewBox units
uniform float bottomY;               // bottom of avatar bounds, viewBox units
uniform float pixelSize;             // viewBox units per pixel
uniform float isCapsule;               // 1 for state marks (thinking dots / blocked bar)
uniform vec2 capsuleDims;            // (radius, halfStem) for capsule marks
uniform vec3 viewX;
uniform vec3 viewY;
uniform vec3 viewZ;                   // yaw-then-pitch rotation matrix (model -> screen, Y-down)
uniform vec3 color;                  // glass tint color (0..1)
uniform vec3 ink;                    // eye ink color (0..1)
uniform vec4 eyeRegion[2];           // face-plane center, square span, max host depth
uniform vec2 eyeSize[2];
#ifndef EYE_OUTLINE_POINTS
#define EYE_OUTLINE_POINTS 24
#endif
#ifdef GLASS_FIELD_24_BIT
uniform sampler2D glassSockets;
#else
uniform vec2 eyeOutline[2 * EYE_OUTLINE_POINTS];
#endif
uniform float inkAlpha;

const float FAR = 3.8;

float readTexel(vec2 xy, float z) {
  vec2 tile = vec2(mod(z, atlas.w), floor(z / atlas.w)) * atlas.xy;
  vec3 channels = texture(volumeField, (tile + xy + 0.5) / atlasSize).rgb;
#ifdef GLASS_FIELD_24_BIT
  // Recover the packed bytes at the texel center before interpolating.
  // Remove the sign bias first to preserve small distances near the surface.
  vec3 bytes = floor(channels * 255. + .5);
  float distance = dot(bytes - vec3(128., 0., 0.),
                       vec3(.25, 1. / 1024., 1. / 262144.));
  float near = clamp(distance, -31., 31.);
  return near + (distance - near) * 256.;
#else
  return dot(channels.rg, vec2(256., 1.)) * (255. * 64. / 65535.) - 32.;
#endif
}

float readPlane(vec2 pos, float z) {
  vec2 lo = floor(pos);
  vec2 hi = min(lo + 1., atlas.xy - 1.);
  vec2 amount = fract(pos);
  return mix(mix(readTexel(lo, z), readTexel(vec2(hi.x, lo.y), z), amount.x),
             mix(readTexel(vec2(lo.x, hi.y), z), readTexel(hi, z), amount.x), amount.y);
}

// Exact 3D Signed Distance (negative inside, positive outside) directly from Volume.parts!
float mapSDF(vec3 p) {
  if (isCapsule > 0.5) {
    vec3 q = p - pivot;
    q.y -= clamp(q.y, -capsuleDims.y, capsuleDims.y);
    return length(q) - capsuleDims.x;
  }
#ifdef OBA_FULL_VOLUME
  vec3 q = p;
#else
  vec3 q = vec3(p.x, p.y, abs(p.z));
#endif
  vec3 boxMax = boxMin + boxSpan;
  vec3 cl = clamp(q, boxMin, boxMax);
  vec3 outVec = q - cl;
  float outDist = length(outVec);

  vec3 texel = (cl - boxMin) / boxSpan * (atlas.xyz - 1.);
#ifdef GLASS_FIELD_24_BIT
  // Match the texel-center mapping and subtexel weights of the reference's
  // filtered 3D texture when sampling the packed 2D atlas.
  texel = (texel + .5) / atlas.xyz * atlas.xyz - .5;
  if (quantizeVolumeWeights > .5) texel = floor(texel * 256. + .5) / 256.;
  texel = clamp(texel, vec3(0.), atlas.xyz - 1.);
#endif
  float z = floor(texel.z);
  float sdInsidePos = mix(readPlane(texel.xy, z),
                          readPlane(texel.xy, min(z + 1., atlas.z - 1.)), fract(texel.z));

  if (outDist > 0.0001) {
    return max(-sdInsidePos, 0.0) + outDist;
  }
  return -sdInsidePos;
}

// Exact 6-tap central-difference gradient over the 3D SDF (correctly scaled for anisotropic voxelStep,
// zero mixed-derivative contamination at concave grooves/corners!).
vec3 calcNormalStride(vec3 p, float mult) {
  if (isCapsule > 0.5) {
    const float e = 0.12;
    return normalize(vec3(
      mapSDF(p + vec3(e, 0., 0.)) - mapSDF(p - vec3(e, 0., 0.)),
      mapSDF(p + vec3(0., e, 0.)) - mapSDF(p - vec3(0., e, 0.)),
      mapSDF(p + vec3(0., 0., e)) - mapSDF(p - vec3(0., 0., e))
    ));
  }
  float hx = voxelStep.x * mult;
  float hz = voxelStep.y * mult;
  vec3 g = vec3(
    (mapSDF(p + vec3(hx, 0., 0.)) - mapSDF(p - vec3(hx, 0., 0.))) / hx,
    (mapSDF(p + vec3(0., hx, 0.)) - mapSDF(p - vec3(0., hx, 0.))) / hx,
    (mapSDF(p + vec3(0., 0., hz)) - mapSDF(p - vec3(0., 0., hz))) / hz
  );
  float len = length(g);
  return len > 1e-5 ? g / len : vec3(0.0, 0.0, 1.0);
}

vec3 calcNormal(vec3 p) {
  return calcNormalStride(p, 0.90);
}

// The animated eye contour is passed as a polygon. Inverting the seated
// bead's cant and taper keeps its shape stable during blinks and morphs.
float socketDistance(vec3 p, vec3 normal, out vec3 local, out vec2 outward) {
  outward = vec2(0.);
  local = vec3(0.);
  if (normal.z < 0.05 || p.z < 0.) return FAR;
  for (int i = 0; i < 2; i++) {
    vec4 region = eyeRegion[i];
    vec2 delta = p.xy - region.xy;
    if (region.z <= 0. || p.z > region.w + 2.5 ||
        max(abs(delta.x), abs(delta.y)) >= region.z * 0.49) continue;
    vec2 size = eyeSize[i];
#ifdef GLASS_FIELD_24_BIT
    vec2 uv = (delta / region.z + 0.5) * 96.0 - 0.5;
    vec2 lo = floor(uv);
    vec2 hi = lo + 1.0;
    vec2 t = fract(uv);
    vec2 shift = vec2(float(i) * 96.0 + 0.5, 0.5);
    vec2 atlasSize = vec2(192.0, 96.0);
    float a = texture(glassSockets, (shift + lo) / atlasSize).r;
    float b = texture(glassSockets, (shift + vec2(hi.x, lo.y)) / atlasSize).r;
    float c = texture(glassSockets, (shift + vec2(lo.x, hi.y)) / atlasSize).r;
    float d = texture(glassSockets, (shift + hi) / atlasSize).r;
    float distance = (mix(mix(a, b, t.x), mix(c, d, t.x), t.y) - 0.5) * 7.6;
    if (distance >= 3.6) continue;
    local.xy = 2.0 * delta / max(size, vec2(0.01));
    local.z = smoothstep(.35, 1.5, size.y / max(.01, size.x));
#else
    float exposure = 0.8 - 0.175 * clamp(size.y / size.x - 1., 0., 1.);
    float cap = min(1., size.x / size.y);
    float v = min(0.9999, abs(2. * delta.y / (size.y * exposure)));
    float capY = max(0., (v - 1. + cap) / cap);
    float stadium = sqrt(max(0.00001, 1. - capY * capY));
    float oval = pow(1. - pow(v, 2.2), 1. / 2.2);
    float taper = size.y > size.x ? min(1., oval / stadium) : 1.;
    vec2 q = vec2((delta.x - 0.04 * (1. - cap) * delta.y) / max(taper, 0.01),
                  delta.y / exposure);
    float near2 = 1.e8;
    vec2 nearestDelta = vec2(0.);
    bool inside = false;
    vec2 a = eyeOutline[EYE_OUTLINE_POINTS * (i + 1) - 1] * vec2(1., exposure);
    q.y *= exposure;
    for (int j = 0; j < EYE_OUTLINE_POINTS; j++) {
      vec2 b = eyeOutline[EYE_OUTLINE_POINTS * i + j] * vec2(1., exposure);
      vec2 edge = b - a;
      vec2 d = q - a;
      vec2 nearest = d - edge * clamp(dot(d, edge) / max(dot(edge, edge), 0.00001), 0., 1.);
      float squared = dot(nearest, nearest);
      if (squared < near2) {
        near2 = squared;
        nearestDelta = nearest;
      }
      if ((a.y > q.y) != (b.y > q.y)) {
        if (q.x < a.x + (b.x - a.x) * (q.y - a.y) / (b.y - a.y)) inside = !inside;
      }
      a = b;
    }
    float distance = (inside ? -1. : 1.) * sqrt(near2);
    if (distance >= 3.6) continue;
    local.xy = 2. * delta / max(size * vec2(1., exposure), vec2(0.01));
    outward = (inside ? -1. : 1.) * nearestDelta / max(sqrt(near2), .001);
    local.z = smoothstep(.35, 1.5, size.y * exposure / size.x);
#endif
    return distance;
  }
  return FAR;
}


float socketDistance(vec3 p, vec3 normal, out vec3 local) {
  vec2 outward;
  return socketDistance(p, normal, local, outward);
}
