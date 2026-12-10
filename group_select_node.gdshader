shader_type canvas_item;
render_mode unshaded, blend_add;

uniform vec4 glow_color : source_color = vec4(0.2, 1.0, 0.2, 1.0); // bright green
uniform float glow_radius_px : hint_range(0.0, 128.0) = 24.0;   // glow radius in pixels
uniform int samples : hint_range(4, 64) = 24;                   // radial samples
uniform float edge_softness : hint_range(0.0, 1.0) = 0.15;     // soften polygon edge

void fragment() {
    // base alpha from the polygon's texture (Polygon2D should use a white texture or a mask)
    float center_a = texture(TEXTURE, UV).a;

    // fill color (solid inside)
    vec4 fill = glow_color * center_a;

    // convert radius in pixels to UV space
    vec2 pixel_size = TEXTURE_PIXEL_SIZE; // 1 / texture_size
    float radius_uv = glow_radius_px * pixel_size.x;

    // radial sampling for glow
    float glow_acc = 0.0;
    float inv_samples = 1.0 / float(samples);
    for (int i = 0; i < samples; ++i) {
        float ang = float(i) * 6.28318530718 * inv_samples;
        vec2 dir = vec2(cos(ang), sin(ang));
        // sample along the radius (one sample per direction)
        vec2 sample_uv = UV + dir * radius_uv;
        float a = texture(TEXTURE, sample_uv).a;
        // accumulate how much outside the polygon contributes (1 - a)
        glow_acc += max(0.0, 1.0 - a);
    }
    glow_acc *= inv_samples;

    // soften the polygon edge so interior isn't harsh
    float soft = smoothstep(0.0, 1.0, center_a / max(center_a, edge_softness));

    // final color: interior fill plus outward glow scaled by glow_acc
    vec4 glow = glow_color * glow_acc * (1.0 - soft) * 1.5;
    COLOR = fill + glow;
}