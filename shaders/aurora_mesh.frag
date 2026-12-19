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
// _MeshPainter 每帧计算一次色点、位置和转角。颜色的第四个分量为彩度。
uniform vec4 uC0;
uniform vec4 uC1;
uniform vec4 uC2;
uniform vec4 uC3;
uniform vec4 uC4;
uniform vec4 uC5;
uniform vec4 uNodes01;
uniform vec4 uNodes23;
uniform vec4 uNodes45;
uniform vec2 uRotation;

out vec4 fragColor;

float luma(vec3 c) { return dot(c, vec3(0.2126, 0.7152, 0.0722)); }

float chroma(vec3 c) { return max(c.r, max(c.g, c.b)) - min(c.r, min(c.g, c.b)); }

float hash(vec2 p) {
  return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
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
  vec2 q = uRotation.x * p + uRotation.y * vec2(-p.y, p.x);

  // 两层扭曲：大尺度卷动 + 细一点的涟漪，色块边缘跟着流。
  float warp = 0.15 + 0.04 * uKick;
  q += warp * vec2(sin(q.y * 2.6 + t * 0.47), sin(q.x * 2.3 - t * 0.39 + 1.3));
  q += 0.06 * vec2(sin(q.y * 5.1 - t * 0.83 + 0.7), sin(q.x * 4.7 + t * 0.71 + 2.1));

  float w0 = weight(q, uNodes01.xy, 0.52);
  float w1 = weight(q, uNodes01.zw, 0.46);
  float w2 = weight(q, uNodes23.xy, 0.42);
  float w3 = weight(q, uNodes23.zw, 0.38 * (1.0 + 0.12 * uKick));
  float w4 = weight(q, uNodes45.xy, 0.36) * 0.8;
  float w5 = weight(q, uNodes45.zw, 0.40) * 0.8;
  float ws = w0 + w1 + w2 + w3 + w4 + w5;

  vec4 mixed = (uC0 * w0 + uC1 * w1 + uC2 * w2 + uC3 * w3 + uC4 * w4 + uC5 * w5) / ws;
  vec3 col = mixed.rgb;

  // 补回彩度：线性混合会让互补色交界变灰，按输入的加权彩度拉回。
  float want = mixed.a;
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
