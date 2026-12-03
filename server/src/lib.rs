#![forbid(unsafe_code)]
#![allow(unused_crate_dependencies)]
//! Authoritative 3v3 match-core prototype.
//! Network gateways must never send undiscovered enemy coordinates to clients.
pub mod online;
use std::collections::BTreeMap;
use std::f64::consts::PI;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Position {
    pub x: f64,
    pub y: f64,
}
impl Position {
    fn distance(self, other: Self) -> f64 {
        (self.x - other.x).hypot(self.y - other.y)
    }
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Team {
    Blue,
    Red,
}
#[derive(Clone, Debug)]
pub struct Participant {
    pub id: u64,
    pub team: Team,
    pub pos: Position,
    pub facing: f64,
    pub health: i32,
    pub last_sequence: u64,
    pub last_move_tick: Option<u64>,
    pub last_attack_tick: Option<u64>,
    pub last_scan_tick: Option<u64>,
}
#[derive(Clone, Copy, Debug)]
pub struct Wall {
    pub x0: f64,
    pub y0: f64,
    pub x1: f64,
    pub y1: f64,
}
impl Wall {
    fn ray_hit(self, origin: Position, direction: Position, max: f64) -> Option<f64> {
        let mut near: f64 = 0.0;
        let mut far: f64 = max;
        for (o, d, low, high) in [
            (origin.x, direction.x, self.x0, self.x1),
            (origin.y, direction.y, self.y0, self.y1),
        ] {
            if d.abs() < 1e-9 {
                if o < low || o > high {
                    return None;
                }
            } else {
                let mut t0 = (low - o) / d;
                let mut t1 = (high - o) / d;
                if t0 > t1 {
                    std::mem::swap(&mut t0, &mut t1);
                }
                near = near.max(t0);
                far = far.min(t1);
                if near > far {
                    return None;
                }
            }
        }
        (near <= max && far >= 0.0).then_some(near)
    }
    fn blocks(self, a: Position, b: Position) -> bool {
        let d = a.distance(b);
        if d < 1e-9 {
            return false;
        }
        let direction = Position {
            x: (b.x - a.x) / d,
            y: (b.y - a.y) / d,
        };
        self.ray_hit(a, direction, d)
            .is_some_and(|hit| hit > 0.001 && hit < d - 0.02)
    }
    fn occupies(self, p: Position, radius: f64) -> bool {
        p.x + radius >= self.x0
            && p.x - radius <= self.x1
            && p.y + radius >= self.y0
            && p.y - radius <= self.y1
    }
}
#[derive(Debug, PartialEq, Eq)]
pub enum RuleError {
    RoomFull,
    Duplicate,
    UnknownPlayer,
    Replay,
    InvalidMovement,
    Collision,
    Cooldown,
    InvalidTarget,
}
pub enum Input {
    Move { dx: f64, dy: f64 },
    Rotate { delta: f64 },
    Scan,
    Attack { target: u64 },
}
#[derive(Clone, Debug, PartialEq)]
pub struct Echo {
    pub target: Option<u64>,
    pub kind: &'static str,
    pub distance: f64,
    pub relative_angle: f64,
    pub delay_ms: u32,
}
#[derive(Clone, Debug, PartialEq)]
pub enum Outcome {
    Moved,
    Turned,
    Echoes(Vec<Echo>),
    Damaged { target: u64, remaining_hp: i32 },
}
#[derive(Clone, Debug)]
pub struct VisiblePlayer {
    pub id: u64,
    pub team: Team,
    pub pos: Position,
    pub health: i32,
}
#[derive(Clone, Debug)]
pub struct Snapshot {
    pub tick: u64,
    pub self_player: VisiblePlayer,
    pub allies: Vec<VisiblePlayer>,
    pub detected_enemies: Vec<VisiblePlayer>,
}
pub struct Room {
    pub tick: u64,
    members: BTreeMap<u64, Participant>,
    visibility: BTreeMap<(u64, u64), (u64, VisiblePlayer)>,
    walls: Vec<Wall>,
}
impl Default for Room {
    fn default() -> Self {
        Self::new()
    }
}
impl Room {
    pub fn new() -> Self {
        Self {
            tick: 0,
            members: BTreeMap::new(),
            visibility: BTreeMap::new(),
            walls: vec![
                Wall { x0: 8.4, y0: 4.0, x1: 9.1, y1: 7.6 },
                Wall { x0: 11.2, y0: 1.7, x1: 12.3, y1: 2.4 },
            ],
        }
    }
    pub fn join(&mut self, id: u64, team: Team) -> Result<(), RuleError> {
        if self.members.contains_key(&id) {
            return Err(RuleError::Duplicate);
        }
        let slot = self.members.values().filter(|p| p.team == team).count();
        if slot >= 3 {
            return Err(RuleError::RoomFull);
        }
        let (x, y) = match team {
            Team::Blue => (2.0, 2.0 + slot as f64 * 4.0),
            Team::Red => (18.0, 2.0 + slot as f64 * 4.0),
        };
        self.members.insert(
            id,
            Participant {
                id, team, pos: Position { x, y }, facing: 0.0, health: 180,
                last_sequence: 0,
                last_move_tick: None, last_attack_tick: None, last_scan_tick: None,
            },
        );
        Ok(())
    }
    pub fn step(&mut self) {
        self.tick += 1;
        self.visibility.retain(|_, (expiry, _)| *expiry >= self.tick);
    }
    fn clear_path(&self, a: Position, b: Position) -> bool {
        !self.walls.iter().any(|wall| wall.blocks(a, b))
    }
    fn occupiable(&self, p: Position) -> bool {
        (0.35..=19.65).contains(&p.x)
            && (0.35..=11.65).contains(&p.y)
            && !self.walls.iter().any(|w| w.occupies(p, 0.32))
    }
    pub fn apply(&mut self, id: u64, seq: u64, input: Input)
        -> Result<Outcome, RuleError>
    {
        let current = self.members.get(&id)
            .ok_or(RuleError::UnknownPlayer)?.clone();
        if seq <= current.last_sequence {
            return Err(RuleError::Replay);
        }
        // Reject nonfinite input; server never trusts client-supplied positions or damage.
        let result = match input {
            Input::Move { dx, dy } => {
                if !dx.is_finite() || !dy.is_finite() || dx.hypot(dy) > 1.001 {
                    return Err(RuleError::InvalidMovement);
                }
                if current.last_move_tick.is_some_and(|tick| self.tick < tick + 2) {
                    return Err(RuleError::Cooldown);
                }
                let next = Position {
                    x: current.pos.x + dx * 0.65,
                    y: current.pos.y + dy * 0.65,
                };
                if !self.occupiable(next) {
                    return Err(RuleError::Collision);
                }
                let participant = self.members.get_mut(&id).expect("validated above");
                participant.pos = next;
                participant.last_move_tick = Some(self.tick);
                Outcome::Moved
            }
            Input::Rotate { delta } => {
                if !delta.is_finite() || delta.abs() > PI / 3.0 {
                    return Err(RuleError::InvalidMovement);
                }
                self.members.get_mut(&id).expect("validated above").facing =
                    (current.facing + delta + 2.0 * PI) % (2.0 * PI);
                Outcome::Turned
            }
            Input::Scan => {
                if current.last_scan_tick.is_some_and(|tick| self.tick < tick + 48) {
                    return Err(RuleError::Cooldown);
                }
                let echoes = self.scan_for(id)?;
                for hit in &echoes {
                    if let Some(target) = hit.target
                        && let Some(p) = self.members.get(&target)
                    {
                        self.visibility.insert(
                            (id, target),
                            (self.tick + 70, VisiblePlayer {
                                id: p.id, team: p.team, pos: p.pos, health: p.health,
                            }),
                        );
                    }
                }
                self.members.get_mut(&id).expect("validated above").last_scan_tick =
                    Some(self.tick);
                Outcome::Echoes(echoes)
            }
            Input::Attack { target } => {
                if current.last_attack_tick.is_some_and(|tick| self.tick < tick + 16) {
                    return Err(RuleError::Cooldown);
                }
                let enemy = self.members.get(&target).ok_or(RuleError::InvalidTarget)?;
                if enemy.team == current.team || enemy.health <= 0
                    || current.pos.distance(enemy.pos) > 2.8
                    || !self.clear_path(current.pos, enemy.pos)
                {
                    return Err(RuleError::InvalidTarget);
                }
                let p = self.members.get_mut(&target).expect("validated above");
                p.health = (p.health - 14).max(0);
                let remaining = p.health;
                self.members.get_mut(&id).expect("validated above").last_attack_tick =
                    Some(self.tick);
                Outcome::Damaged { target, remaining_hp: remaining }
            }
        };
        self.members.get_mut(&id).expect("validated above").last_sequence = seq;
        Ok(result)
    }
    fn scan_for(&self, viewer_id: u64) -> Result<Vec<Echo>, RuleError> {
        let viewer = self.members.get(&viewer_id).ok_or(RuleError::UnknownPlayer)?;
        let mut found = vec![];
        for index in 0..=40 {
            let angle = viewer.facing - PI / 3.0 + (2.0 * PI / 3.0) * index as f64 / 40.0;
            let ray = Position { x: angle.cos(), y: angle.sin() };
            let hit = self.walls.iter()
                .filter_map(|wall| wall.ray_hit(viewer.pos, ray, 9.0))
                .filter(|d| *d >= 0.02)
                .min_by(|a, b| a.total_cmp(b));
            if let Some(distance) = hit {
                found.push(Echo {
                    target: None, kind: "wall", distance,
                    relative_angle: wrap(angle - viewer.facing),
                    delay_ms: (distance * 62.0).round() as u32,
                });
            }
        }
        // Wall echoes are binned into nearby angular sectors, limiting audio overload.
        let mut walls = BTreeMap::<i32, Echo>::new();
        for e in found {
            let sector = (e.relative_angle * 3.0).round() as i32;
            let candidate = e.clone();
            walls.entry(sector).and_modify(|old| {
                if candidate.distance < old.distance { *old = candidate.clone(); }
            }).or_insert(e);
        }
        let mut output: Vec<Echo> = walls.into_values().collect();
        for target in self.members.values() {
            if target.id == viewer_id || target.health == 0 {
                continue;
            }
            let distance = viewer.pos.distance(target.pos);
            if distance > 9.0 || distance < 0.01 {
                continue;
            }
            let heading = (target.pos.y - viewer.pos.y)
                .atan2(target.pos.x - viewer.pos.x);
            let relative = wrap(heading - viewer.facing);
            if relative.abs() > PI / 3.0 || !self.clear_path(viewer.pos, target.pos) {
                continue;
            }
            output.push(Echo {
                target: Some(target.id),
                kind: if target.team == viewer.team { "ally" } else { "enemy" },
                distance, relative_angle: relative,
                delay_ms: (distance * 62.0).round() as u32,
            });
        }
        output.sort_by_key(|a| a.delay_ms);
        Ok(output)
    }
    pub fn snapshot(&self, id: u64) -> Result<Snapshot, RuleError> {
        let viewer = self.members.get(&id).ok_or(RuleError::UnknownPlayer)?;
        let convert = |p: &Participant| VisiblePlayer {
            id: p.id, team: p.team, pos: p.pos, health: p.health,
        };
        Ok(Snapshot {
            tick: self.tick,
            self_player: convert(viewer),
            allies: self.members.values()
                .filter(|p| p.id != id && p.team == viewer.team).map(convert).collect(),
            detected_enemies: self.visibility.iter()
                .filter(|((viewer_id, _), (expiry, _))|
                    *viewer_id == id && *expiry >= self.tick)
                .map(|(_, (_, last_seen))| last_seen.clone())
                .collect(),
        })
    }
}
fn wrap(mut angle: f64) -> f64 {
    while angle > PI { angle -= 2.0 * PI; }
    while angle <= -PI { angle += 2.0 * PI; }
    angle
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn slots_are_team_limited() {
        let mut room = Room::new();
        for i in 1..=3 { room.join(i, Team::Blue).unwrap(); }
        assert_eq!(room.join(4, Team::Blue), Err(RuleError::RoomFull));
        for i in 5..=7 { room.join(i, Team::Red).unwrap(); }
        assert_eq!(room.join(8, Team::Red), Err(RuleError::RoomFull));
    }
    #[test]
    fn enemy_is_hidden_until_valid_scan_and_expires() {
        let mut room = Room::new();
        room.join(1, Team::Blue).unwrap();
        room.join(2, Team::Red).unwrap();
        room.members.get_mut(&1).unwrap().pos = Position { x: 3., y: 6. };
        room.members.get_mut(&2).unwrap().pos = Position { x: 10., y: 6. };
        assert!(room.snapshot(1).unwrap().detected_enemies.is_empty());
        let result = room.apply(1, 1, Input::Scan).unwrap();
        let Outcome::Echoes(hits) = result else { panic!("expected echoes") };
        assert!(!hits.iter().any(|h| h.target == Some(2)));
        room.members.get_mut(&1).unwrap().pos = Position { x: 3., y: 9. };
        room.members.get_mut(&2).unwrap().pos = Position { x: 7., y: 9. };
        for _ in 0..48 { room.step(); }
        let Outcome::Echoes(hits) = room.apply(1, 2, Input::Scan).unwrap()
        else { panic!("expected echoes") };
        assert!(hits.iter().any(|h| h.target == Some(2)));
        assert_eq!(room.snapshot(1).unwrap().detected_enemies.len(), 1);
        room.members.get_mut(&2).unwrap().pos = Position { x: 9., y: 4. };
        let stale = room.snapshot(1).unwrap().detected_enemies;
        assert_eq!(stale[0].pos, Position { x: 7., y: 9. });
        for _ in 0..72 { room.step(); }
        assert!(room.snapshot(1).unwrap().detected_enemies.is_empty());
    }
    #[test]
    fn sequence_speed_collision_and_attack_are_authoritative() {
        let mut room = Room::new();
        room.join(1, Team::Blue).unwrap();
        room.join(2, Team::Red).unwrap();
        assert_eq!(room.apply(1, 1, Input::Move { dx: 2., dy: 0. }),
            Err(RuleError::InvalidMovement));
        assert_eq!(room.apply(1, 1, Input::Move { dx: 1., dy: 0. }),
            Ok(Outcome::Moved));
        assert_eq!(room.apply(1, 1, Input::Move { dx: 1., dy: 0. }),
            Err(RuleError::Replay));
        assert_eq!(room.apply(1, 2, Input::Move { dx: 1., dy: 0. }),
            Err(RuleError::Cooldown));
        room.members.get_mut(&1).unwrap().pos = Position { x: 3., y: 6. };
        room.members.get_mut(&2).unwrap().pos = Position { x: 7., y: 6. };
        assert_eq!(room.apply(1, 2, Input::Attack { target: 2 }),
            Err(RuleError::InvalidTarget));
    }
}
