#version 460 core
#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform vec2 uImageSize;
uniform vec3 uTL;
uniform vec3 uTR;
uniform vec3 uBR;
uniform vec3 uBL;
uniform float uHasImage;
uniform float uDarken;
uniform sampler2D uImage;

out vec4 fragColor;

float fadeX(float u) {
  if (u <= 0.3) return mix(0.1, 0.3, u / 0.3);
  if (u <= 0.55) return mix(0.3, 0.75, (u - 0.3) / 0.25);
  if (u <= 0.75) return mix(0.75, 1.0, (u - 0.55) / 0.2);
  return 1.0;
}

float fadeY(float t) {
  if (t <= 0.3) return mix(0.0, 0.45, t / 0.3);
  if (t <= 0.6) return mix(0.45, 1.0, (t - 0.3) / 0.3);
  return 1.0;
}

void main() {
  vec2 pos = FlutterFragCoord().xy;
  vec2 uv = pos / uSize;
  float u = clamp(uv.x, 0.0, 1.0);
  float v = clamp(uv.y, 0.0, 1.0);

  vec3 col = mix(mix(uTL, uTR, u), mix(uBL, uBR, u), v) * 0.62;

  if (uHasImage > 0.5) {
    float dstAspect = uSize.x / uSize.y;
    float srcAspect = uImageSize.x / max(uImageSize.y, 1.0);
    vec2 texUv = uv;
    if (srcAspect > dstAspect) {
      texUv.x = (uv.x - 0.5) * (dstAspect / srcAspect) + 0.5;
    } else if (srcAspect < dstAspect) {
      texUv.y = (uv.y - 0.5) * (srcAspect / dstAspect) + 0.5;
    }
    vec4 tex = texture(uImage, texUv);
    // Unpremultiply if needed; opaque JPEG/PNG artwork has tex.a == 1.0.
    float alpha = fadeX(u) * fadeY(1.0 - v);
    col = mix(col, tex.rgb, alpha);

    if (uDarken > 0.0) {
      float d = uDarken * (1.0 - clamp((pos.x - 1180.0) / 380.0, 0.0, 1.0));
      col *= (1.0 - d);
    }
  }

  float topA = (179.0 / 255.0) * (1.0 - clamp(pos.y / 220.0, 0.0, 1.0));
  col *= (1.0 - topA);

  float leftA = u < 0.45
      ? mix(115.0 / 255.0, 38.0 / 255.0, u / 0.45)
      : mix(38.0 / 255.0, 0.0, clamp((u - 0.45) / 0.25, 0.0, 1.0));
  col *= (1.0 - leftA);

  fragColor = vec4(col, 1.0);
}
