#include <metal_stdlib>
using namespace metal;

struct Scene {
    float2 size;
    float2 shift;
    float time;
    uint mode;          // 0: native desktop, 1: native windows, 2: captured window interiors
    float4 dock;        // Pixel bounds, measured from the upper left
    float top;
    uint systemWallpaper;
};

// Large, soft contours: mist over distant water and overlapping tidal channels.
// Each layer travels at its own pace, including the color within the broadest areas.
float3 tide(float2 uv, float seconds, float wave) {
    float a = sin(seconds * (6.2831853 / 271.0));
    float b = sin(seconds * (6.2831853 / 347.0) + 1.9);
    float c = sin(seconds * (6.2831853 / 419.0) + 0.4);
    float x = uv.x, y = uv.y;
    float2 delta = uv - float2(0.80 + 0.10*a, 0.36 + 0.05*b);
    float glow = exp(-dot(delta*delta, float2(2.8,8.0)));
    float3 sky = mix(float3(0.39,0.55,0.69), float3(0.77,0.79,0.77), smoothstep(-0.15,0.64,y));
    sky = mix(sky, float3(0.87,0.72,0.63), glow * 0.76);
    float far = 0.39 + 0.09*cos(x*3.6 + 0.24*a) - 0.075*x + 0.018*b;
    float3 color = mix(sky, mix(float3(0.46,0.60,0.65), sky, 0.32), smoothstep(far-0.006,far+0.010,y));
    float ridge = 0.46 + 0.115*cos(x*3.1 - 0.48 + 0.23*b) - 0.04*x + 0.022*c;
    float3 lagoon = mix(float3(0.30,0.53,0.58), float3(0.60,0.72,0.70), smoothstep(ridge,ridge+0.26,y));
    color = mix(color, lagoon, smoothstep(ridge-0.003,ridge+0.006,y));
    float channel = 0.61 + 0.115*sin(x*3.3 + 0.48 + 0.27*c) - 0.16*x + 0.020*a;
    float3 water = mix(float3(0.21,0.47,0.53),float3(0.44,0.64,0.65),smoothstep(channel,channel+0.30,y));
    color = mix(color, water, smoothstep(channel-0.003,channel+0.006,y));
    float bank = 0.84 - 0.24*x + 0.082*sin(x*5.2 - 0.28 + 0.32*a) + 0.022*b;
    float sand = exp(-max(y-bank,0.0)*18.0);
    float3 near = mix(float3(0.22,0.39,0.48),float3(0.53,0.64,0.61),sand);
    color = mix(color, near, smoothstep(bank-0.004,bank+0.008,y));
    return color + (wave-0.5)*0.032;
}

vertex float4 fullscreen(uint vertexID [[vertex_id]]) {
    constexpr float2 corners[] = { {-1,-1}, {3,-1}, {-1,3} };
    return float4(corners[vertexID], 0, 1);
}

fragment float4 protect(float4 position [[position]], constant Scene &s [[buffer(0)]],
                        texture2d<float, access::read> windows [[texture(0)]]) {
    float2 point = position.xy;
    float2 uv = point / s.size;
    // Broad, low-contrast traveling waves leave the native macOS wallpaper visible.
    float field = 0.5 + 0.31 * sin(6.2831853 * (uv.x * 0.67 + uv.y * 0.54 + s.time / 173.0))
                      + 0.19 * sin(6.2831853 * (uv.y * 0.85 - uv.x * 0.32 - s.time / 257.0));
    float3 sky = mix(float3(0.12, 0.19, 0.27), float3(0.26, 0.42, 0.46), field);
    float wave = 0.5 + 0.5 * sin(6.2831853 * (uv.x * 0.41 - uv.y * 0.62 + s.time / 137.0));
    constexpr float veilAlpha = 0.045;
    float3 veil = float3(0.10 + 0.62 * wave);
    bool bar = point.y < s.top || (all(point >= s.dock.xy) && all(point < s.dock.zw));

    if (s.systemWallpaper == 0 && s.mode != 1) {
        if (s.mode == 0) return float4(tide(uv,s.time,wave),1);
        int2 source = int2(floor(point)) - int2(round(s.shift));
        float4 app = 0;
        if (all(source >= 0) && all(source < int2(s.size))) app = windows.read(uint2(source));
        float3 color = app.rgb;
        if (app.a < 1) color += (1.0-app.a)*tide(uv,s.time,wave);
        return float4(mix(color,veil,veilAlpha),1);
    }
    if (s.mode == 2) {
        // A single integer translation across opaque window interiors. Keep transparent
        // glass, shadows and the narrow strip along each outline composited by macOS.
        int2 source = int2(floor(point)) - int2(round(s.shift));
        float4 original = windows.read(uint2(point));
        if (all(source >= 0) && all(source < int2(s.size))) {
            float4 app = windows.read(uint2(source));
            if (original.a > 0.995 && app.a > 0.995) return float4(mix(app.rgb, veil, veilAlpha), 1);
        }
        if (original.a > 0.001 && !bar) return float4(veil * veilAlpha, veilAlpha);
    }
    if (bar) return float4(s.systemWallpaper == 0 ? tide(uv,s.time,wave) : mix(sky,veil,veilAlpha), 1);
    if (s.mode == 1) return float4(veil * veilAlpha, veilAlpha);
    // Premultiplied overlay. WindowServer supplies the actual wallpaper, including
    // any time-of-day changes and animation, without capturing it or reading a file.
    constexpr float tint = 0.19;
    return float4(mix(sky, veil, veilAlpha) * tint, tint);
}
