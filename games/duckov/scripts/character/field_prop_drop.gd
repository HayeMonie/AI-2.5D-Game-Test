extends RefCounted
## Cosmetic trajectory only. Snapshot the release in world coordinates so the
## outgoing prop no longer follows the weapon, character, or authored clip.
const DOWN_SPEED := 1.65
const GRAVITY := 11.5
const MAX_AIR := 0.45
var detached := false
var release := Transform3D.IDENTITY
var fall_seconds := 0.0
var in_air := false

func reset() -> void:
	detached = false
	in_air = false
	fall_seconds = 0.0

func sample(prop: Node3D, at_hand: Transform3D, p: float, duration: float, let_go: float, floor_y: float) -> void:
	var elapsed := (p - let_go) * duration
	if elapsed < 0.0:
		reset()
		prop.global_transform = at_hand
		prop.show()
		return
	if not detached:
		release = at_hand
		detached = true
	fall_seconds = maxf(elapsed, 0.0)
	var t := minf(fall_seconds, MAX_AIR)
	var xf := release
	var lateral := Vector3(release.basis.x.x, 0.0, release.basis.x.z).normalized()
	xf.origin += lateral * (0.18 * t)
	xf.origin.y -= DOWN_SPEED * t + 0.5 * GRAVITY * t * t
	xf.basis = Basis(release.basis.x.normalized(), -2.5 * t) * release.basis
	prop.global_transform = xf
	in_air = fall_seconds < MAX_AIR and xf.origin.y > floor_y + 0.055
	prop.visible = in_air
