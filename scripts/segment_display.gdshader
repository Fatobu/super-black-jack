shader_type spatial;
render_mode unshaded, fog_disabled;
// Красное сегментное табло. Число меньше нуля гасит все цифры.

uniform int digits = 2;
uniform vec3 color : source_color = vec3(1.0, 0.09, 0.05);
uniform float glow = 2.2;
instance uniform int value = -1;
instance uniform float power = 1.0;

const int MASKS[10] = {63, 6, 91, 79, 102, 109, 125, 7, 127, 111};
const vec2 HALF = vec2(0.27, 0.3); // половина ширины цифры и половина высоты сегмента

float segment(vec2 p, vec2 center, bool upright) {
	p = abs(p - center);
	if (upright) {
		p = p.yx;
	}
	float reach = upright ? HALF.y : HALF.x;
	return max(p.y - 0.055, p.x + p.y - reach + 0.015);
}

void fragment() {
	vec2 cell = vec2(UV.x * float(digits), UV.y);
	int place = digits - 1 - clamp(int(cell.x), 0, digits - 1);
	vec2 p = vec2(fract(cell.x) - 0.5, (0.5 - UV.y) * 1.7);
	p.x -= p.y * 0.08;

	int rest = max(value, 0);
	for (int i = 0; i < place; i++) {
		rest /= 10;
	}
	int mask = value >= 0 && (place == 0 || rest > 0) ? MASKS[rest % 10] : 0;

	float d[7];
	d[0] = segment(p, vec2(0.0, 2.0 * HALF.y), false);
	d[1] = segment(p, HALF, true);
	d[2] = segment(p, vec2(HALF.x, -HALF.y), true);
	d[3] = segment(p, vec2(0.0, -2.0 * HALF.y), false);
	d[4] = segment(p, -HALF, true);
	d[5] = segment(p, vec2(-HALF.x, HALF.y), true);
	d[6] = segment(p, vec2(0.0), false);

	float soft = max(fwidth(p.y), 0.001);
	float light = 0.0;
	for (int i = 0; i < 7; i++) {
		float lit = ((mask >> i) & 1) == 1 ? glow * power : 0.03;
		light = max(light, lit * (1.0 - smoothstep(-soft, soft, d[i])));
	}
	ALBEDO = color * light + vec3(0.003, 0.001, 0.001);
}
