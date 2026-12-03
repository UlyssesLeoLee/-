import '../lib/game/acoustics.dart';
import '../lib/game/geometry.dart';
import '../lib/game/world.dart';

void check(bool condition, String message) {
  if (!condition) throw StateError('FAILED: ' + message);
  print('PASS: ' + message);
}

void main() {
  const scene = AcousticScene([Obstacle('stone', 5, 3, 5.6, 8)]);
  final blocked = scene.scan(
    listener: const V2(3, 6), heading: 0,
    targets: const [
      AcousticTarget('e1', '敌方英雄', 'enemy', V2(7, 6)),
    ],
  );
  check(blocked.any((e) => e.kind == 'wall'), 'wall produces reflection');
  check(!blocked.any((e) => e.id == 'e1'), 'no hidden-unit leakage');
  final clear = scene.scan(
    listener: const V2(3, 9), heading: 0,
    targets: const [
      AcousticTarget('e1', '敌方英雄', 'enemy', V2(7, 9)),
    ],
  );
  check(clear.any((e) => e.id == 'e1'), 'flanking reveals target');

  final world = GameWorld();
  check(world.wave == 1, 'wave initialized');
  world.player.pos = const V2(8, 5);
  world.heading = 0;
  check(world.move(1, 0)?.cue == 'blocked', 'wall blocks movement');
  world.player.pos = const V2(12, 9);
  world.rival.pos = const V2(14, 9);
  check(world.cast(1).succeeded, 'sonic arrow hits');
  check(!world.cast(1).succeeded, 'cooldown blocks re-cast');
  for (var i = 0; i < 42; i++) { world.tick(.1); }
  check(world.cast(1).succeeded, 'cooldown expires');

  final fresh = GameWorld();
  final core = fresh.redCore;
  check(core.hp == core.maxHp, 'enemy core initially full');
  fresh.player.pos = const V2(18.1, 6);
  check(!fresh.attack().succeeded, 'core initially protected');
  for (final actor in fresh.actors) {
    if (actor.role == Role.tower && actor.side == Side.red) actor.hp = 0;
  }
  fresh.actors.removeWhere(
      (a) => a.side == Side.red && a.role == Role.creep);
  fresh.rival.hp = 0;
  core.hp = 10;
  check(fresh.cast(1).succeeded && fresh.won,
      'core destruction triggers victory');
  print('ALL deterministic rule verifications passed');
}
