import 'dart:math' as math;
import 'dart:ui';

/// Scales only captured Android mouse movement, before Flutter and canvas scaling.
class CapturedPointerMotion {
  double speed = 1;
  bool accelerate = false;
  double gain = 1;
  double velocity = 0;
  int? _lastTime;
  int? _device;

  void reset() {
    _lastTime = null;
    velocity = 0;
    gain = speed;
  }

  Offset apply(Offset raw, int timeMs, int deviceId) {
    final dt = timeMs - (_lastTime ?? timeMs);
    if (_device != deviceId || dt > 120 || dt < 0) reset();
    if (_lastTime != null && dt > 0) {
      // Smooth over 30 ms independently of the Android event delivery rate.
      final rate = raw.distance * 1000 / dt;
      velocity += (rate - velocity) * (1 - math.exp(-dt / 30));
    }
    _device = deviceId;
    _lastTime = timeMs;
    // Keep precision at low speeds. Smoothly reach twice the base gain.
    final t = ((velocity - 120) / 880).clamp(0.0, 1.0);
    gain = speed * (accelerate ? 1 + t * t * (3 - 2 * t) : 1);
    return raw * gain;
  }
}
