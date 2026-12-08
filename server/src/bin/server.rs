//! Guest room WebSocket gateway for locally hosted playtests.
//! Room admission is capped at 3 players per team. Not a public production identity service.
use axum::{
    extract::{State, ws::{Message, WebSocket, WebSocketUpgrade}},
    http::{StatusCode, HeaderMap, header},
    response::IntoResponse,
    routing::get,
    Json, Router,
};
use echo_front_authority::online::{Arena, Command, MatchPhase};
use futures_util::{SinkExt, StreamExt};
use serde::Deserialize;
use serde_json::{json, Value};
use std::{collections::BTreeMap, net::SocketAddr, sync::{
    Arc, atomic::{AtomicU64, Ordering},
}};
use tokio::{net::TcpListener, sync::{Mutex, Semaphore}, time::{self, Duration}};
use std::time::Instant;
use uuid::Uuid;

#[derive(Clone)]
struct ServerState {
    rooms:Arc<Mutex<BTreeMap<String,RoomSlot>>>,
    ids:Arc<AtomicU64>,
    slots:Arc<Semaphore>,
}
struct RoomSlot { arena:Arc<Mutex<Arena>>, idle:u32 }
#[derive(Deserialize,Debug)]
#[serde(tag="type",rename_all="snake_case")]
enum ClientMessage {
    Join{name:String,room:String,hero:String,resume_token:Option<String>},
    Ready{seq:u64},Move{seq:u64,forward:f64,strafe:f64},
    Rotate{seq:u64,steps:i32},Scan{seq:u64},
    Attack{seq:u64,target_id:Option<u64>},Skill{seq:u64,slot:usize},
    Buy{seq:u64,kind:Option<String>},Ping{seq:u64,call:Option<String>},
}
fn validate_room(room:&str)->Option<String>{
    if !(3..=28).contains(&room.len()) || !room.chars().all(
        |c|c.is_ascii_alphanumeric() || c=='-' || c=='_') {return None;}
    Some(room.to_lowercase())
}
fn limit_name(name:&str)->String{
    let trimmed=name.trim().chars().filter(|c|!c.is_control())
        .take(22).collect::<String>();
    if trimmed.is_empty() {"匿名英雄".into()}else{trimmed}
}
fn parse_command(message:ClientMessage)->Option<(u64,Command)>{
    match message {
        ClientMessage::Ready{seq}=>Some((seq,Command::Ready)),
        ClientMessage::Move{seq,forward,strafe}=>Some((seq,Command::Move{forward,strafe})),
        ClientMessage::Rotate{seq,steps}=>Some((seq,Command::Rotate{steps})),
        ClientMessage::Scan{seq}=>Some((seq,Command::Scan)),
        ClientMessage::Attack{seq,target_id}=>Some((seq,
            match target_id{Some(id)=>Command::AttackTarget{target:id},None=>Command::Attack})),
        ClientMessage::Skill{seq,slot}=>Some((seq,Command::Skill{slot})),
        ClientMessage::Buy{seq,kind}=>Some((seq,Command::Buy{
            kind:kind.unwrap_or_else(||"blade".into())
        })),
        ClientMessage::Ping{seq,call}=>Some((seq,Command::Ping{
            call:call.unwrap_or_else(||"help".into())
        })),
        ClientMessage::Join{..}=>None,
    }
}
async fn ws_handler(ws:WebSocketUpgrade, State(state):State<ServerState>,
                    headers:HeaderMap)->Result<impl IntoResponse,StatusCode> {
    // Browsers must be explicitly allowlisted. Native clients typically omit Origin.
    if let Some(origin)=headers.get(header::ORIGIN) {
        let origin=origin.to_str().map_err(|_|StatusCode::FORBIDDEN)?;
        let allowed=std::env::var("ECHO_ALLOWED_ORIGINS").unwrap_or_default();
        if !allowed.split(',').any(|entry|!entry.is_empty()&&entry.trim()==origin){
            return Err(StatusCode::FORBIDDEN);
        }
    }
    let permit=state.slots.clone().try_acquire_owned()
        .map_err(|_|StatusCode::SERVICE_UNAVAILABLE)?;
    Ok(ws.max_message_size(4096).on_upgrade(move|stream|async move{
        let _permit=permit;
        connection(stream,state).await;
    }))
}
async fn send_json(write:&mut futures_util::stream::SplitSink<WebSocket,Message>,
                    obj:Value)->Result<(),()> {
    write.send(Message::Text(obj.to_string().into())).await.map_err(|_|())
}
async fn connection(stream:WebSocket,state:ServerState){
    let (mut write,mut read)=stream.split();
    let first=match time::timeout(Duration::from_secs(10),read.next()).await {
        Ok(Some(Ok(Message::Text(s))))=>s.to_string(),
        _=>return,
    };
    let ClientMessage::Join{name,room,hero,resume_token}=(
        match serde_json::from_str::<ClientMessage>(&first){
            Ok(x)=>x,Err(_)=>{
                let _=send_json(&mut write,json!({"type":"error",
                    "message":"请先发送合法 join 消息"})).await;return;
            }
        }
    )else{
        let _=send_json(&mut write,json!({"type":"error",
            "message":"首条消息必须为 join"})).await;return;
    };
    let Some(requested)=validate_room(&room) else {
        let _=send_json(&mut write,json!({"type":"error",
            "message":"房间号必须为3至28位字母、数字、短横线或下划线"})).await;
        return;
    };
    let candidate={
        let mut rooms=state.rooms.lock().await;
        let mut actual_room=requested.clone();
        if requested=="practice"{
            actual_room=format!("practice-{}",Uuid::new_v4().simple()
                .to_string().chars().take(12).collect::<String>());
        }
        if requested=="quick"{
            for (name,slot) in rooms.iter(){
                if !name.starts_with("quick-"){continue;}
                let match_state=slot.arena.lock().await;
                if match_state.phase==MatchPhase::Waiting &&
                    match_state.players.len()<6 &&
                    match_state.players.values().all(|p|p.connected){
                    actual_room=name.clone();
                    break;
                }
            }
            if actual_room=="quick" {
                actual_room=format!("quick-{}",Uuid::new_v4().simple()
                    .to_string().chars().take(12).collect::<String>());
            }
        }
        if !rooms.contains_key(&actual_room)&&rooms.len()>=128{
            None
        }else{
            let is_fast=actual_room.starts_with("quick-")||
                actual_room.starts_with("practice-");
            let arena=rooms.entry(actual_room.clone()).or_insert_with(||RoomSlot{
                arena:Arc::new(Mutex::new(if is_fast{
                    Arena::for_full_team_queue()
                }else{Arena::new()})),idle:0
            }).arena.clone();
            Some((actual_room,arena))
        }
    };
    let Some((room,arena))=candidate else {
        let _=send_json(&mut write,json!({"type":"error",
            "message":"房间已达到开发服务器容量上限"})).await;
        return;
    };
    let result={
        let mut arena=arena.lock().await;
        let incoming=resume_token.unwrap_or_default();
        let existing=arena.player_from_token(&incoming);
        let id=existing.unwrap_or_else(||state.ids.fetch_add(1,Ordering::SeqCst));
        let token=if existing.is_some() {incoming}else{Uuid::new_v4().to_string()};
        let result=arena.join(id,limit_name(&name),&hero,token.clone());
        // A newly created private practice room gets exactly five server-
        // controlled occupants. Reconnection never regenerates AI seats.
        if result.is_ok()&&room.starts_with("practice-")&&
            arena.players.len()==1 {
            arena.add_practice_bots()
                .expect("a single human in a fresh practice arena");
        }
        let last_seq=arena.players.get(&id).map(|p|p.seq).unwrap_or(0);
        (id,token,result,last_seq)
    };
    let (id,token,join_result,last_seq)=result;
    let (team,slot)=match join_result {
        Ok(x)=>x,Err(message)=>{
            let _=send_json(&mut write,json!({"type":"error","message":message})).await;
            return;
        }
    };
    if send_json(&mut write,json!({
        "type":"welcome","player_id":id,"team":team,"slot":slot,
        "room":room,"resume_token":token,"protocol":1,"last_seq":last_seq,
        "message":"已进入共鸣战线，选择准备后等待对手"
    })).await.is_err(){arena.lock().await.leave(id);return;}
    let mut next=time::interval(Duration::from_millis(200));
    let mut command_window=Instant::now();
    let mut command_count=0u32;
    let mut abuse=0u32;
    loop{
        tokio::select!{
            item=read.next()=>{
                let packet=match item{
                    Some(Ok(Message::Close(_)))|None|Some(Err(_))=>break,
                    Some(Ok(packet))=>packet,
                };
                // Count every non-close frame, including malformed text, binary
                // and control frames, before choosing any protocol parser.
                // This prevents a socket from bypassing quotas with binary floods.
                if command_window.elapsed()>=Duration::from_secs(1){
                    command_window=Instant::now();command_count=0;abuse=0;
                }
                command_count+=1;
                if command_count>24 {
                    abuse+=1;
                    if abuse>10 {break;}
                    if send_json(&mut write,json!({"type":"error",
                        "message":"操作频率过高，请降低请求速度"})).await.is_err(){break;}
                    continue;
                }
                let message=match packet{
                    Message::Text(data)=>data,
                    _=>continue,
                };
                let parsed:ClientMessage=match serde_json::from_str(&message){
                    Ok(p)=>p,Err(_)=>{
                        if send_json(&mut write,json!({"type":"error",
                            "message":"输入协议解析失败"})).await.is_err(){break;}
                        continue;
                    }
                };
                let Some((seq,cmd))=parse_command(parsed) else{
                    if send_json(&mut write,json!({"type":"error",
                        "message":"本连接已经加入房间，不可重复 join"})).await.is_err(){break;}
                    continue;
                };
                let is_scan=matches!(cmd,Command::Scan);
                let result={arena.lock().await.command(id,seq,cmd)};
                match result{
                    Ok(echoes)=>{
                        if is_scan&&send_json(&mut write,
                            json!({"type":"echoes","seq":seq,"returns":echoes})).await.is_err(){break;}
                    }
                    Err(err)=>{
                        if send_json(&mut write,json!({"type":"error",
                            "message":err.as_str()})).await.is_err(){break;}
                    }
                }
            }
            _=next.tick()=>{
                let (frame,events)={
                    let mut a=arena.lock().await;
                    (a.frame(id),a.drain(id))
                };
                if let Some(frame)=frame
                    && send_json(&mut write,json!({"type":"frame",
                        "data":frame})).await.is_err(){break;}
                let mut failure=false;
                for event in events{
                    if send_json(&mut write,json!({"type":"event",
                        "data":event})).await.is_err(){failure=true;break;}
                }
                if failure{break;}
            }
        }
    }
    arena.lock().await.leave(id);
}
/// An unoccupied waiting room must keep its lease clock moving.
fn advance_room(idle:&mut u32,arena:&mut Arena){
    if arena.connected_count()==0 {
        *idle=idle.saturating_add(1);
        if arena.phase==MatchPhase::Waiting{arena.step();}
    }else{
        *idle=0;
        arena.step();
    }
}
#[tokio::main]
async fn main()->Result<(),Box<dyn std::error::Error>>{
    let port=std::env::var("ECHO_PORT").unwrap_or_else(|_|"3000".into())
        .parse::<u16>()?;
    let state=ServerState{
        rooms:Arc::new(Mutex::new(BTreeMap::new())),
        ids:Arc::new(AtomicU64::new(1)),
        slots:Arc::new(Semaphore::new(512)),
    };
    // A single 20Hz ticker owns all room mutations. Empty rooms expire after 10min.
    let update=state.clone();
    tokio::spawn(async move{
        let mut tick=time::interval(Duration::from_millis(50));
        loop {
            tick.tick().await;
            let mut rooms=update.rooms.lock().await;
            for entry in rooms.values_mut(){
                let mut arena=entry.arena.lock().await;
                advance_room(&mut entry.idle,&mut arena);
            }
            rooms.retain(|_,r|r.idle<12000);
        }
    });
    let app=Router::new()
        .route("/health",get(||async{(StatusCode::OK,Json(json!({
            "status":"ok","game":"ECHO FRONT","protocol":1
        })))}))
        .route("/ws",get(ws_handler))
        .with_state(state);
    let host=std::env::var("ECHO_HOST").unwrap_or_else(|_|"127.0.0.1".into());
    let address:SocketAddr=format!("{host}:{port}").parse()?;
    let listener=TcpListener::bind(address).await?;
    println!("ECHO FRONT guest server on {address}; for LAN use ECHO_HOST=0.0.0.0; never expose directly to internet.");
    axum::serve(listener,app).await?;
    Ok(())
}
#[cfg(test)]
mod tests{
    use super::*;
    #[test]
    fn input_protocol_validation(){
        assert_eq!(validate_room("A_room-7"),Some("a_room-7".into()));
        assert!(validate_room("../secrets").is_none());
        let p:ClientMessage=serde_json::from_str(
            r#"{"type":"move","seq":10,"forward":1,"strafe":0}"#).unwrap();
        assert!(matches!(parse_command(p),Some((10,Command::Move{..}))));
        assert_eq!(limit_name("\n  \u{0}测试  "), "测试");
    }
    #[test]
    fn empty_waiting_lobby_still_reclaims_abandoned_seats(){
        let mut a=Arena::new();
        a.join(7,"离线玩家".into(),"lyra","token7".into()).unwrap();
        a.leave(7);
        let mut idle=0;
        for _ in 0..600 {advance_room(&mut idle,&mut a);}
        assert_eq!(idle,600);
        assert!(a.players.is_empty());
    }
    #[test]
    fn no_connected_players_does_not_auto_finish_a_started_match(){
        let mut a=Arena::new();
        a.join(1,"蓝方".into(),"lyra","token1".into()).unwrap();
        a.join(2,"红方".into(),"lyra","token2".into()).unwrap();
        a.command(1,1,Command::Ready).unwrap();
        a.command(2,1,Command::Ready).unwrap();
        a.leave(1);a.leave(2);
        let original=a.tick;let mut idle=0;
        for _ in 0..100{advance_room(&mut idle,&mut a);}
        assert_eq!(idle,100);
        assert_eq!(a.tick,original);
    }
}
