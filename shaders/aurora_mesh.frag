#version 460 core

// 流光背景：四种封面色按深浅分层（深底、中调、亮调、光）。几团大色块沿各自轨迹游动，
// 整片场绕中心缓慢旋转，再叠两层随时间流动的坐标扭曲，色块交界像液体一样卷动。
// 混色后补回彩度，按柔和曲线压亮度（保留深浅层次，白字可读），最后上浅下深、四角略暗。
// uTime 约以秒计（播放时快 1.25 倍）：色块一圈约二十秒，扭曲约十秒，一眼能看出在流动又不晃眼。

#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 uSize;
uniform float uTime;
// 换句歌词时的轻胀，1 到 0 衰减。
uniform float uKick;
// 由深到亮：深底、中调、亮调、光。
uniform vec3 uC0;
uniform vec3 uC1;
uniform vec3 uC2;
uniform vec3 uC3;

out vec4 fragColor;

float luma(vec3 c) { return dot(c, vec3(0.2126, 0.7152, 0.0722)); }

float chroma(vec3 c) { return max(c.r, max(c.g, c.b)) - min(c.r, min(c.g, c.b)); }

float hash(vec2 p) {
  return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

vec2 rot(vec2 p, float a) {
  float s = sin(a), c = cos(a);
  return vec2(c * p.x - s * p.y, s * p.x + c * p.y);
}

// 色点沿李萨如轨迹游动，坐标以页面中心为原点、宽为 1。
vec2 node(float t, vec2 base, vec2 amp, vec2 freq, float seed) {
  return base + amp * vec2(sin(t * freq.x + seed), cos(t * freq.y + seed * 1.7));
}

// 距离的反比加权，r 越大色块越大、边缘越软。
float weight(vec2 q, vec2 n, float r) {
  vec2 d = (q - n) / r;
  float d2 = dot(d, d);
  return 1.0 / (d2 * sqrt(d2) + 0.03);
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  vec2 uv = frag / uSize;
  float h = uSize.y / uSize.x;
  vec2 p = vec2(uv.x - 0.5, (uv.y - 0.5) * h);
  float t = uTime;

  // 整片场绕中心慢转，来回摆动，不是匀速打转。
  vec2 q = rot(p, 0.35 * sin(t * 0.071) + t * 0.018);

  // 两层扭曲：大尺度卷动 + 细一点的涟漪，色块边缘跟着流。
  float warp = 0.15 + 0.04 * uKick;
  q += warp * vec2(sin(q.y * 2.6 + t * 0.47), sin(q.x * 2.3 - t * 0.39 + 1.3));
  q += 0.06 * vec2(sin(q.y * 5.1 - t * 0.83 + 0.7), sin(q.x * 4.7 + t * 0.71 + 2.1));

  float y = 0.5 * h;
  // 深底铺满下半页，中调在两侧，亮调和光在上半页游动，绕着封面。
  vec2 n0 = node(t, vec2(-0.20, 0.42 * y), vec2(0.30, 0.18 * y), vec2(0.21, 0.17), 0.0);
  vec2 n1 = node(t, vec2(0.28, 0.86 * y), vec2(0.26, 0.14 * y), vec2(0.17, 0.26), 2.1);
  vec2 n2 = node(t, vec2(0.30, -0.42 * y), vec2(0.34, 0.20 * y), vec2(0.24, 0.19), 4.2);
  vec2 n3 = node(t, vec2(-0.24, -0.70 * y), vec2(0.30, 0.18 * y), vec2(0.15, 0.23), 1.3);
  vec2 n4 = node(t, vec2(-0.10, -0.08 * y), vec2(0.40, 0.30 * y), vec2(0.19, 0.13), 5.6);
  vec2 n5 = node(t, vec2(0.10, 0.30 * y), vec2(0.34, 0.24 * y), vec2(0.27, 0.16), 3.4);

  float w0 = weight(q, n0, 0.52);
  float w1 = weight(q, n1, 0.46);
  float w2 = weight(q, n2, 0.42);
  float w3 = weight(q, n3, 0.38 * (1.0 + 0.12 * uKick));
  float w4 = weight(q, n4, 0.36) * 0.8;
  float w5 = weight(q, n5, 0.40) * 0.8;
  float ws = w0 + w1 + w2 + w3 + w4 + w5;

  // 两团过渡色：亮调与中调之间、深底与中调之间，层次不会断。
  vec3 c4 = mix(uC1, uC2, 0.5 + 0.5 * sin(t * 0.11));
  vec3 c5 = mix(uC0, uC1, 0.5 + 0.5 * cos(t * 0.09));
  vec3 col = (uC0 * w0 + uC1 * w1 + uC2 * w2 + uC3 * w3 + c4 * w4 + c5 * w5) / ws;

  // 补回彩度：线性混合会让互补色交界变灰，按输入的加权彩度拉回。
  float want = (chroma(uC0) * w0 + chroma(uC1) * w1 + chroma(uC2) * w2 +
                chroma(uC3) * w3 + chroma(c4) * w4 + chroma(c5) * w5) / ws;
  float l = luma(col);
  col = vec3(l) + (col - vec3(l)) * clamp(want / max(chroma(col), 0.001), 1.0, 1.3);
  col = clamp(col, 0.0, 1.0);

  // 柔和压亮度：保留深浅次序，亮处慢慢收住，白字始终可读。
  l = max(luma(col), 0.0001);
  float target = 0.03 + 0.46 * (1.0 - exp(-2.4 * l)) / (1.0 - exp(-2.4));
  col *= target / l;
  // 亮处略收饱和，像透过磨砂玻璃的光，不刺眼。
  l = luma(col);
  col = mix(vec3(l), col, mix(0.96, 0.84, smoothstep(0.18, 0.45, l)));

  // 上浅下深：底部控件和歌词有对比；四角略暗，视线落在中间。
  col *= mix(1.0, 0.62, smoothstep(0.45, 1.0, uv.y));
  vec2 v = uv - 0.5;
  col *= 1.0 - 0.35 * dot(v, v);
  col *= 1.0 + 0.06 * uKick;

  // 抖动消除大面积渐变的色带。
  col += (hash(frag) - 0.5) / 128.0;

  fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
}
