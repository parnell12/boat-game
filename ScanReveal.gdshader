shader_type canvas_item;

uniform float u_radius = 256.0;
uniform float u_alpha = 1.0;

void fragment() {
    vec2 uv = (UV - vec2(0.5)) * 2.0;
    float dist = length(uv);

    // Soft falloff: 1.0 at center → 0.0 at edge
    float reveal = smoothstep(1.0, 0.0, dist);

    reveal *= u_alpha;

    COLOR = vec4(vec3(reveal), reveal);
}