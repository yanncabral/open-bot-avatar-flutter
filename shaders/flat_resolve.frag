#include <flutter/runtime_effect.glsl>

uniform vec2 tileSize;
uniform vec2 drawOrigin;
uniform float pixelsPerUnit;
uniform sampler2D samples;
out vec4 result;

void main() {
  vec2 sampleCenter = floor((FlutterFragCoord().xy - drawOrigin) * pixelsPerUnit) + .5;
  vec2 uv = sampleCenter / (tileSize * 2.);
  result = .25 * (
    texture(samples, uv) +
    texture(samples, uv + vec2(.5, 0.)) +
    texture(samples, uv + vec2(0., .5)) +
    texture(samples, uv + vec2(.5, .5))
  );
}
