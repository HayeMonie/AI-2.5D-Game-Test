extends RefCounted
const NOISE_SIZE := 256
var _noise_tex: Texture2D
func _noise() -> Texture2D:
	if _noise_tex != null:
		return _noise_tex
	var img := Image.create(NOISE_SIZE, NOISE_SIZE, false, Image.FORMAT_RGBA8)
	var g_low := _lattice(8, 20241019)
	var g_mid := _lattice(16, 76543)
	var g_high := _lattice(32, 918273)
	for y in range(NOISE_SIZE):
		for x in range(NOISE_SIZE):
			var u := float(x) / float(NOISE_SIZE)
			var v := float(y) / float(NOISE_SIZE)
			img.set_pixel(x, y, Color(
				_value_noise(u, v, 8, g_low),
				_value_noise(u, v, 32, g_high),
				_value_noise(u, v, 16, g_mid),
				1.0))
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_noise_tex = tex
	return _noise_tex


func _lattice(freq: int, seed: int) -> PackedFloat32Array:
	var rnd := RandomNumberGenerator.new()
	rnd.seed = seed
	var g := PackedFloat32Array()
	g.resize(freq * freq)
	for i in range(g.size()):
		g[i] = rnd.randf()
	return g


## 可平铺的 value noise：格点随机值 + smoothstep 插值，坐标对 freq 取模所以左右上下无缝。
func _value_noise(u: float, v: float, freq: int, g: PackedFloat32Array) -> float:
	var x := u * float(freq)
	var z := v * float(freq)
	var xi := int(floor(x))
	var zi := int(floor(z))
	var fx := x - float(xi)
	var fz := z - float(zi)
	var sx := fx * fx * (3.0 - 2.0 * fx)
	var sz := fz * fz * (3.0 - 2.0 * fz)
	var x0 := posmod(xi, freq)
	var z0 := posmod(zi, freq)
	var x1 := posmod(xi + 1, freq)
	var z1 := posmod(zi + 1, freq)
	var a := g[x0 + z0 * freq]
	var b := g[x1 + z0 * freq]
	var c := g[x0 + z1 * freq]
	var d := g[x1 + z1 * freq]
	return lerpf(lerpf(a, b, sx), lerpf(c, d, sx), sz)
