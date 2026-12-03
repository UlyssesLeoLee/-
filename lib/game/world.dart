import 'dart:math' as math;
import 'acoustics.dart';
import 'geometry.dart';

enum Side { blue, red, neutral }
enum Role { hero, creep, tower, core }

class Actor {
  Actor(this.id, this.role, this.side, this.pos, this.maxHp, this.damage,
      this.range, this.interval,
      {this.lane = 0, this.label = ''}) : hp = maxHp;
  final String id, label;
  final Role role;
  final Side side;
  V2 pos;
  final double maxHp, damage, range, interval;
  final int lane;
  double hp, cooldown = 0;
  bool get alive => hp > 0;
}

class GameEvent {
  const GameEvent(this.cue, this.message, {this.priority = 2});
  final String cue, message;
  final int priority;
}

class CastResult {
  const CastResult(this.succeeded, this.reason, this.events);
  final bool succeeded;
  final String reason;
  final List<GameEvent> events;
}

class GameWorld {
  GameWorld() {
    actors.addAll([
      Actor('player', Role.hero, Side.blue, const V2(3, 9), 180, 14,
          2.8, 0.8, label: '弦猎者'),
      Actor('rival', Role.hero, Side.red, const V2(12.8, 4),
          145, 10, 2.6, 1.5, label: '敌方猎手'),
      for (var lane = 0; lane < 2; lane++) ...[
        Actor('blue_tower_$lane', Role.tower, Side.blue,
            V2(4.3, lane == 0 ? 3 : 9),
            185, 17, 3.5, 1.5, lane: lane, label: '我方防御塔'),
        Actor('red_tower_$lane', Role.tower, Side.red,
            V2(15.7, lane == 0 ? 3 : 9),
            185, 17, 3.5, 1.5, lane: lane, label: '敌方防御塔'),
      ],
      Actor('blue_core', Role.core, Side.blue, const V2(1, 6),
          320, 0, 0, 10, label: '我方基地核心'),
      Actor('red_core', Role.core, Side.red, const V2(19, 6),
          320, 0, 0, 10, label: '敌方基地核心'),
    ]);
    spawnWave();
  }
  static const width = 20.0, height = 12.0;
  static const altar = V2(10, 6);
  static const walls = <Obstacle>[
    Obstacle('ridge', 8.4, 4.0, 9.1, 7.6),
    Obstacle('north-rock', 11.2, 1.7, 12.3, 2.4),
  ];
  final List<Actor> actors = [];
  final List<GameEvent> pending = [];
  final AcousticScene acoustic = const AcousticScene(walls);
  double time = 0, heading = 0, waveClock = 0, altarCharge = 0,
      buffUntil = 0, respawnAt = -1;
  int wave = 0, gold = 0, experience = 0, level = 1, kills = 0;
  double attackBonus = 0;
  bool finished = false, won = false;
  final Map<int, double> cooldowns = {1: 0, 2: 0, 3: 0};
  Actor get player => actors.first;
  Actor get rival => actors[1];
  Actor get blueCore => actors.firstWhere((e) => e.id == 'blue_core');
  Actor get redCore => actors.firstWhere((e) => e.id == 'red_core');
  bool get playerAlive => player.alive;
  bool get altarOwned => buffUntil > time;
  List<Actor> get living => actors.where((a) => a.alive).toList();
  bool canMove(V2 point) =>
      point.x >= .35 && point.x <= width - .35 &&
      point.y >= .35 && point.y <= height - .35 &&
      !walls.any((wall) => wall.overlaps(point, .32));

  GameEvent? move(int longitudinal, int lateral) {
    if (!playerAlive || finished) return null;
    final angle = heading + (lateral == 0 ? 0 : math.pi / 2);
    final sign = lateral == 0 ? longitudinal : lateral;
    final next = player.pos + V2(math.cos(angle), math.sin(angle)) * (.65 * sign);
    if (!canMove(next)) {
      return const GameEvent('blocked', '前方有障碍或地图边界', priority: 1);
    }
    player.pos = next;
    return null;
  }

  void rotate(int direction) {
    if (finished) return;
    heading = wrapAngle(heading + direction * math.pi / 6);
  }

  List<EchoReturn> scan() {
    final visible = living.where((a) => a.id != player.id).map(
      (a) => AcousticTarget(a.id, a.label,
        a.role == Role.creep ? 'creep' :
        a.role == Role.hero ? (a.side == Side.red ? 'enemy' : 'ally') :
        a.role == Role.tower ? 'tower' : 'core', a.pos),
    ).toList()..add(const AcousticTarget('altar', '中央祭坛', 'altar', altar));
    return acoustic.scan(listener: player.pos, heading: heading,
        targets: visible, range: 9);
  }

  void spawnWave() {
    wave++;
    for (var lane = 0; lane < 2; lane++) {
      for (var n = 0; n < 2; n++) {
        final y = lane == 0 ? 3.0 : 9.0;
        actors.add(Actor('b_${wave}_${lane}_$n', Role.creep, Side.blue,
            V2(2.4 - n * .45, y), 45, 7, 1.6, 1.35,
            lane: lane, label: '我方小兵'));
        actors.add(Actor('r_${wave}_${lane}_$n', Role.creep, Side.red,
            V2(17.6 + n * .45, y), 45, 7, 1.6, 1.35,
            lane: lane, label: '敌方小兵'));
      }
    }
    pending.add(const GameEvent('wave', '新一波兵线抵达双路'));
  }

  Actor? _nearestEnemy(Actor attacker, {
      double? maximum, Set<String> known = const {}, String? selectedId}) {
    final maxD = maximum ?? attacker.range;
    final candidates = living.where((a) {
      if (a.side == attacker.side || a.side == Side.neutral) return false;
      if (a.pos.distanceTo(attacker.pos) > maxD) return false;
      if (!acoustic.lineOfSight(attacker.pos, a.pos)) return false;
      // Offline player uses the same acoustic perception limit as the
      // Rust authority. AI actors remain autonomous and have normal senses.
      if (attacker.id == 'player') {
        if (selectedId != null && a.id != selectedId) return false;
        if ((a.role == Role.hero || a.role == Role.creep) &&
            a.pos.distanceTo(attacker.pos) > 1.1 &&
            !known.contains(a.id)) return false;
      }
      if (attacker.role == Role.creep &&
          a.role == Role.core && _enemyTowerAlive(attacker.side, attacker.lane)) {
        return false;
      }
      if (attacker.role == Role.hero &&
          a.role == Role.core && _enemyTowersRemain(attacker.side)) return false;
      if (attacker.role == Role.tower && a.role == Role.core) return false;
      return true;
    }).toList();
    if (candidates.isEmpty) return null;
    candidates.sort((a, b) {
      final aPriority = a.role == Role.creep ? 0 : a.role == Role.hero ? 1 : 2;
      final bPriority = b.role == Role.creep ? 0 : b.role == Role.hero ? 1 : 2;
      if (aPriority != bPriority) return aPriority.compareTo(bPriority);
      return attacker.pos.distanceTo(a.pos)
          .compareTo(attacker.pos.distanceTo(b.pos));
    });
    return candidates.first;
  }

  bool _enemyTowerAlive(Side side, int lane) => living.any((a) =>
      a.side != side && a.role == Role.tower && a.lane == lane);
  bool _enemyTowersRemain(Side side) => living.where((a) =>
      a.side != side && a.role == Role.tower).length >= 2;

  void _damage(Actor target, double amount, {bool byPlayer = false}) {
    if (!target.alive) return;
    target.hp = math.max(0, target.hp - amount);
    if (byPlayer) {
      pending.add(GameEvent('hit', target.label + '受到' +
          amount.round().toString() + '点伤害'));
    }
    if (!target.alive) {
      if (byPlayer) {
        kills++;
        gold += target.role == Role.hero ? 100 : target.role == Role.tower ? 80 : 14;
        experience += target.role == Role.hero ? 110 : 26;
        pending.add(GameEvent('kill', '击败' + target.label, priority: 1));
        if (experience >= level * 70 && level < 12) {
          experience -= level * 70;
          level++;
          player.hp = math.min(player.maxHp, player.hp + 18);
          pending.add(GameEvent('levelup', '升级到' + level.toString() + '级'));
        }
      }
      if (target.role == Role.tower) {
        pending.add(GameEvent('tower_down', target.side == Side.red ?
            '敌方防御塔被摧毁' : '我方防御塔被摧毁', priority: 1));
      }
      if (target.id == 'red_core') {
        finished = true; won = true;
        pending.add(const GameEvent('victory', '胜利！敌方基地已被摧毁', priority: 0));
      }
      if (target.id == 'blue_core') {
        finished = true;
        pending.add(const GameEvent('defeat', '失败，我方基地被摧毁', priority: 0));
      }
      if (target.id == 'player') {
        respawnAt = time + 7;
        pending.add(const GameEvent('death', '你已阵亡，七秒后复活', priority: 0));
      }
    }
  }

  CastResult attack({Set<String> known = const {}, String? targetId}) {
    if (!playerAlive || finished) {
      return const CastResult(false, '无法攻击', []);
    }
    if (player.cooldown > 0) {
      return const CastResult(false, '普通攻击尚未就绪', []);
    }
    final target = _nearestEnemy(player,known:known,selectedId:targetId);
    player.cooldown = player.interval; // A miss also has an action cost.
    if (target == null) {
      return const CastResult(false, '附近没有无遮挡目标', [
        GameEvent('miss', '攻击落空'),
      ]);
    }
    _damage(target, player.damage + attackBonus, byPlayer: true);
    return CastResult(true, '攻击命中' + target.label, [
      const GameEvent('attack', '发射普通攻击'),
    ]);
  }

  CastResult cast(int slot, {Set<String> known = const {}, String? targetId}) {
    if (!playerAlive || finished) return const CastResult(false, '无法释放技能', []);
    if ((cooldowns[slot] ?? 0) > 0) {
      return CastResult(false, '技能仍在冷却', [
        const GameEvent('cooldown', '技能未就绪'),
      ]);
    }
    if (slot == 1) {
      final target = _nearestEnemy(player, maximum: 5,
          known: known, selectedId: targetId);
      cooldowns[1] = 4; // Missed skills still consume cooldown.
      if (target == null) {
        return const CastResult(false, '音矢射出，但没有命中已发现的目标', [
          GameEvent('miss', '音矢攻击落空'),
        ]);
      }
      _damage(target, 34, byPlayer: true);
      return const CastResult(true, '穿透音矢已释放', [
        GameEvent('skill_arrow', '穿透音矢'),
      ]);
    }
    if (slot == 2) {
      cooldowns[2] = 10;
      player.hp = math.min(player.maxHp, player.hp + 35);
      return const CastResult(true, '谐振护盾回复35生命', [
        GameEvent('skill_shield', '谐振护盾'),
        GameEvent('heal', '回复生命'),
      ]);
    }
    if (slot == 3) {
      final targets = living.where((a) => a.side == Side.red &&
          a.pos.distanceTo(player.pos) <= 4.2 &&
          acoustic.lineOfSight(player.pos, a.pos) &&
          !(a.role == Role.core && _enemyTowersRemain(player.side))).toList();
      cooldowns[3] = 18;
      if (targets.isEmpty) return const CastResult(true,
        '回声风暴已经释放，附近没有可以命中的目标', [
        GameEvent('skill_storm', '风暴释放但未命中'),
      ]);
      for (final target in targets) { _damage(target, 43, byPlayer: true); }
      return const CastResult(true, '回声风暴命中目标', [
        GameEvent('skill_storm', '释放回声风暴', priority: 1),
      ]);
    }
    return const CastResult(false, '未知技能', []);
  }

  void tick(double dt) {
    if (finished || dt <= 0) return;
    final delta = dt.clamp(0.0, .2).toDouble();
    time += delta;
    for (final slot in cooldowns.keys.toList()) {
      cooldowns[slot] = math.max(0, cooldowns[slot]! - delta);
    }
    for (final actor in actors) {
      actor.cooldown = math.max(0, actor.cooldown - delta);
    }
    if (!playerAlive && respawnAt >= 0 && time >= respawnAt) {
      player.hp = player.maxHp;
      player.pos = const V2(2.5, 9);
      respawnAt = -1;
      pending.add(const GameEvent('respawn', '已经在基地复活', priority: 1));
    }
    waveClock += delta;
    if (waveClock >= 16) { waveClock -= 16; spawnWave(); }
    // AI movement uses fixed tick time; obstacles stop movement.
    for (final actor in living.toList()) {
      if (actor.role == Role.creep) {
        final target = _nearestEnemy(actor);
        if (target == null) {
          final dir = actor.side == Side.blue ? 1.0 : -1.0;
          final next = actor.pos + V2(dir * delta * .52, 0);
          if (canMove(next)) actor.pos = next;
        }
      } else if (actor.id == 'rival') {
        final target = _nearestEnemy(actor, maximum: 7);
        if (target != null && actor.pos.distanceTo(target.pos) > 2) {
          final next = actor.pos + (target.pos - actor.pos).normalized() * (delta * .52);
          if (canMove(next)) actor.pos = next;
        }
      }
      if (actor.id == 'player' || actor.role == Role.core ||
          actor.cooldown > 0) continue;
      final target = _nearestEnemy(actor);
      if (target == null) continue;
      actor.cooldown = actor.interval;
      _damage(target, actor.damage * (actor.side == Side.blue && altarOwned ? 1.25 : 1),
          byPlayer: false);
      if (target.id == 'player' && player.hp <= 42) {
        pending.add(const GameEvent('low_health', '危险，生命值偏低', priority: 0));
      }
    }
    // Capturing requires a living player, nearby, without a nearby rival.
    final contested = rival.alive && rival.pos.distanceTo(altar) < 2.6;
    if (playerAlive && player.pos.distanceTo(altar) < 1.7 && !contested) {
      altarCharge = math.min(1, altarCharge + delta / 5);
      if (altarCharge >= 1 && !altarOwned) {
        buffUntil = time + 40;
        pending.add(const GameEvent('altar_claim', '祭坛占领成功，兵线强化四十秒',
            priority: 1));
      }
    } else {
      altarCharge = math.max(0, altarCharge - delta * .08);
    }
    if (time >= buffUntil && buffUntil > 0) {
      buffUntil = 0;
      pending.add(const GameEvent('altar_lost', '祭坛强化已结束'));
    }
    actors.removeWhere((a) => a.role == Role.creep && !a.alive);
  }

  List<GameEvent> drainEvents() {
    final copy = List<GameEvent>.from(pending);
    pending.clear();
    return copy;
  }

  String get status {
    final north = actors.firstWhere((e) => e.id == 'red_tower_0');
    final south = actors.firstWhere((e) => e.id == 'red_tower_1');
    return '生命' + player.hp.round().toString() + '/' +
        player.maxHp.round().toString() +
        '，等级' + level.toString() +
        '，金币' + gold.toString() +
        '，敌方日线塔' + (north.alive ? '存活' : '已毁') +
        '，月线塔' + (south.alive ? '存活' : '已毁') +
        '，祭坛占领' + (altarCharge * 100).round().toString() + '%';
  }
}
