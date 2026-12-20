shader_type canvas_item;

uniform vec2 camera_pos = vec2(0.0);
uniform float camera_zoom = 1.0;

uniform vec3 deep_color : source_color = vec3(0.16, 0.26, 0.36);
uniform vec3 shallow_color : source_color = vec3(0.28, 0.46, 0.56);
uniform vec3 crest_color : source_color = vec3(0.75, 0.80, 0.81);

uniform vec3 sun_tint : source_color = vec3(0.78, 0.88, 0.94);
uniform float saturation = 1.18; // 1.0 = neutral, >1.0 = richer, <1.0 = muted

uniform float wave_scale = 0.004;
uniform float flow_speed = 0.18;

uniform vec3 grid_color : source_color = vec3(0.82, 0.80, 0.72);
uniform float minor_grid_spacing = 100.0;
uniform float major_grid_spacing = 500.0;

// 0.0 = only minor visible, 1.0 = only major visible (or blend both)
uniform float minor_alpha = 0.08;
uniform float major_alpha = 0.12;
uniform float major_fade = 0.0; // 0.0..1.0 driven from GDScript
uniform float _grid_alpha_multiple = 1;

uniform float minor_thickness_px = 1.0;
uniform float major_thickness_px = 1.6;

uniform float spec_strength = 0.25;
uniform float fog_mix = 0.0;
uniform vec3 fog_color : source_color = vec3(0.36, 0.43, 0.48);

vec3 adjust_saturation(vec3 c, float sat) {
	float luma = dot(c, vec3(0.2126, 0.7152, 0.0722));
	return mix(vec3(luma), c, sat);
}

float grid_line_mask(vec2 world_p, float spacing, float thickness_px) {
	vec2 coord = world_p / spacing;
	// Use fwidth so lines stay crisp without shimmering at oblique/zoomed scales.
	vec2 deriv = max(fwidth(coord), vec2(1e-5));
	vec2 cell_dist = abs(fract(coord - 0.5) - 0.5) / deriv;
	float dist_px = min(cell_dist.x, cell_dist.y);
	return 1.0 - smoothstep(0.0, thickness_px, dist_px);
}

vec3 apply_tactical_grid(vec3 base_col, vec2 world_p) {
	float minor_mask = grid_line_mask(world_p, minor_grid_spacing, minor_thickness_px);
	float major_mask = grid_line_mask(world_p, major_grid_spacing, major_thickness_px);

	// Fade minor out as we zoom out into the next tier; keep major anchored.
	float eff_minor_alpha = minor_alpha * (1.0 - major_fade * 0.85);
	float eff_major_alpha = mix(major_alpha * 0.55, major_alpha, major_fade);

	// Avoid double-brightening intersections where major and minor overlap.
	float combined_alpha = max(minor_mask * eff_minor_alpha, major_mask * eff_major_alpha);
	return mix(base_col, grid_color, clamp(combined_alpha, 0.0, 1.0));
}

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);

	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));

	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float amp = 0.5;
	mat2 rot = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8));
	for (int i = 0; i < 4; i++) {
		v += amp * value_noise(p);
		p = rot * p * 2.03;
		amp *= 0.5;
	}
	return v;
}

void fragment() {
	// Convert screen pixel to approximate world position for camera-locked motion.
	vec2 screen_size = 1.0 / SCREEN_PIXEL_SIZE;
	vec2 centered = (FRAGCOORD.xy - screen_size * 0.5) / max(camera_zoom, 0.001);
	vec2 world_pos = camera_pos + centered;

	float t = TIME * flow_speed;
	vec2 p = world_pos * wave_scale;

	// Domain-warped swells for a semi-realistic top-down sea.
	float warp = fbm(p * 0.7 + vec2(t * 0.4, -t * 0.25));
	float n1 = fbm(p + vec2(warp * 1.4, t));
	float n2 = fbm(p * 2.2 - vec2(t * 0.6, warp * 0.9));
	float sea = clamp(n1 * 0.65 + n2 * 0.35, 0.0, 1.0);

	// Finite-difference pseudo-normal for subtle directional lighting.
	float eps = 0.03;
	float nx = fbm(p + vec2(eps, 0.0) + vec2(warp * 1.4, t)) - n1;
	float ny = fbm(p + vec2(0.0, eps) + vec2(warp * 1.4, t)) - n1;
	vec3 normal = normalize(vec3(-nx * 3.0, -ny * 3.0, 1.0));
	vec3 light_dir = normalize(vec3(-0.55, -0.65, 0.52));
	float spec = pow(max(dot(normal, light_dir), 0.0), 36.0) * spec_strength;

vec3 col = mix(deep_color, shallow_color, smoothstep(0.22, 0.78, sea));

// Foam: keep it restrained and slightly cool/ivory rather than pure white.
float foam = smoothstep(0.78, 0.93, n2 * 0.7 + warp * 0.3);
col = mix(col, crest_color, foam * 0.18);

// Apply tactical grid before final tint/saturation so lines stay crisp.
col = apply_tactical_grid(col, world_pos);

// Tinted highlight + optional atmospheric haze.
col += sun_tint * spec * 0.55;
col = mix(col, fog_color, clamp(fog_mix, 0.0, 1.0));

// Final saturation trim (clamp to avoid neon clipping).
col = clamp(adjust_saturation(col, saturation), 0.0, 1.0);
	
	COLOR = vec4(col, 1.0);
}