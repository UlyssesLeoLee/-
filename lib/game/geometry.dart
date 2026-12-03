import 'dart:math' as math;

class V2 {
  const V2(this.x, this.y);
  final double x, y;
  V2 operator +(V2 b) => V2(x + b.x, y + b.y);
  V2 operator -(V2 b) => V2(x - b.x, y - b.y);
  V2 operator *(double a) => V2(x * a, y * a);
  double get length => math.sqrt(x * x + y * y);
  double distanceTo(V2 b) => (this - b).length;
  V2 normalized() => length < 1e-9 ? const V2(0, 0) : this * (1 / length);
}

class Obstacle {
  const Obstacle(this.id, this.minX, this.minY, this.maxX, this.maxY,
      {this.material = 'stone'});
  final String id, material;
  final double minX, minY, maxX, maxY;
  bool overlaps(V2 p, [double radius = 0]) =>
      p.x + radius >= minX && p.x - radius <= maxX &&
      p.y + radius >= minY && p.y - radius <= maxY;

  // Slab raycast, returns distance from source along normalized direction.
  double? rayDistance(V2 start, V2 direction, double maximum) {
    double near = 0, far = maximum;
    for (final axis in [0, 1]) {
      final origin = axis == 0 ? start.x : start.y;
      final d = axis == 0 ? direction.x : direction.y;
      final low = axis == 0 ? minX : minY;
      final high = axis == 0 ? maxX : maxY;
      if (d.abs() < 1e-10) {
        if (origin < low || origin > high) return null;
      } else {
        var t0 = (low - origin) / d;
        var t1 = (high - origin) / d;
        if (t0 > t1) {
          final temp = t0; t0 = t1; t1 = temp;
        }
        near = math.max(near, t0);
        far = math.min(far, t1);
        if (near > far) return null;
      }
    }
    return near <= maximum && far >= 0 ? near : null;
  }
}

double wrapAngle(double a) {
  while (a <= -math.pi) { a += 2 * math.pi; }
  while (a > math.pi) { a -= 2 * math.pi; }
  return a;
}

String directionName(double relativeAngle) {
  if (relativeAngle < -math.pi / 6) return '左前方';
  if (relativeAngle > math.pi / 6) return '右前方';
  return '正前方';
}
