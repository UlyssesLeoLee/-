import 'dart:math' as math;
import 'geometry.dart';

class AcousticTarget {
  const AcousticTarget(this.id, this.label, this.kind, this.position);
  final String id, label, kind;
  final V2 position;
}

class EchoReturn {
  const EchoReturn(this.id, this.label, this.kind, this.distance,
      this.angle, this.delayMs);
  final String id, label, kind;
  final double distance, angle;
  final int delayMs;
  String get direction => directionName(angle);
  String get speech => direction + label + '，' + distance.toStringAsFixed(1) + '米';
}

class AcousticScene {
  const AcousticScene(this.obstacles);
  final List<Obstacle> obstacles;

  double? firstWall(V2 start, V2 target) {
    final diff = target - start;
    final distance = diff.length;
    if (distance < 1e-7) return null;
    double? first;
    for (final wall in obstacles) {
      final d = wall.rayDistance(start, diff.normalized(), distance);
      if (d != null && (first == null || d < first)) first = d;
    }
    return first;
  }

  bool lineOfSight(V2 a, V2 b) {
    final d = a.distanceTo(b);
    final wall = firstWall(a, b);
    return wall == null || wall >= d - 0.02;
  }

  // Deterministic acoustic visibility; a wall always prevents a direct
  // echo from a unit behind it. This is not sound-wave penetration.
  List<EchoReturn> scan({
    required V2 listener,
    required double heading,
    required Iterable<AcousticTarget> targets,
    double range = 9.0,
    double fieldOfView = math.pi * 2 / 3,
  }) {
    final result = <EchoReturn>[];
    final wallById = <String, EchoReturn>{};
    for (var index = 0; index <= 40; index++) {
      final angle = heading - fieldOfView / 2 +
          fieldOfView * index / 40;
      final direction = V2(math.cos(angle), math.sin(angle));
      for (final wall in obstacles) {
        final distance = wall.rayDistance(listener, direction, range);
        if (distance == null || distance <= 0.02) continue;
        final relative = wrapAngle(angle - heading);
        final hit = EchoReturn(wall.id, '石墙', 'wall',
            distance, relative, (distance * 62).round());
        final older = wallById[wall.id];
        if (older == null || hit.distance < older.distance) {
          wallById[wall.id] = hit;
        }
      }
    }
    result.addAll(wallById.values);
    for (final target in targets) {
      final distance = listener.distanceTo(target.position);
      if (distance < 0.01 || distance > range) continue;
      final angle = math.atan2(target.position.y - listener.y,
          target.position.x - listener.x);
      final relative = wrapAngle(angle - heading);
      if (relative.abs() > fieldOfView / 2) continue;
      if (!lineOfSight(listener, target.position)) continue;
      result.add(EchoReturn(target.id, target.label, target.kind,
          distance, relative, (distance * 62).round()));
    }
    result.sort((a, b) => a.delayMs.compareTo(b.delayMs));
    return result;
  }
}
