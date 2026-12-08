//! Authoritative, deterministic fixed-tick arena used by the WebSocket gateway.
//! No client receives unseen enemy coordinates. Guest rooms are development only.
use serde::Serialize;
use std::{collections::{BTreeMap, BTreeSet, VecDeque}, f64::consts::PI};

pub const TICKS_PER_SECOND: u64 = 20;
const MAP_W: f64 = 20.0;
const MAP_H: f64 = 12.0;
const WALLS: [Rect; 2] = [
    Rect { x0: 8.4, y0: 4.0, x1: 9.1, y1: 7.6 },
    Rect { x0: 11.2, y0: 1.7, x1: 12.3, y1: 2.4 },
];

#[derive(Clone, Copy, Debug, Serialize, PartialEq)]
pub struct Point { pub x: f64, pub y: f64 }
impl Point {
    fn distance(self, b: Self) -> f64 { (self.x-b.x).hypot(self.y-b.y) }
    fn toward(self, b: Self, length: f64) -> Self {
        let d = self.distance(b);
        if d <= 0.00001 { return self; }
        Self { x: self.x + (b.x-self.x) / d * length,
               y: self.y + (b.y-self.y) / d * length }
    }
}
#[derive(Clone, Copy)]
pub struct Rect { pub x0: f64, pub y0: f64, pub x1: f64, pub y1: f64 }
impl Rect {
    fn inside(self, p: Point, r: f64) -> bool {
        p.x+r >= self.x0 && p.x-r <= self.x1 &&
        p.y+r >= self.y0 && p.y-r <= self.y1
    }
    fn intersects(self, a: Point, b: Point) -> bool {
        let d = a.distance(b);
        if d < 0.00001 { return false; }
        let dx = (b.x-a.x)/d; let dy = (b.y-a.y)/d;
        let mut low: f64 = 0.0;
        let mut high: f64 = d;
        for (origin, direction, min, max) in
            [(a.x, dx, self.x0, self.x1), (a.y, dy, self.y0, self.y1)] {
            if direction.abs() < 0.000001 {
                if origin < min || origin > max { return false; }
            } else {
                let mut t0 = (min-origin)/direction;
                let mut t1 = (max-origin)/direction;
                if t0 > t1 { std::mem::swap(&mut t0, &mut t1); }
                low = low.max(t0);
                high = high.min(t1);
                if low > high { return false; }
            }
        }
        high >= 0.0 && low < d - 0.02
    }
}
fn los(a: Point, b: Point) -> bool { !WALLS.iter().any(|w| w.intersects(a,b)) }
fn free(p: Point) -> bool {
    p.x >= 0.35 && p.x <= MAP_W - 0.35 && p.y >= 0.35 &&
    p.y <= MAP_H-0.35 && !WALLS.iter().any(|w| w.inside(p, 0.32))
}
fn angle(mut a: f64) -> f64 {
    while a > PI { a -= 2.0*PI; }
    while a <= -PI { a += 2.0*PI; }
    a
}
fn side(i: usize) -> &'static str { if i == 0 { "blue" } else { "red" } }
fn spawn_position(team: usize, slot: usize) -> Point {
    Point { x: if team == 0 { 2.6 } else { 17.4 },
            y: [3.0,6.0,9.0][slot.min(2)] }
}
pub fn normalized_hero(hero: &str) -> &'static str {
    match hero { "guardian" => "guardian", "harmonia" => "harmonia", _ => "lyra" }
}
fn hero_stats(hero: &str) -> (i32,i32) {
    match hero { "guardian" => (245,12), "harmonia" => (175,9), _ => (180,14) }
}
#[derive(Clone, Debug, Serialize)]
pub struct Player {
    pub id: u64, pub name: String, pub team: String, pub hero: String,
    pub pos: Point, pub facing: f64, pub hp: i32, pub max_hp: i32,
    pub level: u32, pub gold: u32, pub kills: u32, pub deaths: u32,
    pub ready: bool, pub connected: bool, pub bot: bool, pub bonus: i32,
    pub armor_rank:u8, pub sonar_rank:u8,
    #[serde(skip)] pub secret: String, #[serde(skip)] pub seq: u64,
    #[serde(skip)] pub next_move: u64, #[serde(skip)] pub next_attack: u64,
    #[serde(skip)] pub next_scan: u64, #[serde(skip)] pub next_ping: u64,
    #[serde(skip)] pub skills: [u64;3],
    #[serde(skip)] pub revive_at: u64, #[serde(skip)] pub xp: u32,
    #[serde(skip)] pub slot: usize,
    #[serde(skip)] pub disconnected_at: Option<u64>,
}
impl Player {
    fn create(id: u64, name: String, team: usize, slot: usize,
              hero: &str, secret: String) -> Self {
        let h = normalized_hero(hero);
        let (max_hp,_) = hero_stats(h);
        Self {
            id,name, team:side(team).into(), hero:h.into(),
            pos:spawn_position(team,slot),facing:if team==0 {0.0}else{PI},
            hp:max_hp,max_hp,level:1,gold:0,kills:0,deaths:0,ready:false,
            connected:true,bot:false,bonus:0,armor_rank:0,sonar_rank:0,secret,seq:0,next_move:0,next_attack:0,
            next_scan:0,next_ping:0,skills:[0;3],revive_at:0,xp:0,slot,disconnected_at:None,
        }
    }
    fn team_idx(&self) -> usize { if self.team=="blue" {0}else{1} }
    fn alive(&self) -> bool {self.hp>0}
}
#[derive(Clone, Debug, Serialize)]
pub struct Unit {
    pub id: u64, pub kind: String, pub team: String, pub pos: Point,
    pub hp: i32, pub max_hp: i32, pub lane: usize,
    #[serde(skip)] pub next_attack: u64,
    #[serde(skip)] pub born_at: u64,
}
impl Unit {
    fn team_idx(&self)->usize { if self.team=="blue" {0}else{1} }
}
#[derive(Clone, Debug, Serialize)]
pub struct Event { pub cue: String, pub text: String, pub priority: u8 }
impl Event {
    fn new(cue:&str, text:impl Into<String>, priority:u8)->Self {
        Self{cue:cue.into(),text:text.into(),priority}
    }
}
#[derive(Clone, Debug, Serialize, PartialEq)]
pub struct Echo {
    pub kind: String, pub label: String, pub distance: f64,
    pub angle: f64, pub delay_ms: u32, pub target_id: Option<u64>,
    pub team: Option<String>,
}
#[derive(Clone, Debug, Serialize)]
pub struct LastSeen {
    pub id:u64, pub name:String, pub hero:String, pub team:String,
    pub pos:Point, pub hp:i32, pub max_hp:i32, pub seen_at:u64, pub expires_at:u64,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MatchPhase { Waiting, Fighting, Finished }
impl MatchPhase {
    fn label(self)->&'static str {
        match self {Self::Waiting=>"waiting",Self::Fighting=>"fighting",Self::Finished=>"finished"}
    }
}
#[derive(Clone, Debug, Serialize)]
pub struct ScoreLine {
    pub id:u64, pub name:String, pub team:String, pub hero:String,
    pub kills:u32, pub deaths:u32, pub gold:u32, pub level:u32,
}
#[derive(Clone, Debug, Serialize)]
pub struct Frame {
    pub tick:u64, pub phase:String, pub winner:Option<String>,
    pub finish_reason:Option<String>, pub scoreboard:Vec<ScoreLine>,
    pub me:Player, pub allies:Vec<Player>, pub enemies:Vec<LastSeen>,
    pub units:Vec<Unit>, pub altar:Point, pub altar_team:Option<String>,
    pub altar_progress:f64, pub elapsed_seconds:u64, pub players_connected:usize,
    pub ready_count:usize, pub required_players:usize,
    pub cooldowns:[f64;3], pub attack_cooldown:f64, pub scan_cooldown:f64,
}
#[derive(Clone, Debug)]
pub enum Command {
    Ready, Move{forward:f64,strafe:f64}, Rotate{steps:i32},
    Scan, Attack, AttackTarget{target:u64}, Skill{slot:usize}, Buy{kind:String}, Ping{call:String},
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RuleError {
    UnknownPlayer, InvalidSequence, Waiting, Finished, Dead, RateLimited,
    Blocked, InvalidInput, NotEnoughGold, NotAtBase, InvalidSkill,
}
impl RuleError {
    pub fn as_str(self)->&'static str {
        match self {
            Self::UnknownPlayer=>"无效玩家",Self::InvalidSequence=>"重复或过期输入",
            Self::Waiting=>"请等待其他队伍玩家准备",Self::Finished=>"本局已结束",
            Self::Dead=>"正在等待复活",Self::RateLimited=>"技能或操作仍在冷却",
            Self::Blocked=>"前方障碍",Self::InvalidInput=>"无效操作",
            Self::NotEnoughGold=>"金币不足",Self::NotAtBase=>"需要回到己方基地",
            Self::InvalidSkill=>"无效技能编号",
        }
    }
}
pub struct Arena {
    pub tick:u64, pub phase:MatchPhase, pub winner:Option<String>,
    pub finish_reason:Option<String>, pub required_players:usize,
    pub players:BTreeMap<u64,Player>,
    pub units:BTreeMap<u64,Unit>,
    pub events:BTreeMap<u64,VecDeque<Event>>,
    pub known:BTreeMap<(u64,u64),(u64,LastSeen)>,
    pub known_units:BTreeMap<(u64,u64),u64>,
    contacts:BTreeSet<(u64,u64)>,
    next_unit:u64, last_wave:u64,
    altar:Point, altar_progress:[u64;2], altar_owner:Option<usize>,
    altar_buff_until:u64,
}
impl Default for Arena { fn default()->Self {Self::new()} }
impl Arena {
    pub fn new()->Self {
        let mut a=Self {
            tick:0,phase:MatchPhase::Waiting,winner:None,finish_reason:None,
            required_players:2,players:BTreeMap::new(),
            units:BTreeMap::new(),events:BTreeMap::new(),known:BTreeMap::new(),
            next_unit:10000,last_wave:0,known_units:BTreeMap::new(),
            contacts:BTreeSet::new(),altar:Point{x:10.0,y:6.0},
            altar_progress:[0,0],altar_owner:None,altar_buff_until:0,
        };
        for t in 0..2 {
            for lane in 0..2 {
                a.spawn_unit(if t==0 { "tower_blue" } else { "tower_red" },
                   t, Point{x:if t==0 {4.3}else{15.7},
                       y:if lane==0 {3.0}else{9.0}},185,lane);
            }
            a.spawn_unit("core",t,Point{x:if t==0 {1.0}else{19.0},y:6.0},320,0);
        }
        a
    }
    pub fn for_full_team_queue()->Self{
        let mut a=Self::new();
        a.required_players=6;
        a
    }
    /// Practice seats cannot be resumed by guests: bot secrets are empty.
    /// One human and five deterministic server-controlled AI fighters form 3v3.
    pub fn add_practice_bots(&mut self)->Result<(),&'static str>{
        if self.phase!=MatchPhase::Waiting||self.players.len()!=1||
            self.players.values().any(|p|p.bot){
            return Err("练习模式仅允许一名真人玩家");
        }
        self.required_players=6;
        for n in 0..5{
            let id=1_000_000_000u64+n;
            let role=match n%3{0=>"guardian",1=>"harmonia",_=>"lyra"};
            self.join(id,format!("AI队员{}",n+1),role,"".into())?;
            let p=self.players.get_mut(&id).expect("AI just joined");
            p.bot=true;
            p.ready=true;
        }
        Ok(())
    }
    fn spawn_unit(&mut self,kind:&str,t:usize,pos:Point,hp:i32,lane:usize) {
        let id=self.next_unit;self.next_unit+=1;
        self.units.insert(id,Unit{id,kind:kind.into(),team:side(t).into(),
            pos,hp,max_hp:hp,lane,next_attack:0,born_at:self.tick});
    }
    pub fn join(&mut self,id:u64,name:String,hero:&str,token:String)
        -> Result<(String,usize),&'static str> {
        if let Some(existing)=self.players.values_mut().find(|p|p.secret==token && !token.is_empty()) {
            if existing.connected {return Err("此会话已经在线");}
            existing.connected=true;existing.disconnected_at=None;
            return Ok((existing.team.clone(),existing.slot));
        }
        if self.phase!=MatchPhase::Waiting {return Err("本局已经开始，仅允许原玩家重连");}
        let blue=self.players.values().filter(|p|p.team=="blue").count();
        let red=self.players.len()-blue;
        let team=if blue<=red {0}else{1};
        let slot=(0..3).find(|slot|!self.players.values().any(|p|
            p.team_idx()==team&&p.slot==*slot))
            .ok_or("房间已满，最多3v3")?;
        self.players.insert(id,Player::create(id,
            name.chars().take(22).collect(),team,slot,hero,token.clone()));
        self.events.entry(id).or_default();
        self.broadcast(Event::new("team_ping",format!("玩家加入，当前 {} 人",self.players.len()),2));
        Ok((side(team).into(),slot))
    }
    pub fn player_from_token(&self,token:&str)->Option<u64> {
        if token.is_empty(){return None;}
        self.players.values().find(|p|p.secret==token).map(|p|p.id)
    }
    pub fn leave(&mut self,id:u64) {
        if let Some(p)=self.players.get_mut(&id) {p.connected=false;p.disconnected_at=Some(self.tick);}
        self.broadcast(Event::new("recon_stale","有玩家断线，可用重连口令返回",1));
    }
    pub fn connected_count(&self)->usize {
        // A simulated AI cannot keep an empty room alive indefinitely.
        self.players.values().filter(|p|p.connected&&!p.bot).count()
    }
    pub fn emit_to(&mut self,id:u64,e:Event) {
        let queue=self.events.entry(id).or_default();
        if queue.len()>=48 {queue.pop_front();}
        queue.push_back(e);
    }
    pub fn broadcast(&mut self,e:Event) {
        let ids:Vec<u64>=self.players.keys().copied().collect();
        for id in ids {self.emit_to(id,e.clone());}
    }
    pub fn emit_team(&mut self,team:usize,ev:Event) {
        let members:Vec<u64>=self.players.values().filter(|p|p.team_idx()==team)
            .map(|p|p.id).collect();
        for id in members {self.emit_to(id,ev.clone());}
    }
    pub fn drain(&mut self,id:u64)->Vec<Event> {
        self.events.entry(id).or_default().drain(..).collect()
    }
    pub fn command(&mut self,id:u64,seq:u64,cmd:Command)->Result<Vec<Echo>,RuleError> {
        let last_seq=self.players.get(&id).ok_or(RuleError::UnknownPlayer)?.seq;
        if seq<=last_seq {return Err(RuleError::InvalidSequence);}
        // Consume a syntactically valid command sequence before checking rules.
        // Rejected moves, invalid shops and cooldown errors must not be replayable.
        self.players.get_mut(&id).expect("validated").seq=seq;
        let me=self.players.get(&id).expect("validated");
        if matches!(cmd,Command::Ready) {
            if self.phase!=MatchPhase::Waiting{return Err(RuleError::Finished);}
            if let Some(p)=self.players.get_mut(&id) {p.ready=true;}
            let a=self.players.values().any(|p|p.ready && p.team=="blue");
            let b=self.players.values().any(|p|p.ready && p.team=="red");
            if a && b && self.players.len()>=self.required_players &&
                self.players.values().all(|p|p.ready && p.connected) {
                self.phase=MatchPhase::Fighting;self.tick=0;self.last_wave=0;self.spawn_wave();
                self.broadcast(Event::new("match_start","战斗开始，协同推进两路并摧毁敌方基地",0));
            } else {self.emit_to(id,Event::new("ui_confirm","已准备，等待其余玩家",2));}
            return Ok(vec![]);
        }
        if self.phase==MatchPhase::Waiting{return Err(RuleError::Waiting);}
        if self.phase==MatchPhase::Finished{return Err(RuleError::Finished);}
        if !me.alive() {return Err(RuleError::Dead);}
        let echoed=match cmd {
            Command::Ready=>vec![],
            Command::Move{forward,strafe}=>{
                if !forward.is_finite() || !strafe.is_finite() ||
                    forward.abs()>1.0 || strafe.abs()>1.0 ||
                    forward.abs()+strafe.abs()>1.0 {return Err(RuleError::InvalidInput);}
                if self.tick<me.next_move {return Err(RuleError::RateLimited);}
                let direction=me.facing;
                let pos=Point{
                    x:me.pos.x + (forward*direction.cos()-strafe*direction.sin())*0.65,
                    y:me.pos.y + (forward*direction.sin()+strafe*direction.cos())*0.65,
                };
                if !free(pos) || !los(me.pos,pos) {return Err(RuleError::Blocked);}
                let p=self.players.get_mut(&id).expect("validated");p.pos=pos;p.next_move=self.tick+2;
                vec![]
            }
            Command::Rotate{steps}=>{
                if steps.abs()>1{return Err(RuleError::InvalidInput);}
                let p=self.players.get_mut(&id).expect("validated");
                p.facing=angle(p.facing+(steps as f64)*PI/6.0);vec![]
            }
            Command::Scan=>{
                if self.tick<me.next_scan{return Err(RuleError::RateLimited);}
                let rank=me.sonar_rank;
                let echoes=self.scan(id)?;
                self.players.get_mut(&id).expect("validated").next_scan=
                    self.tick+48-(u64::from(rank)*6);
                echoes
            }
            Command::Attack=>{
                if self.tick<me.next_attack{return Err(RuleError::RateLimited);}
                let (bonus,hero)=(me.bonus,me.hero.clone());
                let enemy=self.find_perceived_target(id,2.8);
                self.players.get_mut(&id).expect("validated").next_attack=self.tick+16;
                if let Some(t)=enemy {
                    self.hit(t,hero_stats(&hero).1+bonus,Some(id));
                    self.emit_to(id,Event::new("attack","普通攻击命中",2));
                }else{self.emit_to(id,Event::new("miss","攻击没有命中已发现的目标",2));}
                vec![]
            }
            Command::AttackTarget{target}=>{
                if self.tick<me.next_attack{return Err(RuleError::RateLimited);}
                let valid=self.targets_within(me.pos,me.team_idx(),2.8).contains(&target);
                let perceived=if let Some(p)=self.players.get(&target){
                    me.pos.distance(p.pos)<=0.9 ||
                    self.known.get(&(id,target)).is_some_and(|(ttl,_)|*ttl>=self.tick)
                }else if let Some(u)=self.units.get(&target){
                    u.kind!="creep"||me.pos.distance(u.pos)<=1.1||
                    self.known_units.get(&(id,target)).is_some_and(|ttl|*ttl>=self.tick)
                }else{false};
                let damage=hero_stats(&me.hero).1+me.bonus;
                self.players.get_mut(&id).expect("validated").next_attack=self.tick+16;
                if valid&&perceived{
                    self.hit(target,damage,Some(id));
                    self.emit_to(id,Event::new("attack","目标锁定攻击命中",2));
                }else{
                    self.emit_to(id,Event::new("miss","锁定目标不在合法攻击范围",2));
                }
                vec![]
            }
            Command::Skill{slot}=>{
                if !(1..=3).contains(&slot){return Err(RuleError::InvalidSkill);}
                if self.tick<me.skills[slot-1] {return Err(RuleError::RateLimited);}
                let pos=me.pos;let team=me.team_idx();let hero=me.hero.clone();
                match (hero.as_str(),slot) {
                    ("harmonia",1)=>{
                        let target=self.players.values().filter(|p|p.team_idx()==team &&
                            p.hp>0 && p.pos.distance(pos)<=4.0)
                            .min_by_key(|p|p.hp*100/p.max_hp).map(|p|p.id);
                        if let Some(t)=target {
                            let p=self.players.get_mut(&t).expect("validated");
                            p.hp=(p.hp+38).min(p.max_hp);
                            self.emit_to(t,Event::new("heal","受到谐律治疗",1));
                        }
                        self.emit_to(id,Event::new("heal","释放治疗音律",1));
                    }
                    (_,2)=>{
                        let p=self.players.get_mut(&id).expect("validated");
                        p.hp=(p.hp+if hero=="guardian" {48}else{32}).min(p.max_hp);
                        self.emit_to(id,Event::new("skill_shield","护盾回复生命",1));
                    }
                    ("harmonia",3)=>{
                        let targets=self.players.values().filter(|p|p.team_idx()==team &&
                            p.alive() && p.pos.distance(pos)<4.2).map(|p|p.id).collect::<Vec<_>>();
                        for t in targets {
                            let p=self.players.get_mut(&t).expect("validated");
                            p.hp=(p.hp+50).min(p.max_hp);
                        }
                        self.emit_to(id,Event::new("skill_storm","团队共鸣，范围治疗完成",1));
                    }
                    (_,1)=>{
                        if let Some(t)=self.find_perceived_target(id,5.0) {
                            self.hit(t,if hero=="guardian"{30}else{37},Some(id));
                        }
                        self.emit_to(id,Event::new("skill_arrow","释放共鸣穿刺",1));
                    }
                    (_,3)=>{
                        let targets=self.targets_within(pos,team,4.2);
                        for t in targets {self.hit(t,if hero=="guardian"{40}else{50},Some(id));}
                        self.emit_to(id,Event::new("skill_storm","回声风暴，范围攻击完成",1));
                    }
                    _=>{}
                };
                self.players.get_mut(&id).expect("validated").skills[slot-1]=self.tick+
                    match slot{1=>80,2=>200,_=>360};
                vec![]
            }
            Command::Buy{kind}=>{
                let home=if me.team=="blue"{me.pos.x<4.4}else{me.pos.x>15.6};
                if !home{return Err(RuleError::NotAtBase);}
                let (cost,level,message)=match kind.as_str(){
                    "blade"=>(60,me.bonus/6,"战弦：普攻伤害增加6"),
                    "armor"=>(70,i32::from(me.armor_rank),"共鸣护甲：受到伤害降低8%"),
                    "sonar"=>(80,i32::from(me.sonar_rank),"谐波棱镜：声波范围扩大1米，冷却缩短"),
                    _=>return Err(RuleError::InvalidInput),
                };
                if level>=3{return Err(RuleError::InvalidInput);}
                if me.gold<cost{return Err(RuleError::NotEnoughGold);}
                let p=self.players.get_mut(&id).expect("validated");
                p.gold-=cost;
                match kind.as_str(){
                    "blade"=>p.bonus+=6,
                    "armor"=>p.armor_rank+=1,
                    "sonar"=>p.sonar_rank+=1,
                    _=>unreachable!("validated above")
                }
                self.emit_to(id,Event::new("buy",message,1));vec![]
            }
            Command::Ping{call}=>{
                if self.tick<me.next_ping {return Err(RuleError::RateLimited);}
                let signal=match call.as_str(){
                    "help"=>"请求支援当前位置",
                    "day"=>"集中推进日线",
                    "moon"=>"集中推进月线",
                    "altar"=>"前往中央祭坛",
                    "defend"=>"优先保护己方防御塔及基地",
                    _=>return Err(RuleError::InvalidInput),
                };
                let name=me.name.clone();
                let team=me.team_idx();
                self.players.get_mut(&id).expect("validated").next_ping=self.tick+40;
                self.emit_team(team,Event::new("team_ping",
                    format!("{name}：{signal}"),1));
                vec![]
            }
        };
        Ok(echoed)
    }
    /// Gameplay diffraction, not a physically accurate wave simulator.
    /// A hidden hero can cause ONE coarse wall-edge clue per obstacle.
    /// The clue carries neither unit ID nor team nor precise target position.
    fn indirect_hero_echoes(&self, me:&Player, reach:f64)->Vec<Echo>{
        let mut bins=BTreeMap::<usize,(f64,f64)>::new();
        for hero in self.players.values().filter(|p|
            p.id!=me.id&&p.team!=me.team&&p.alive()){
            if los(me.pos,hero.pos){continue;}
            for (index,wall) in WALLS.iter().enumerate(){
                if !wall.intersects(me.pos,hero.pos){continue;}
                let left=me.pos.x<wall.x0&&hero.pos.x>wall.x1;
                let right=me.pos.x>wall.x1&&hero.pos.x<wall.x0;
                if !left&&!right{continue;}
                let (entry_x,exit_x)=if left{
                    (wall.x0,wall.x1)
                }else{(wall.x1,wall.x0)};
                for edge_y in [wall.y0,wall.y1]{
                    let entry=Point{x:entry_x,y:edge_y};
                    let exit=Point{x:exit_x,y:edge_y};
                    // Ignore edge paths that would penetrate a second wall.
                    if WALLS.iter().enumerate().any(|(i,other)|
                        i!=index && (other.intersects(me.pos,entry)||
                        other.intersects(exit,hero.pos))){continue;}
                    let length=me.pos.distance(entry)+
                        entry.distance(exit)+exit.distance(hero.pos);
                    let bearing=angle((entry.y-me.pos.y)
                        .atan2(entry.x-me.pos.x)-me.facing);
                    if bearing.abs()>PI/3.0||length>reach*1.6{continue;}
                    let current=bins.entry(index).or_insert((length,bearing));
                    if length<current.0{*current=(length,bearing);}
                }
            }
        }
        bins.into_values().map(|(length,bearing)|{
            let coarse_distance=(length/2.0).round()*2.0;
            let coarse_angle=(bearing/(PI/6.0)).round()
                .clamp(-2.0,2.0)*(PI/6.0);
            Echo{kind:"indirect".into(),label:"疑似墙后活动".into(),
                distance:coarse_distance.max(2.0),angle:coarse_angle,
                delay_ms:(62.0*coarse_distance).round() as u32,
                target_id:None,team:None}
        }).collect()
    }
    fn scan(&mut self,id:u64)->Result<Vec<Echo>,RuleError>{
        let me=self.players.get(&id).ok_or(RuleError::UnknownPlayer)?.clone();
        let reach=9.0+f64::from(me.sonar_rank);
        let mut echoes=vec![];
        // Wall returns are section-binned, rather than playing 41 overlapping echoes.
        let mut wall_bins=BTreeMap::<i32,(f64,f64)>::new();
        for n in 0..=40 {
            let direction=me.facing-PI/3.0+(n as f64)*PI/60.0;
            let dest=Point{x:me.pos.x+reach*direction.cos(),
                           y:me.pos.y+reach*direction.sin()};
            for w in WALLS {
                if w.intersects(me.pos,dest) {
                    let mut l=0.0;let mut r=reach;
                    for _ in 0..24 {
                        let mid=(l+r)*0.5;
                        let p=me.pos.toward(dest,mid);
                        if w.intersects(me.pos,p){r=mid;}else{l=mid;}
                    }
                    let sector=((angle(direction-me.facing))*3.0).round() as i32;
                    let entry=wall_bins.entry(sector).or_insert((r,angle(direction-me.facing)));
                    if r<entry.0{*entry=(r,angle(direction-me.facing));}
                }
            }
        }
        for (_, (d,a)) in wall_bins {
            echoes.push(Echo{kind:"wall".into(),label:"石墙".into(),distance:d,
                angle:a,delay_ms:(62.0*d).round() as u32,target_id:None,team:None});
        }
        for p in self.players.values() {
            if p.id==id || !p.alive(){continue;}
            let d=me.pos.distance(p.pos);
            let a=angle((p.pos.y-me.pos.y).atan2(p.pos.x-me.pos.x)-me.facing);
            if d>reach||a.abs()>PI/3.0||!los(me.pos,p.pos){continue;}
            echoes.push(Echo{
                kind:if p.team==me.team{"ally"}else{"enemy"}.into(),
                label:if p.team==me.team{"友方英雄"}else{"敌方英雄"}.into(),
                distance:d,angle:a,delay_ms:(62.0*d).round() as u32,
                target_id:Some(p.id),team:Some(p.team.clone()),
            });
        }
        for u in self.units.values().filter(|u|u.hp>0) {
            let d=me.pos.distance(u.pos);
            let a=angle((u.pos.y-me.pos.y).atan2(u.pos.x-me.pos.x)-me.facing);
            if d>reach||a.abs()>PI/3.0||!los(me.pos,u.pos){continue;}
            let kind=match u.kind.as_str(){"creep"=>"creep","core"=>"core",_=>"tower"};
            echoes.push(Echo{kind:kind.into(),label:match kind{
                "creep"=>"兵线","core"=>"基地",_=>"防御塔"}.into(),
                distance:d,angle:a,delay_ms:(62.0*d).round() as u32,
                target_id:Some(u.id),team:Some(u.team.clone())});
        }
        let d=me.pos.distance(self.altar);
        let a=angle((self.altar.y-me.pos.y).atan2(self.altar.x-me.pos.x)-me.facing);
        if d<reach&&a.abs()<=PI/3.0&&los(me.pos,self.altar) {
            echoes.push(Echo{kind:"altar".into(),label:"回声祭坛".into(),
                distance:d,angle:a,delay_ms:(62.0*d).round() as u32,
                target_id:None,team:None});
        }
        echoes.extend(self.indirect_hero_echoes(&me,reach));
        // Reserve limited sound channels for actual enemies before ambience.
        echoes.sort_by(|a,b|{
            let priority=|e:&Echo|match e.kind.as_str(){
                "enemy"=>0,"ally"=>1,"tower"|"core"=>2,
                "creep"=>3,"indirect"=>4,"altar"=>5,_=>6
            };
            priority(a).cmp(&priority(b)).then(a.delay_ms.cmp(&b.delay_ms))
        });
        echoes.truncate(12);
        // Visibility is granted only for echoes actually delivered to the listener.
        for echo in &echoes {
            if let Some(target)=echo.target_id {
                if let Some(p)=self.players.get(&target){
                    if p.team!=me.team{
                        self.known.insert((id,target),(self.tick+70,LastSeen{
                            id:target,name:p.name.clone(),hero:p.hero.clone(),
                            team:p.team.clone(),pos:p.pos,hp:p.hp,max_hp:p.max_hp,
                            seen_at:self.tick,expires_at:self.tick+70,
                        }));
                    }
                }else if let Some(u)=self.units.get(&target)
                    && u.team!=me.team {
                    self.known_units.insert((id,target),self.tick+70);
                }
            }
        }
        echoes.sort_by_key(|e|e.delay_ms);
        Ok(echoes)
    }
    fn vulnerable_core(&self,team:usize)->bool {
        // Enemy core is unlocked when at least one enemy tower is destroyed.
        self.units.values().filter(|u|u.team_idx()!=team && u.kind.starts_with("tower")
            && u.hp>0).count()<2
    }
    fn targets_within(&self,pos:Point,team:usize,range:f64)->Vec<u64>{
        let mut out=Vec::new();
        for p in self.players.values() {
            if p.team_idx()!=team&&p.hp>0&&pos.distance(p.pos)<=range&&los(pos,p.pos){
                out.push(p.id);
            }
        }
        for u in self.units.values() {
            if u.team_idx()!=team&&u.hp>0&&pos.distance(u.pos)<=range&&los(pos,u.pos)
                && (u.kind!="core"||self.vulnerable_core(team)) {out.push(u.id);}
        }
        out
    }
    fn find_target(&self,pos:Point,team:usize,range:f64)->Option<u64> {
        let mut targets=self.targets_within(pos,team,range);
        targets.sort_by(|a,b|{
            let score=|id:u64|{
                let pr=if let Some(u)=self.units.get(&id){
                    if u.kind=="creep"{0}else if u.kind=="core"{3}else{2}
                }else{1};
                let d=self.units.get(&id).map(|u|u.pos).or_else(||
                    self.players.get(&id).map(|p|p.pos)).unwrap_or(pos);
                (pr,(d.distance(pos)*1000.0) as i32)
            };
            score(*a).cmp(&score(*b))
        });
        targets.first().copied()
    }
    fn find_perceived_target(&self,id:u64,range:f64)->Option<u64>{
        let me=self.players.get(&id)?;
        let mut candidates=self.targets_within(me.pos,me.team_idx(),range);
        candidates.retain(|target|{
            if let Some(p)=self.players.get(target){
                me.pos.distance(p.pos)<=0.9 ||
                self.known.get(&(id,*target)).is_some_and(|(expiry,_)|*expiry>=self.tick)
            }else if let Some(u)=self.units.get(target){
                u.kind!="creep" || me.pos.distance(u.pos)<=1.1 ||
                self.known_units.get(&(id,*target)).is_some_and(|expiry|*expiry>=self.tick)
            }else{false}
        });
        candidates.sort_by(|a,b|{
            let score=|target:u64|{
                let priority=if let Some(u)=self.units.get(&target){
                    if u.kind=="creep"{0}else if u.kind=="core"{3}else{2}
                }else{1};
                let pos=self.players.get(&target).map(|p|p.pos)
                    .or_else(||self.units.get(&target).map(|u|u.pos))
                    .unwrap_or(me.pos);
                (priority,(me.pos.distance(pos)*1000.0) as u32)
            };
            score(*a).cmp(&score(*b))
        });
        candidates.first().copied()
    }
    fn hit(&mut self,target:u64,damage:i32,source:Option<u64>) {
        let boosted = source.and_then(|id|self.players.get(&id))
            .is_some_and(|p| self.altar_owner==Some(p.team_idx())
                && self.tick<self.altar_buff_until);
        let damage = if boosted {(damage*5+3)/4}else{damage};
        if let Some(p)=self.players.get_mut(&target) {
            if p.hp<=0{return;}
            let reduced=(damage*(100-8*i32::from(p.armor_rank))+50)/100;
            p.hp=(p.hp-reduced.max(1)).max(0);
            let dead=p.hp==0;
            if dead {
                p.deaths+=1;p.revive_at=self.tick+140;
            }
            let attacker=source;
            if let Some(id)=attacker {
                let pp=self.players.get(&target).expect("valid").clone();
                self.known.insert((id,target),(self.tick+70,LastSeen{
                    id:target,name:pp.name,hero:pp.hero,team:pp.team,pos:pp.pos,
                    hp:pp.hp,max_hp:pp.max_hp,seen_at:self.tick,expires_at:self.tick+70,
                }));
            }
            self.emit_to(target,Event::new(if dead{"death"}else{"hit"},
                if dead{"你已阵亡，七秒后复活"}else{"受到敌方攻击"},if dead{0}else{1}));
            if dead {
                if let Some(killer)=source {self.reward(killer,100,100,true);}
                self.broadcast(Event::new("kill","一名英雄被击败",1));
            }
        }else if let Some(u)=self.units.get_mut(&target){
            if u.hp<=0{return;}
            let before=u.hp;
            u.hp=(u.hp-damage).max(0);
            let dead=u.hp==0;
            let kind=u.kind.clone();let team=u.team.clone();
            let pos=u.pos;
            let lane=u.lane;let own_team=u.team_idx();
            let warning=before==u.max_hp ||
                (before>u.max_hp/2&&u.hp<=u.max_hp/2) ||
                (before>u.max_hp/4&&u.hp<=u.max_hp/4);
            if warning&&kind=="core" {
                self.emit_team(own_team,Event::new("base_under_attack",
                    "警告！己方基地正在受到攻击",0));
            }else if warning&&kind.starts_with("tower") {
                let lane_name=if lane==0{"日线"}else{"月线"};
                self.emit_team(own_team,Event::new("lane_alert",
                    format!("警报！己方{lane_name}防御塔受到攻击"),1));
            }
            if dead {
                if let Some(killer)=source {
                    self.reward(killer,if kind=="creep"{14}else{80},
                        if kind=="creep"{25}else{90},false);
                    if kind=="creep" || kind.starts_with("tower"){
                        let owner=self.players.get(&killer).map(Player::team_idx);
                        if let Some(owner)=owner{
                            let nearby:Vec<u64>=self.players.values().filter(|p|
                                p.id!=killer && p.alive() &&
                                p.team_idx()==owner && p.pos.distance(pos)<=4.0)
                                .map(|p|p.id).collect();
                            for ally in nearby{
                                self.reward(ally,if kind=="creep"{5}else{20},
                                    if kind=="creep"{10}else{28},false);
                                self.emit_to(ally,Event::new("gold",
                                    "附近队友补刀，你获得协同金币与经验",2));
                            }
                        }
                    }
                }
                if kind.starts_with("tower"){
                    self.broadcast(Event::new("tower_down",format!("{team} 防御塔被摧毁"),1));
                }
                if kind=="core"{
                    let winner=if team=="blue"{"red"}else{"blue"};
                    self.finish(Some(winner));
                }
            }
        }
    }
    fn reward(&mut self,id:u64,gold:u32,xp:u32,hero_kill:bool){
        if let Some(p)=self.players.get_mut(&id) {
            p.gold+=gold;p.xp+=xp;
            if hero_kill {p.kills+=1;}
            let needed=p.level*70;
            if p.xp>=needed&&p.level<12{
                p.xp-=needed;p.level+=1;
                p.hp=(p.hp+22).min(p.max_hp);
                self.emit_to(id,Event::new("levelup","英雄升级，生命值恢复",1));
            }else{self.emit_to(id,Event::new("gold","获得金币与经验",2));}
        }
    }
    fn finish(&mut self,winner:Option<&str>){
        if self.phase==MatchPhase::Finished{return;}
        self.phase=MatchPhase::Finished;self.winner=winner.map(str::to_string);
        if self.finish_reason.is_none(){self.finish_reason=Some("core".into());}
        let forfeited=self.finish_reason.as_deref()==Some("forfeit");
        let timed=self.finish_reason.as_deref()==Some("timeout");
        let players:Vec<(u64,String)>=self.players.values().map(|p|(p.id,p.team.clone())).collect();
        for (id,team) in players {
            let (cue,message)=match winner{
                Some(w) if w==team => ("victory",if forfeited{
                    "胜利，对方全队断线超过九十秒"
                }else if timed{"胜利，规定时间结束时基地生命领先"}
                else{"胜利，敌方基地已摧毁"}),
                Some(_) => ("defeat",if forfeited{
                    "失败，我方全队断线超过九十秒"
                }else if timed{"失败，规定时间结束时基地生命落后"}
                else{"失败，我方基地被摧毁"}),
                None => ("match_end",if timed{
                    "平局，规定时间结束双方基地生命相同"
                }else{"平局，双方基地战况相同"}),
            };
            self.emit_to(id,Event::new(cue,message,0));
        }
    }
    fn spawn_wave(&mut self){
        for team in 0..2{
            for lane in 0..2{
                for i in 0..2 {
                    self.spawn_unit("creep",team,
                        Point{x:if team==0{2.2-(i as f64)*0.4}else{17.8+(i as f64)*0.4},
                            y:if lane==0{3.0}else{9.0}},42,lane);
                }
            }
        }
        self.broadcast(Event::new("wave","双线新兵抵达",2));
    }
    /// Shared rule engine, not a separate mock client. AI attacks are gated by
    /// the same scan memory, LOS, cooldown and attack commands as a human.
    fn step_practice_bots(&mut self){
        if self.phase!=MatchPhase::Fighting || !self.tick.is_multiple_of(5){return;}
        let bots:Vec<u64>=self.players.values().filter(|p|p.bot)
            .map(|p|p.id).collect();
        for id in bots {
            let bot=match self.players.get(&id){
                Some(p) if p.alive()=>p.clone(),_=>continue
            };
            // Sense periodically using the same geometry and output cap.
            if self.tick>=bot.next_scan &&
                self.scan(id).is_ok() &&
                let Some(p)=self.players.get_mut(&id){
                p.next_scan=self.tick+48;
            }
            let current=match self.players.get(&id){Some(p)=>p.clone(),None=>continue};
            if current.hp*2<current.max_hp && self.tick>=current.skills[1]{
                let _=self.command(id,current.seq+1,Command::Skill{slot:2});
                continue;
            }
            if let Some(target)=self.find_perceived_target(id,5.0){
                let distance=self.players.get(&target).map(|p|p.pos)
                    .or_else(||self.units.get(&target).map(|u|u.pos))
                    .map(|pos|pos.distance(current.pos)).unwrap_or(f64::MAX);
                if distance<=4.2 && self.tick>=current.skills[2] &&
                    current.hero!="harmonia" {
                    let _=self.command(id,current.seq+1,Command::Skill{slot:3});
                    continue;
                }
                if self.tick>=current.skills[0]{
                    let _=self.command(id,current.seq+1,Command::Skill{slot:1});
                    continue;
                }
            }
            if self.tick>=current.next_attack &&
                self.find_perceived_target(id,2.8).is_some(){
                let _=self.command(id,current.seq+1,Command::Attack);
                continue;
            }
            // The agent only paths along lanes; no hidden hero position is
            // consulted when selecting a destination or tuning its direction.
            let lane=if current.slot==0{0}else{1};
            let lane_y=if lane==0{3.0}else{9.0};
            let aim=self.units.values().filter(|u|u.hp>0 &&
                u.team!=current.team && u.lane==lane &&
                u.kind.starts_with("tower")).min_by(|a,b|
                    a.pos.distance(current.pos).total_cmp(&b.pos.distance(current.pos)))
                .map(|u|u.pos).unwrap_or_else(||
                    Point{x:if current.team=="blue"{18.6}else{1.4},y:lane_y});
            let destination=if (current.pos.y-lane_y).abs()>0.25{
                Point{x:current.pos.x,y:lane_y}
            }else if current.pos.distance(aim)>2.4{
                aim
            }else{current.pos};
            let dist=current.pos.distance(destination);
            if dist<0.05{continue;}
            let proposed=current.pos.toward(destination,dist.min(0.36));
            if free(proposed)&&los(current.pos,proposed) &&
                let Some(p)=self.players.get_mut(&id){
                p.pos=proposed;
                p.facing=if p.team=="blue"{0.0}else{PI};
            }
        }
    }
    pub fn step(&mut self){
        self.tick+=1;
        if self.phase==MatchPhase::Waiting {
            let expired:Vec<u64>=self.players.values().filter(|p|
                !p.connected&&p.disconnected_at.is_some_and(|at|
                self.tick.saturating_sub(at)>=600)).map(|p|p.id).collect();
            for id in expired{self.players.remove(&id);self.events.remove(&id);}
            return;
        }
        if self.phase!=MatchPhase::Fighting{return;}
        // Ranked-like guest matches cannot be held hostage forever by a team
        // which has disconnected completely. Give 90 seconds for reconnection.
        // Practice AI matches never forfeit on this rule.
        if !self.players.values().any(|p|p.bot){
            for team in 0..2 {
                let members:Vec<&Player>=self.players.values()
                    .filter(|p|p.team_idx()==team).collect();
                if members.is_empty(){continue;}
                let offline=members.iter().all(|p|!p.connected &&
                    p.disconnected_at.is_some_and(|t|
                        self.tick.saturating_sub(t)>=1800));
                let enemy_online=self.players.values()
                    .any(|p|p.team_idx()!=team && p.connected);
                if offline && enemy_online {
                    self.finish_reason=Some("forfeit".into());
                    self.finish(Some(side(1-team)));
                    return;
                }
            }
        }
        if self.tick-self.last_wave>=320{self.spawn_wave();self.last_wave=self.tick;}
        let ids:Vec<u64>=self.players.keys().copied().collect();
        for id in ids {
            let p=self.players.get(&id).expect("valid").clone();
            if p.hp==0 && p.revive_at>0 && self.tick>=p.revive_at {
                let target=self.players.get_mut(&id).expect("valid");
                target.hp=target.max_hp;target.pos=spawn_position(target.team_idx(),target.slot);
                target.revive_at=0;
                self.emit_to(id,Event::new("respawn","你已在基地复活",0));
            }
        }
        self.known.retain(|_,(expiry,_)|*expiry>=self.tick);
        self.known_units.retain(|_,expiry|*expiry>=self.tick);
        self.step_practice_bots();
        // Passive physical contact within 1m is an audible, LOS-filtered cue.
        // This never reveals targets behind obstacles or outside close range.
        let heroes:Vec<Player>=self.players.values().filter(|p|p.alive()).cloned().collect();
        let mut new_contacts=BTreeSet::new();
        let mut cues=Vec::<(u64,String)>::new();
        for observer in &heroes {
            for foe in &heroes {
                if observer.team==foe.team ||
                    observer.pos.distance(foe.pos)>1.0 ||
                    !los(observer.pos,foe.pos){continue;}
                new_contacts.insert((observer.id,foe.id));
                let expire=self.known.get(&(observer.id,foe.id))
                    .map(|(ttl,_)|*ttl).unwrap_or(0).max(self.tick+20);
                self.known.insert((observer.id,foe.id),(expire,LastSeen{
                    id:foe.id,name:foe.name.clone(),hero:foe.hero.clone(),
                    team:foe.team.clone(),pos:foe.pos,hp:foe.hp,max_hp:foe.max_hp,
                    seen_at:self.tick,expires_at:expire,
                }));
                if !self.contacts.contains(&(observer.id,foe.id)){
                    let bearing=angle((foe.pos.y-observer.pos.y)
                        .atan2(foe.pos.x-observer.pos.x)-observer.facing);
                    let direction=if bearing.abs()>2.6{"身后"}
                        else if bearing< -0.45{"左侧"}
                        else if bearing>0.45{"右侧"}else{"前方"};
                    cues.push((observer.id,format!("敌方英雄接近{direction}，距离不足一米")));
                }
            }
        }
        self.contacts=new_contacts;
        for (id,message) in cues {
            self.emit_to(id,Event::new("recon_contact",message,1));
        }
        // Autonomous creeps and towers: deterministic, with line-of-sight attacks.
        let unit_ids:Vec<u64>=self.units.keys().copied().collect();
        for id in unit_ids {
            let unit=match self.units.get(&id){Some(u) if u.hp>0=>u.clone(),_=>continue};
            if unit.kind=="core"{continue;}
            let range=if unit.kind=="creep"{1.55}else{3.5};
            let target=self.find_target(unit.pos,unit.team_idx(),range);
            if let Some(enemy)=target {
                if self.tick>=unit.next_attack {
                    let damage=if unit.kind=="creep"{
                        if self.altar_owner==Some(unit.team_idx()) &&
                           self.tick<self.altar_buff_until {9}else{7}
                    }else{17};
                    self.hit(enemy,damage,None);
                    if let Some(u)=self.units.get_mut(&id){
                        u.next_attack=self.tick+if u.kind=="creep"{27}else{30};
                    }
                }
            }else if unit.kind=="creep"{
                let dir=if unit.team=="blue"{1.0}else{-1.0};
                let end=if unit.team=="blue"{18.8}else{1.2};
                let next=if (unit.pos.x-end).abs()<0.45 {
                    unit.pos.toward(Point{x:end,y:6.0},0.05)
                } else { Point{x:unit.pos.x+dir*0.05,y:unit.pos.y} };
                if free(next) && let Some(u)=self.units.get_mut(&id){u.pos=next;}
            }
        }
        // Central altar capture.
        let holders=[0,1].map(|team|self.players.values().filter(|p|
            p.team_idx()==team&&p.alive()&&p.pos.distance(self.altar)<=1.7).count());
        if holders[0]>0&&holders[1]==0{
            self.altar_progress[0]+=1;self.altar_progress[1]=0;
            if self.altar_progress[0]==100{self.altar_owner=Some(0);
                self.altar_buff_until=self.tick+800;
                self.broadcast(Event::new("altar_claim","蓝方获得祭坛增益",1));}
        }else if holders[1]>0&&holders[0]==0{
            self.altar_progress[1]+=1;self.altar_progress[0]=0;
            if self.altar_progress[1]==100{self.altar_owner=Some(1);
                self.altar_buff_until=self.tick+800;
                self.broadcast(Event::new("altar_claim","红方获得祭坛增益",1));}
        }else{self.altar_progress=[0,0];}
        if self.altar_owner.is_some() && self.tick>=self.altar_buff_until{
            self.altar_owner=None;self.altar_progress=[0,0];self.broadcast(Event::new("altar_lost","祭坛增益结束",2));
        }
        self.units.retain(|_,u|(u.hp>0 || u.kind!="creep") &&
            (u.kind!="creep" || self.tick.saturating_sub(u.born_at)<1800));
        if self.tick>20*60*12 {
            self.finish_reason=Some("timeout".into());
            let blue:i32=self.units.values().filter(|u|u.team=="blue"&&u.kind=="core").map(|u|u.hp).sum();
            let red:i32=self.units.values().filter(|u|u.team=="red"&&u.kind=="core").map(|u|u.hp).sum();
            self.finish(if blue==red{None}else if blue>red{Some("blue")}else{Some("red")});
        }
    }
    pub fn frame(&self,id:u64)->Option<Frame>{
        let me=self.players.get(&id)?.clone();
        let allies=self.players.values().filter(|p|p.id!=id&&p.team==me.team)
            .cloned().collect();
        let enemies=self.known.iter()
            .filter(|((viewer,_),(_,last))|*viewer==id&&last.team!=me.team)
            .map(|(_,(_,last))|last.clone()).collect();
        let units=self.units.values().filter(|u|{
            if u.team==me.team||u.kind=="core"||u.kind.starts_with("tower") {return true;}
            (me.pos.distance(u.pos)<=1.1 ||
               self.known_units.get(&(id,u.id)).is_some_and(|expiry|*expiry>=self.tick))
               &&los(me.pos,u.pos)
        }).cloned().collect();
        let team_index=me.team_idx();
        let cooldowns=me.skills.map(|expiry|
            (expiry.saturating_sub(self.tick) as f64)/20.0);
        let attack_cooldown=(me.next_attack.saturating_sub(self.tick) as f64)/20.0;
        let scan_cooldown=(me.next_scan.saturating_sub(self.tick) as f64)/20.0;
        let scoreboard=if self.phase==MatchPhase::Finished{
            self.players.values().map(|p|ScoreLine{
                id:p.id,name:p.name.clone(),team:p.team.clone(),hero:p.hero.clone(),
                kills:p.kills,deaths:p.deaths,gold:p.gold,level:p.level,
            }).collect()
        }else{Vec::new()};
        Some(Frame{tick:self.tick,phase:self.phase.label().into(),winner:self.winner.clone(),
            finish_reason:self.finish_reason.clone(),scoreboard,
            me,allies,enemies,units,altar:self.altar,
            cooldowns,attack_cooldown,scan_cooldown,
            altar_team:self.altar_owner.map(|t|side(t).into()),
            altar_progress:(self.altar_progress[team_index] as f64/100.0).min(1.0),
            elapsed_seconds:self.tick/20,players_connected:self.connected_count(),
            ready_count:self.players.values().filter(|p|p.ready).count(),
            required_players:self.required_players})
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    fn two()->Arena{
        let mut a=Arena::new();
        a.join(1,"蓝方".into(),"lyra","token1".into()).unwrap();
        a.join(2,"红方".into(),"guardian","token2".into()).unwrap();
        a.command(1,1,Command::Ready).unwrap();
        a.command(2,1,Command::Ready).unwrap();
        assert_eq!(a.phase,MatchPhase::Fighting);
        a
    }
    #[test]
    fn six_player_lobby_and_ready() {
        let mut a=Arena::new();
        for i in 1..=6 {a.join(i,format!("人{i}"),"lyra",format!("token{i}")).unwrap();}
        assert_eq!(a.players.values().filter(|p|p.team=="blue").count(),3);
        assert_eq!(a.players.values().filter(|p|p.team=="red").count(),3);
        assert!(a.join(7,"late".into(),"lyra","token7".into()).is_err());
        for i in 1..=6{a.command(i,1,Command::Ready).unwrap();}
        assert_eq!(a.phase,MatchPhase::Fighting);
    }
    #[test]
    fn occlusion_and_last_known_position() {
        let mut a=two();
        let p=a.players.get_mut(&1).unwrap();p.pos=Point{x:7.6,y:5.5};p.facing=0.0;
        a.players.get_mut(&2).unwrap().pos=Point{x:10.0,y:5.5};
        let echoes=a.command(1,2,Command::Scan).unwrap();
        assert!(!echoes.iter().any(|e|e.kind=="enemy"));
        assert!(a.frame(1).unwrap().enemies.is_empty());
        for _ in 0..48{a.step();}
        a.players.get_mut(&1).unwrap().pos=Point{x:8.0,y:9.0};
        a.players.get_mut(&2).unwrap().pos=Point{x:11.0,y:9.0};
        let e=a.command(1,3,Command::Scan).unwrap();
        assert!(e.iter().any(|h|h.kind=="enemy"));
        let old=a.frame(1).unwrap().enemies[0].pos;
        a.players.get_mut(&2).unwrap().pos=Point{x:13.0,y:9.0};
        assert_eq!(a.frame(1).unwrap().enemies[0].pos,old);
        for _ in 0..71{a.step();}
        assert!(a.frame(1).unwrap().enemies.is_empty());
    }
    #[test]
    fn attacks_and_replay_protection_and_win(){
        let mut a=two();
        assert_eq!(a.command(1,1,Command::Attack),Err(RuleError::InvalidSequence));
        a.players.get_mut(&1).unwrap().pos=Point{x:12.0,y:9.0};
        a.players.get_mut(&2).unwrap().pos=Point{x:13.7,y:9.0};
        assert!(a.command(1,2,Command::Attack).is_ok());
        assert!(a.command(1,3,Command::Attack)==Err(RuleError::RateLimited));
        for u in a.units.values_mut(){if u.kind.starts_with("tower")&&u.team=="red"{u.hp=0;}}
        let core=a.units.values().find(|u|u.kind=="core"&&u.team=="red").unwrap().id;
        a.hit(core,400,Some(1));
        assert_eq!(a.winner,Some("blue".into()));
    }
    #[test]
    fn move_collision_limit_and_shop() {
        let mut a=two();
        a.players.get_mut(&1).unwrap().pos=Point{x:8.0,y:6.0};
        assert_eq!(a.command(1,2,Command::Move{forward:1.0,strafe:0.0}),Err(RuleError::Blocked));
        assert_eq!(a.command(1,3,Command::Move{forward:2.0,strafe:0.0}),Err(RuleError::InvalidInput));
        a.players.get_mut(&1).unwrap().pos=Point{x:2.0,y:9.0};
        a.players.get_mut(&1).unwrap().gold=60;
        assert!(a.command(1,4,Command::Buy{kind:"blade".into()}).is_ok());
        assert_eq!(a.players.get(&1).unwrap().bonus,6);
    }
    #[test]
    fn empty_front_scan_has_no_fake_contacts() {
        let mut a=two();
        let p=a.players.get_mut(&1).unwrap();
        p.pos=Point{x:2.6,y:3.0};p.facing=-PI/2.0;
        let echoes=a.command(1,2,Command::Scan).unwrap();
        assert!(echoes.is_empty(),"an unobstructed skyward scan must be empty");
        assert!(a.frame(1).unwrap().enemies.is_empty());
    }
    #[test]
    fn attacking_is_not_a_free_enemy_radar() {
        let mut a=two();
        a.players.get_mut(&1).unwrap().pos=Point{x:12.0,y:9.0};
        a.players.get_mut(&2).unwrap().pos=Point{x:14.0,y:9.0};
        let old_hp=a.players.get(&2).unwrap().hp;
        a.command(1,2,Command::Attack).unwrap();
        assert_eq!(a.players.get(&2).unwrap().hp,old_hp);
        assert_eq!(a.command(1,3,Command::Attack),Err(RuleError::RateLimited));
        a.command(1,4,Command::Scan).unwrap();
        for _ in 0..16 {a.step();}
        a.command(1,5,Command::Attack).unwrap();
        assert!(a.players.get(&2).unwrap().hp<old_hp);
    }
    #[test]
    fn fast_queue_waits_for_all_six_ready(){
        let mut a=Arena::for_full_team_queue();
        for i in 1..=5{a.join(i,format!("玩家{i}"),"lyra",format!("q{i}")).unwrap();}
        for i in 1..=5{a.command(i,1,Command::Ready).unwrap();}
        assert_eq!(a.phase,MatchPhase::Waiting);
        assert_eq!(a.frame(1).unwrap().required_players,6);
        a.join(6,"最后一人".into(),"guardian","q6".into()).unwrap();
        assert_eq!(a.phase,MatchPhase::Waiting);
        a.command(6,1,Command::Ready).unwrap();
        assert_eq!(a.phase,MatchPhase::Fighting);
    }
    #[test]
    fn team_ping_never_reaches_enemy_queues(){
        let mut a=two();
        a.drain(1);a.drain(2);
        a.command(1,2,Command::Ping{call:"help".into()}).unwrap();
        assert!(a.drain(1).iter().any(|e|e.cue=="team_ping"));
        assert!(!a.drain(2).iter().any(|e|e.cue=="team_ping"));
    }
    #[test]
    fn exact_timeout_tie_has_no_blue_bias(){
        let mut a=two();
        a.tick=20*60*12;
        a.step();
        assert_eq!(a.phase,MatchPhase::Finished);
        assert_eq!(a.winner,None);
        assert_eq!(a.frame(1).unwrap().scoreboard.len(),2);
        assert!(a.drain(1).iter().any(|e|e.cue=="match_end"));
        assert!(a.drain(2).iter().any(|e|e.cue=="match_end"));
    }
    #[test]
    fn waiting_room_reclaims_abandoned_seats_without_slot_collision(){
        let mut a=Arena::new();
        for i in 1..=4{a.join(i,format!("玩家{i}"),"lyra",format!("t{i}")).unwrap();}
        assert_eq!(a.players.get(&1).unwrap().slot,0);
        assert_eq!(a.players.get(&3).unwrap().slot,1);
        a.leave(1);
        for _ in 0..600 {a.step();}
        assert!(!a.players.contains_key(&1));
        a.join(5,"新玩家".into(),"lyra","t5".into()).unwrap();
        assert_eq!(a.players.get(&5).unwrap().slot,0);
        assert_eq!(a.players.get(&3).unwrap().slot,1);
    }
    #[test]
    fn creep_population_is_bounded_in_long_matches(){
        let mut a=two();
        // 3+ minutes of real 20Hz game-time with no forced external cleanup.
        for _ in 0..4000 {a.step();}
        assert!(a.units.values().filter(|u|u.kind=="creep").count()<110);
    }
    #[test]
    fn sonar_disclosure_matches_exact_delivered_echoes(){
        let mut a=two();
        a.players.get_mut(&1).unwrap().pos=Point{x:7.2,y:9.0};
        a.players.get_mut(&1).unwrap().facing=0.0;
        a.players.get_mut(&2).unwrap().pos=Point{x:11.0,y:9.0};
        let returns=a.command(1,2,Command::Scan).unwrap();
        let visible=a.frame(1).unwrap().enemies;
        for enemy in visible {
            assert!(returns.iter().any(|e|e.target_id==Some(enemy.id)));
        }
        assert!(returns.len()<=12);
    }
    #[test]
    fn explicit_lock_hits_only_perceived_targets(){
        let mut a=two();
        a.players.get_mut(&1).unwrap().pos=Point{x:12.0,y:9.0};
        a.players.get_mut(&2).unwrap().pos=Point{x:13.8,y:9.0};
        let old=a.players.get(&2).unwrap().hp;
        a.command(1,2,Command::AttackTarget{target:2}).unwrap();
        assert_eq!(a.players.get(&2).unwrap().hp,old);
        a.command(1,3,Command::Scan).unwrap();
        for _ in 0..16 {a.step();}
        a.command(1,4,Command::AttackTarget{target:2}).unwrap();
        assert!(a.players.get(&2).unwrap().hp<old);
    }
    #[test]
    fn actual_commands_can_destroy_tower_and_core(){
        let mut arena=two();
        let tower=arena.units.values().find(|u|
            u.team=="red"&&u.kind.starts_with("tower")&&u.lane==1).unwrap().id;
        let core=arena.units.values().find(|u|u.team=="red"&&u.kind=="core").unwrap().id;
        let own=arena.units.values().find(|u|u.team=="blue"&&u.kind=="core").unwrap().id;
        arena.units.get_mut(&own).unwrap().hp=100000;
        arena.players.get_mut(&2).unwrap().hp=0;
        let hero=arena.players.get_mut(&1).unwrap();
        hero.pos=Point{x:13.8,y:9.0};
        hero.hp=10000;hero.max_hp=10000;
        let mut seq=2u64;
        for _ in 0..25 {
            arena.command(1,seq,Command::AttackTarget{target:tower}).unwrap();
            seq+=1;
            for _ in 0..16{arena.step();}
            if arena.units.get(&tower).unwrap().hp==0{break;}
        }
        assert_eq!(arena.units.get(&tower).unwrap().hp,0);
        arena.players.get_mut(&1).unwrap().pos=Point{x:18.0,y:6.0};
        for _ in 0..30 {
            arena.command(1,seq,Command::AttackTarget{target:core}).unwrap();
            seq+=1;
            if arena.phase==MatchPhase::Finished{break;}
            for _ in 0..16{arena.step();}
            if arena.phase==MatchPhase::Finished{break;}
        }
        assert_eq!(arena.phase,MatchPhase::Finished);
        assert_eq!(arena.winner,Some("blue".into()));
        assert_eq!(arena.units.get(&core).unwrap().hp,0);
        assert_eq!(arena.frame(1).unwrap().scoreboard.len(),2);
    }
    #[test]
    fn passive_contact_is_audible_and_loses_memory_after_exit(){
        let mut a=two();
        a.drain(1);a.drain(2);
        a.players.get_mut(&1).unwrap().pos=Point{x:12.0,y:9.0};
        a.players.get_mut(&2).unwrap().pos=Point{x:12.7,y:9.0};
        a.step();
        assert!(a.drain(1).iter().any(|e|e.cue=="recon_contact"));
        assert_eq!(a.frame(1).unwrap().enemies.len(),1);
        a.players.get_mut(&2).unwrap().pos=Point{x:16.0,y:9.0};
        for _ in 0..25{a.step();}
        assert!(a.frame(1).unwrap().enemies.is_empty());
    }    #[test]
    fn three_shop_paths_apply_distinct_costs_and_bounded_ranks(){
        let mut a=two();
        {
            let player=a.players.get_mut(&1).unwrap();
            player.gold=500;
            player.pos=Point{x:2.6,y:9.0};
        }
        assert!(a.command(1,2,Command::Buy{kind:"armor".into()}).is_ok());
        assert_eq!(a.players.get(&1).unwrap().armor_rank,1);
        a.hit(1,100,None);
        assert_eq!(a.players.get(&1).unwrap().hp,88);
        assert!(a.command(1,3,Command::Buy{kind:"sonar".into()}).is_ok());
        assert!(a.command(1,4,Command::Buy{kind:"blade".into()}).is_ok());
        let p=a.players.get(&1).unwrap();
        assert_eq!(p.bonus,6);
        assert_eq!(p.armor_rank,1);
        assert_eq!(p.sonar_rank,1);
        assert_eq!(p.gold,290);
        assert_eq!(a.command(1,5,Command::Buy{kind:"forged".into()}),
            Err(RuleError::InvalidInput));
        assert_eq!(a.players.get(&1).unwrap().gold,290);
        for seq in 6..8 {
            a.command(1,seq,Command::Buy{kind:"armor".into()})
                .unwrap_or_else(|_|panic!("armor should upgrade through rank 3"));
        }
        assert_eq!(a.players.get(&1).unwrap().armor_rank,3);
        assert_eq!(a.command(1,8,Command::Buy{kind:"armor".into()}),
            Err(RuleError::InvalidInput));
    }
    #[test]
    fn upgraded_sonar_extends_range_but_does_not_penetrate_walls(){
        let mut a=two();
        a.players.get_mut(&1).unwrap().gold=80;
        a.players.get_mut(&1).unwrap().pos=Point{x:3.0,y:9.0};
        a.players.get_mut(&2).unwrap().pos=Point{x:12.5,y:9.0};
        let baseline=a.command(1,2,Command::Scan).unwrap();
        assert!(!baseline.iter().any(|e|e.kind=="enemy"));
        for _ in 0..48{a.step();}
        a.command(1,3,Command::Buy{kind:"sonar".into()}).unwrap();
        let upgraded=a.command(1,4,Command::Scan).unwrap();
        assert!(upgraded.iter().any(|e|e.kind=="enemy" && e.team.as_deref()==Some("red")));
        assert_eq!(a.players.get(&1).unwrap().next_scan,a.tick+42);
        for _ in 0..42{a.step();}
        a.players.get_mut(&1).unwrap().pos=Point{x:7.6,y:5.5};
        a.players.get_mut(&2).unwrap().pos=Point{x:10.0,y:5.5};
        let blocked=a.command(1,5,Command::Scan).unwrap();
        assert!(!blocked.iter().any(|e|e.kind=="enemy"));
    }
    #[test]
    fn nearby_team_member_receives_shared_lane_experience_without_stealing_last_hit(){
        let mut a=Arena::new();
        a.join(1,"射手".into(),"lyra","s1".into()).unwrap();
        a.join(2,"敌方".into(),"guardian","s2".into()).unwrap();
        a.join(3,"辅助".into(),"harmonia","s3".into()).unwrap();
        for i in 1..=3{a.command(i,1,Command::Ready).unwrap();}
        let creep=a.units.values().find(|u|u.kind=="creep"&&u.team=="red")
            .expect("opening wave has enemies").clone();
        a.units.get_mut(&creep.id).unwrap().hp=1;
        a.players.get_mut(&1).unwrap().pos=creep.pos;
        a.players.get_mut(&3).unwrap().pos=creep.pos;
        a.hit(creep.id,5,Some(1));
        assert_eq!(a.players.get(&1).unwrap().gold,14);
        assert_eq!(a.players.get(&3).unwrap().gold,5);
        assert_eq!(a.players.get(&3).unwrap().xp,10);
        assert_eq!(a.players.get(&2).unwrap().gold,0);
    }

    #[test]
    fn tactical_pings_are_whitelisted_team_only_and_rate_limited(){
        let mut a=two();
        a.drain(1);a.drain(2);
        a.command(1,2,Command::Ping{call:"altar".into()}).unwrap();
        let team=a.drain(1);
        assert!(team.iter().any(|e|e.cue=="team_ping"&&e.text.contains("中央祭坛")));
        assert!(!a.drain(2).iter().any(|e|e.cue=="team_ping"));
        assert_eq!(a.command(1,3,Command::Ping{call:"day".into()}),
            Err(RuleError::RateLimited));
        for _ in 0..40{a.step();}
        assert_eq!(a.command(1,4,Command::Ping{call:"secret-coordinate".into()}),
            Err(RuleError::InvalidInput));
        a.command(1,5,Command::Ping{call:"day".into()}).unwrap();
        assert!(a.drain(1).iter().any(|e|e.text.contains("日线")));
    }

    #[test]
    fn rejected_commands_consume_sequence_and_cannot_be_replayed(){
        let mut a=two();
        assert_eq!(a.command(1,2,Command::Move{forward:2.0,strafe:0.0}),
            Err(RuleError::InvalidInput));
        assert_eq!(a.players.get(&1).unwrap().seq,2);
        assert_eq!(a.command(1,2,Command::Scan),Err(RuleError::InvalidSequence));
        assert_eq!(a.command(1,3,Command::Buy{kind:"not-for-sale".into()}),
            Err(RuleError::InvalidInput));
        assert_eq!(a.command(1,3,Command::Ready),Err(RuleError::InvalidSequence));
        let replay_seq=a.players.get(&1).unwrap().seq;
        assert_eq!(replay_seq,3);
        a.command(1,4,Command::Scan).unwrap();
    }

    #[test]
    fn practice_roster_is_3v3_with_one_human_and_five_unresumable_bots(){
        let mut a=Arena::new();
        a.join(1,"人类".into(),"lyra","human-token".into()).unwrap();
        a.add_practice_bots().unwrap();
        assert_eq!(a.required_players,6);
        assert_eq!(a.players.len(),6);
        assert_eq!(a.players.values().filter(|p|p.bot).count(),5);
        assert_eq!(a.players.values().filter(|p|p.team=="blue").count(),3);
        assert_eq!(a.players.values().filter(|p|p.team=="red").count(),3);
        assert_eq!(a.connected_count(),1);
        assert!(a.player_from_token("").is_none());
        assert!(a.add_practice_bots().is_err());
        assert_eq!(a.phase,MatchPhase::Waiting);
        a.command(1,1,Command::Ready).unwrap();
        assert_eq!(a.phase,MatchPhase::Fighting);
    }
    #[test]
    fn practice_ai_moves_and_uses_authoritative_commands_without_human_inputs(){
        let mut a=Arena::new();
        a.join(1,"人类".into(),"harmonia","human-token".into()).unwrap();
        a.add_practice_bots().unwrap();
        a.command(1,1,Command::Ready).unwrap();
        let bot=1_000_000_000u64;
        let start=a.players.get(&bot).unwrap().pos;
        for _ in 0..320{a.step();}
        let p=a.players.get(&bot).unwrap();
        assert!(p.pos.distance(start)>0.1 || p.seq>0,
            "AI must not be a stationary fake player");
        assert!(a.units.values().any(|u|u.kind=="creep"));
        assert_eq!(a.connected_count(),1);
        a.leave(1);
        assert_eq!(a.connected_count(),0);
    }

    #[test]
    fn disconnected_entire_team_forfeits_after_90_seconds_not_before(){
        let mut a=two();
        for u in a.units.values_mut().filter(|u|u.kind=="core"){
            u.hp=50000;u.max_hp=50000;
        }
        a.leave(2);
        for _ in 0..1799{a.step();}
        assert_eq!(a.phase,MatchPhase::Fighting);
        a.step();
        assert_eq!(a.phase,MatchPhase::Finished);
        assert_eq!(a.winner,Some("blue".into()));
        assert_eq!(a.frame(1).unwrap().finish_reason,Some("forfeit".into()));
        assert!(a.drain(1).iter().any(|e|
            e.cue=="victory" && e.text.contains("九十秒")));
    }
    #[test]
    fn teammate_reconnection_cancels_forfeit_timer(){
        let mut a=two();
        for u in a.units.values_mut().filter(|u|u.kind=="core"){
            u.hp=50000;u.max_hp=50000;
        }
        a.leave(2);
        for _ in 0..1200{a.step();}
        a.join(2,"红方".into(),"guardian","token2".into()).unwrap();
        for _ in 0..800{a.step();}
        assert_eq!(a.phase,MatchPhase::Fighting);
        assert_eq!(a.finish_reason,None);
    }

    #[test]
    fn wall_edge_diffraction_is_coarse_non_targetable_and_never_grants_sight(){
        let mut a=two();
        a.players.get_mut(&1).unwrap().pos=Point{x:7.0,y:5.5};
        a.players.get_mut(&1).unwrap().facing=0.0;
        a.players.get_mut(&2).unwrap().pos=Point{x:10.0,y:5.5};
        let seen=a.command(1,2,Command::Scan).unwrap();
        assert!(!seen.iter().any(|e|e.kind=="enemy"));
        let hints:Vec<&Echo>=seen.iter().filter(|e|e.kind=="indirect").collect();
        assert!(!hints.is_empty(),"wall-edge wave hint should aid navigation");
        assert!(hints.iter().all(|e|e.target_id.is_none() && e.team.is_none()));
        assert!(hints.iter().all(|e|e.distance.fract()==0.0 &&
            e.angle.abs()<=PI/3.0));
        assert!(a.frame(1).unwrap().enemies.is_empty());
        assert!(!a.known.contains_key(&(1,2)));
        for _ in 0..16{a.step();}
        let hp=a.players.get(&2).unwrap().hp;
        a.command(1,3,Command::AttackTarget{target:2}).unwrap();
        assert_eq!(a.players.get(&2).unwrap().hp,hp);
    }

    #[test]
    fn a_practice_match_reaches_a_result_and_bots_engage_towers(){
        let mut a=Arena::new();
        a.join(1,"真人".into(),"lyra","human".into()).unwrap();
        a.add_practice_bots().unwrap();
        a.command(1,1,Command::Ready).unwrap();
        for _ in 0..14_450{
            if a.phase==MatchPhase::Finished{break;}
            a.step();
        }
        assert_eq!(a.phase,MatchPhase::Finished);
        assert_eq!(a.frame(1).unwrap().scoreboard.len(),6);
        assert!(a.units.values().any(|u|
            u.kind.starts_with("tower") && u.hp<u.max_hp),
            "bots should actually damage at least one tower, not just walk");
        assert!(matches!(a.finish_reason.as_deref(),
            Some("core")|Some("timeout")));
    }

}