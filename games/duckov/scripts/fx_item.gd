extends Node3D
class_name FxItem
## 一次性特效载体：按时间推进回调 tick(t, delta)，到时自动释放。

var _age := 0.0
var _life := 1.0
var _tick: Callable
var _done: Callable


func setup(life: float, tick: Callable, done: Callable = Callable()) -> FxItem:
	_life = maxf(life, 0.0001)
	_tick = tick
	_done = done
	return self


func _process(delta: float) -> void:
	_age += delta
	var t := clampf(_age / _life, 0.0, 1.0)
	if _tick.is_valid():
		_tick.call(t, delta)
	if _age >= _life:
		if _done.is_valid():
			_done.call()
		queue_free()
