import 'package:flutter_test/flutter_test.dart';
import 'package:echo_front/game/geometry.dart';
import 'package:echo_front/game/acoustics.dart';
import 'package:echo_front/game/world.dart';

void main() {
  test('wall prevents direct enemy echoes', () {
    const scene = AcousticScene([
      Obstacle('rock', 5, 3, 5.7, 9),
    ]);
    final hits = scene.scan(
      listener: const V2(3, 6), heading: 0,
      targets: const [AcousticTarget('enemy', '敌人', 'enemy', V2(7, 6))],
    );
    expect(hits.any((h) => h.kind == 'wall'), true);
    expect(hits.any((h) => h.id == 'enemy'), false);
  });

  test('unit can be detected by flanking the obstruction', () {
    const scene = AcousticScene([
      Obstacle('rock', 5, 3, 5.7, 7),
    ]);
    final hits = scene.scan(
      listener: const V2(4, 9), heading: 0,
      targets: const [AcousticTarget('enemy', '敌人', 'enemy', V2(7, 9))],
    );
    expect(hits.any((h) => h.id == 'enemy'), true);
  });

  test('range and cone limit information', () {
    const scene = AcousticScene([]);
    final hits = scene.scan(
      listener: const V2(1, 1), heading: 0, range: 4,
      targets: const [
        AcousticTarget('behind', '背后', 'enemy', V2(0, 1)),
        AcousticTarget('far', '远处', 'enemy', V2(12, 1)),
      ],
    );
    expect(hits, isEmpty);
  });

  test('player cannot clip through walls', () {
    final world = GameWorld();
    world.player.pos = const V2(8, 5);
    world.heading = 0;
    final result = world.move(1, 0);
    expect(result?.cue, 'blocked');
    expect(world.player.pos.x, 8);
  });

  test('skill cooldown enforced and reduced by ticks', () {
    final world = GameWorld();
    world.player.pos = const V2(12, 9);
    world.rival.pos = const V2(14, 9);
    final first = world.cast(1,known:{world.rival.id});
    expect(first.succeeded, true);
    expect(world.cast(1,known:{world.rival.id}).succeeded, false);
    for (var i = 0; i < 50; i++) { world.tick(.1); }
    expect(world.cast(1,known:{world.rival.id}).succeeded, true);
  });

  test('wave and lanes spawn deterministically', () {
    final world = GameWorld();
    expect(world.wave, 1);
    for (var i = 0; i < 170; i++) { world.tick(.1); }
    expect(world.wave, 2);
  });

  test('core is protected while any enemy tower lives', () {
    final world = GameWorld();
    world.player.pos = const V2(18.1, 6);
    final hit = world.attack();
    expect(hit.succeeded, false);
    expect(world.redCore.hp, world.redCore.maxHp);
  });

  test('victory is triggered by destroying unprotected red core', () {
    final world = GameWorld();
    for (final actor in world.actors) {
      if (actor.role == Role.tower && actor.side == Side.red) actor.hp = 0;
    }
    world.actors.removeWhere((a) => a.side == Side.red && a.role == Role.creep);
    world.rival.hp = 0;
    world.player.pos = const V2(18.1, 6);
    world.redCore.hp = 10;
    final result = world.cast(1);
    expect(result.succeeded, true);
    expect(world.won, true);
    expect(world.finished, true);
  });

  test('player respawns after death rather than losing instantly', () {
    final world = GameWorld();
    world.player.hp = 0;
    world.respawnAt = world.time + 2;
    for (var i = 0; i < 25; i++) { world.tick(.1); }
    expect(world.player.hp, greaterThan(0));
  });
  test('offline attack and arrow cannot be used as free enemy radar',(){
    final world=GameWorld();
    // Isolate the enemy hero: at x=12 a public tower would legitimately be
    // within the 5m arrow range, so that fixture is not a radar test.
    world.player.pos=const V2(8,9);
    world.rival.pos=const V2(10,9);
    final hp=world.rival.hp;
    final noRadar=world.attack();
    expect(noRadar.succeeded,false);
    expect(world.rival.hp,hp);
    expect(world.attack().succeeded,false);
    final blindArrow=world.cast(1);
    expect(blindArrow.succeeded,false);
    expect(world.cast(1,known:{world.rival.id}).succeeded,false);
    for(var i=0;i<55;i++){world.tick(.1);}
    expect(world.attack(known:{world.rival.id}).succeeded,true);
    expect(world.rival.hp,lessThan(hp));
  });

  test('offline selected targets need matching acoustic disclosure',(){
    final world=GameWorld();
    world.player.pos=const V2(12,9);
    world.rival.pos=const V2(14,9);
    expect(world.attack(known:{},targetId:world.rival.id).succeeded,false);
    for(var i=0;i<9;i++){world.tick(.1);}
    expect(world.attack(known:{world.rival.id},targetId:world.rival.id).succeeded,true);
  });

}
