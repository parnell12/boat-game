shader_type canvas_item;

uniform float u_radius = 256.0;
uniform float u_alpha = 1.0;

void fragment() {
    // Convert UV (0..1) to -1..1 space
    vec2 uv = (UV - vec2(0.5)) * 2.0;
    float dist = length(uv);

    // dist = 0 at center, 1 at edge of sprite
    // Soft falloff: 1.0 at center → 0.0 at edge
    float reveal = smoothstep(1.0, 0.0, dist);

    // Fade over time
    reveal *= u_alpha;

    COLOR = vec4(vec3(reveal), reveal);
}