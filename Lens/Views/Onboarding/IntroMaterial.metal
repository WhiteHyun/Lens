#include <metal_stdlib>
using namespace metal;

static float introHash(float2 p) {
    return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453);
}

static float introNoise(float2 p) {
    float2 cell = floor(p);
    float2 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(introHash(cell), introHash(cell + float2(1, 0)), f.x),
               mix(introHash(cell + float2(0, 1)), introHash(cell + 1), f.x), f.y);
}

static float introField(float2 p, float phase) {
    float2 drift = float2(cos(phase), sin(phase));
    float2 warp = float2(introNoise(p * 1.6 + drift), introNoise(p * 1.6 - drift + 9.3));
    return introNoise(p * 2.5 + warp * 1.8 + drift * 0.55);
}

[[ stitchable ]] half4 lensWelcomeMaterial(
    float2 position, half4 color, float2 size, float time, float orb
) {
    float2 uv = (position - size * 0.5) / max(max(size.x, size.y), 1.0) + 0.5;
    float phase = time * 6.28318530718 / (orb > 0.5 ? 6.0 : 8.0);
    float2 p = uv * float2(1.35, 1.1);
    float f = introField(p, phase);
    float g = introField(p + float2(2.9, 4.1), -phase);
    float3 base = float3(0.08, 0.22, 0.95);
    float3 violet = float3(0.20, 0.055, 0.81);
    float3 cyan = float3(0.08, 0.55, 0.98);
    float3 lilac = float3(0.42, 0.38, 0.96);
    float3 rgb = mix(base, violet, smoothstep(0.43, 0.49, f));
    rgb = mix(rgb, cyan, smoothstep(0.49, 0.55, g) * (1.0 - uv.y * 0.6) * 0.92);
    float lower = introField(p + 7.4, phase + 1.2);
    rgb = mix(rgb, lilac, smoothstep(0.49, 0.56, lower) * smoothstep(0.35, 1.0, uv.y) * 0.65);
    if (orb > 0.5) {
        float dx = introField(p + float2(0.018, 0), phase) - f;
        float dy = introField(p + float2(0, 0.018), phase) - f;
        float3 normal = normalize(float3(-dx * 28, -dy * 28, 1));
        float light = max(0.0, dot(normal, normalize(float3(-0.5, -0.6, 1))));
        float highlight = pow(light, 35.0) * smoothstep(0.42, 0.67, g);
        rgb = mix(rgb * (0.72 + 0.28 * light), float3(0.72, 0.97, 1), highlight * 0.92);
        float localTime = fmod(time, 6.0);
        float emergence = smoothstep(0.9, 1.3, localTime)
            * (1.0 - smoothstep(5.65, 6.0, localTime));
        float2 center = float2(0.46 + 0.018 * sin(phase), 0.44 + 0.02 * cos(phase));
        float reflectionWidth = 1.0 + 0.22 * clamp(localTime - 1.3, 0.0, 2.7);
        float2 specularA = (uv - center) * float2(19, 27) / reflectionWidth;
        float2 specularB = (uv - center - float2(0.018, 0.083)) * float2(25, 25) / reflectionWidth;
        float glints = min(1.0, 1.5 * exp(-dot(specularA, specularA))
            + 1.25 * exp(-dot(specularB, specularB)));
        rgb = mix(rgb, float3(0.72, 0.94, 1.0), glints);
        rgb = mix(float3(10.0, 77.0, 253.0) / 255.0, rgb, emergence);
    }
    return half4(half3(clamp(rgb, 0.0, 1.0)) * color.a, color.a);
}

[[ stitchable ]] half4 lensWelcomeGrain(float2 position, half4 color, float time) {
    float grain = introHash(floor(position * 1.4) + floor(time * 12.0));
    half alpha = half(0.075) * color.a;
    return half4(half3(grain) * alpha, alpha);
}
