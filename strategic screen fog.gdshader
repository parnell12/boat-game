shader_type canvas_item;

uniform float fog_density : hint_range(0.0, 1.0) = 0.6;
uniform float fog_speed = 0.05;
uniform vec2 fog_direction = vec2(1.0, 0.0);
uniform sampler2D noise_texture;
varying float time;

void fragment() {
	time +=1.0;
	vec2 uv = UV;
	// Scroll the noise texture
	uv += fog_direction * time * fog_speed;

	// Sample noise and apply density
	float noise = texture(noise_texture, uv).r;
	float alpha = noise * fog_density;

	COLOR = vec4(0.6, 0.6, 0.6, alpha); // Fog color with dynamic alpha
}