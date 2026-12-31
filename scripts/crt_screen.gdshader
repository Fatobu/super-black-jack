shader_type spatial;
render_mode unshaded, fog_disabled;
// Стекло ЭЛТ: выпуклость, строки развёртки, тёмные скруглённые углы.

uniform sampler2D picture : source_color, filter_linear;
uniform float curvature = 0.035; // задаёт tv_screen.gd, там же пересчёт мыши
uniform float scan_lines = 288.0;
uniform float scan_strength : hint_range(0.0, 1.0) = 0.14;
uniform float vignette : hint_range(0.0, 1.0) = 0.25;
uniform float corner_radius = 0.07;
uniform float glow : hint_range(0.0, 1.0) = 1.0; // 0 — экран погас, задаёт tv_screen.gd

void fragment() {
	vec2 c = UV * 2.0 - 1.0;
	c *= 1.0 + curvature * c.yx * c.yx;
	vec2 uv = c * 0.5 + 0.5;
	vec3 color = texture(picture, uv).rgb;

	// Издалека строки мельче пикселя: гасим их, чтобы не рябило.
	float line = uv.y * scan_lines;
	float seen = 1.0 - smoothstep(0.35, 0.6, fwidth(line));
	color *= 1.0 - scan_strength * seen * (0.5 + 0.5 * cos(line * TAU));
	color *= 1.0 - vignette * smoothstep(0.5, 1.5, dot(c, c));
	color += vec3(0.0035, 0.005, 0.0045) * glow; // люминофор включённого экрана не бывает чёрным

	vec2 side = vec2(4.0 / 3.0, 1.0);
	vec2 q = abs(c) * side - side + corner_radius;
	float edge = length(max(q, 0.0)) - corner_radius;
	ALBEDO = color * (1.0 - smoothstep(-0.012, 0.0, edge));
}
