shader_type canvas_item;

uniform float u_alpha = 1.0;
uniform float u_day_factor = 1.0; // 1 = day, 0 = night
uniform vec4 u_team_color : hint_color;
uniform float u_radius;
uniform sampler2D u_noise;

void fragment() {
    vec2 uv = (UV - vec2(0.5)) * 2.0;
    float dist = length(uv);

    float fade = smoothstep(1.0, 0.8, dist);

    // Daytime shading
    vec4 day_col = vec4(0.2, 0.3, 0.5, 0.12 * u_alpha);
    float noise = texture(u_noise, UV * 2.0).r;
    day_col.a *= mix(0.8, 1.2, noise);

    // Night-time glow
    float glow = smoothstep(1.0, 0.0, dist);
    vec4 night_col = vec4(0.6, 0.7, 1.0, 0.35 * glow * u_alpha);

    // Blend based on day/night
    COLOR = mix(night_col, day_col, u_day_factor) * u_team_color;
}