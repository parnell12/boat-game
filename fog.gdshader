shader_type canvas_item;

const int MAX_HOLES = 20;

uniform vec2 holeCenters[MAX_HOLES];
uniform float holeRadii[MAX_HOLES];
uniform float holeEdge; // fade width
uniform int holeCount;
uniform float speed;
uniform vec4 base_color : source_color;
uniform float location_fade;

varying vec2 p;

void vertex() {
    p = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
}

void fragment() {
    // --- Multiple hole masking with smooth, non-linear edges ---
    float alpha_mask = 1.0;
    for (int i = 0; i < holeCount; i++) {
        float dist = length(p - holeCenters[i]);
        float t = smoothstep(holeRadii[i], holeRadii[i] + holeEdge, dist);

        // Non-linear remap: ease in/out curve
        // Try different exponents for different feels:
        //   <1.0 = softer start, >1.0 = sharper start
        t = pow(t, 1.8); // 1.8 gives a gentle fog-like roll-off

        alpha_mask *= t;
    }

    // --- Fog color calculation ---
    vec3 fog_color_1 = texture(TEXTURE, vec2(UV.x / 2.0 + TIME / (speed*300.0), UV.y / 4.0 - TIME / (speed*200.0))).rgb;
    vec3 fog_color_2 = texture(TEXTURE, vec2(UV.x / 2.0 + 0.5 + TIME / (speed*150.0), UV.y / 4.0 + 0.5 - TIME / (speed*300.0))).rgb;
    vec3 fog_color_3 = texture(TEXTURE, vec2(UV.x / 2.0 + 0.25 + TIME / (speed*205.0), UV.y / 4.0 + 0.25 - TIME / (speed*250.0))).rgb;

    vec3 fog_color = mix(fog_color_3, mix(fog_color_1, fog_color_2, 0.5), 0.7);

    // --- Apply fog + base color ---
    COLOR.rgb = fog_color * base_color.rgb * location_fade;

    // Combine alpha from fog and hole mask
    COLOR.a = base_color.a * fog_color.r * 1.5 * alpha_mask;
}