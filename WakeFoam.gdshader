shader_type canvas_item;

uniform sampler2D foam_tex : hint_default_transparent;
uniform sampler2D noise_tex;
uniform float noise_scale : hint_range(0.1, 16.0) = 2.0;
uniform float noise_strength : hint_range(0.0, 32.0) = 6.0;
uniform float noise_speed : hint_range(0.0, 4.0) = 0.6;
uniform float uv_scroll_speed : hint_range(-4.0, 4.0) = -0.6;
uniform float brightness : hint_range(0.0, 2.0) = 1.0;

void fragment() {
    // base UV from mesh
    vec2 base_uv = UV;

    // scroll along V to simulate foam moving away from ship
    base_uv.y += TIME * uv_scroll_speed;

    // sample low-frequency noise to displace UVs
    vec2 noise_uv = base_uv * noise_scale;
    // sample noise texture (use red channel for greyscale)
    float n = texture(noise_tex, noise_uv + vec2(TIME * noise_speed, TIME * noise_speed * 0.3)).r;
    // convert to signed [-0.5,0.5]
    float n_signed = n - 0.5;

    // distort along perpendicular to trail's local V direction by offsetting U
    // approximate by offsetting U by noise value times strength
    base_uv.x += n_signed * (noise_strength / 100.0);

    // sample foam texture
    vec4 foam = texture(foam_tex, base_uv);

    // vertex alpha (modulate comes from vertex COLOR.a)
    float va = COLOR.a;
    // final alpha is foam alpha multiplied by vertex alpha
    float final_alpha = foam.a * va;

    // subtle animated brightness flicker driven by noise
    float flick = 0.9 + 0.15 * sin(TIME * 2.0 + n * 10.0);

    // final color: foam.rgb * brightness * flick, modulated by vertex color RGB too
    vec3 vc_rgb = COLOR.rgb;
    vec3 out_rgb = foam.rgb * vc_rgb * brightness * flick;

    COLOR = vec4(out_rgb, final_alpha);
}