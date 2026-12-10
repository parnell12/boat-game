shader_type canvas_item;

uniform float fill_amount : hint_range(0.0, 1.0) = 1.0;

uniform vec4 col_full  : source_color = vec4(0.0, 1.0, 0.0, 1.0); // green
uniform vec4 col_mid   : source_color = vec4(1.0, 1.0, 0.0, 1.0); // yellow
uniform vec4 col_low   : source_color = vec4(1.0, 0.0, 0.0, 1.0); // red

void fragment() {
    vec4 tex = texture(TEXTURE, UV);

    // Choose colour band
    vec4 tint;

    if (fill_amount > 0.5) {
        // Green → Yellow
        float t = (fill_amount - 0.5) / 0.5;
        tint = mix(col_mid, col_full, t);
    }
    else if (fill_amount > 0.25) {
        // Yellow → Red
        float t = (fill_amount - 0.25) / 0.25;
        tint = mix(col_low, col_mid, t);
    }
    else {
        // Below 25%: solid red
        tint = col_low;
    }

    // Fill mask (your original logic)
    if (UV.y < 1.0 - fill_amount) {
        COLOR = vec4(tex.rgb, tex.a * 0.1);
    } else {
        COLOR = tex * tint;
    }
}
