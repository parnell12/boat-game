shader_type canvas_item;

uniform sampler2D fade_radar;
uniform sampler2D fade_visual;
uniform float fog_strength = 0.85;
uniform float reveal_duration = 15.0;
uniform float cycleTime=0.25;

void fragment() {
    vec4 radar = texture(fade_radar, UV);
    vec4 visual = texture(fade_visual, UV);

    float radar_time = radar.r;
    float visual_time = visual.r;

    float radar_age = (cycleTime - radar_time)*4.0;
    float visual_age = (cycleTime - visual_time)*4.0;

    //radar_age = mod(normTime - radar_time + 1.0, 1.0) * 4.0;
    //visual_age = mod(normTime - visual_time + 1.0, 1.0) * 4.0;



    float radar_reveal =  radar.g>0.5? 1.0 : clamp(radar_age , 0.0, 1.0);
    float visual_reveal = visual.g>0.5? 1.0 : clamp(visual_age , 0.0, 1.0);

    radar_reveal = max(radar_reveal, 0.5);   // radar max 0.5
    visual_reveal = max(visual_reveal,0.0); // visual max 1.0

    float reveal = min(radar_reveal, visual_reveal);

    float fog = (reveal) * fog_strength;
    COLOR = vec4(0.0, 0.0, 0.0, fog);
}

//shader_type canvas_item;
//
//uniform sampler2D perm_mask;
//uniform sampler2D fade_mask;
//
//uniform float fog_strength = 0.85;
//uniform float reveal_duration = 15.0; // seconds
//
//void fragment() {
    //float perm = texture(perm_mask, UV).r;
//
    //// fade_mask stores the time the pixel was revealed (normalized 0..1)
    //vec4 fade = texture(fade_mask, UV);
	//float reveal_time_norm_radar = fade.g;
	//float reveal_time_norm_visual = fade.r;
//
    //// Convert normalized time back to seconds
    //float reveal_time_visual = reveal_time_norm_visual * reveal_duration;
	//float reveal_time_radar = reveal_time_norm_radar * reveal_duration;
    //// How long since this pixel was revealed?
    //float age = min(TIME - reveal_time_visual,(TIME-reveal_time_radar)+reveal_duration/2.0);
//
    //// If age < 0, pixel was never revealed
    //float temp = age < 0.0 ? 0.0 : clamp(age / reveal_duration, 0.0, 1.0);
//
    //// Combine permanent + temporary fog
    //float mask = temp;
//
    //float alpha = mask * fog_strength;
    //COLOR = vec4(0.0, 0.0, 0.0, alpha);
//}