#version 460 core

// Octo mark: tentacle wave, metallic shimmer and glow over the extracted silver body layer.
#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 uSize;     // painted size, logical px
uniform float uTime;    // seconds
uniform float uWave;    // tentacle wave strength, 0..1
uniform float uSweep;   // shimmer band position across the diagonal, about -0.4..1.6
uniform float uGlow;    // extra brightness, 0..1
uniform sampler2D uImage;

out vec4 fragColor;

void main() {
  vec2 p = FlutterFragCoord().xy / uSize;

  // The head ring sits near the top centre; tentacles move more the further they are from it.
  vec2 head = vec2(0.5, 0.24);
  vec2 rel = p - head;
  float d = length(rel);
  float reach = smoothstep(0.16, 0.72, d) * uWave;

  // A wave that travels outward along each tentacle, sideways to it.
  float phase = d * 15.0 - uTime * 3.4;
  vec2 dir = rel / max(d, 1e-4);
  vec2 side = vec2(-dir.y, dir.x);
  vec2 offset = side * sin(phase) * 0.014 * reach + dir * cos(phase * 0.65) * 0.006 * reach;

  vec4 c = texture(uImage, p - offset);

  // Diagonal metallic shine, strongest where the mark is opaque.
  float band = (p.x * 0.8 + p.y * 0.6) - uSweep;
  float shine = exp(-band * band * 70.0);
  c.rgb += vec3(shine * 0.6 * c.a);
  c.rgb *= 1.0 + uGlow * 0.3;
  c.rgb = min(c.rgb, vec3(c.a));

  fragColor = c;
}
