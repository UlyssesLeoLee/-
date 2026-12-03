# 技术架构与联机系统设计

## 模块结构
Flutter（主界面/无障碍/触觉/本地状态呈现）→ 输入动作服务 → 游戏模拟或WebSocket权威服务器；AcousticScene（几何、LOS、反射、距离和扇区）独立于音频播放器；GameAudio负责PCM WAV加载、空间声像、TTS回退；GameWorld为单机确定性规则。未来服务端用Rust（Tokio/Axum/Serde），客户端禁止拥有未侦察敌军的坐标。

```mermaid
flowchart TD
  UI[Flutter Semantics / Controls] --> Input[Input Actions]
  Input --> Local[Offline GameWorld]
  Input --> WS[Authoritative WS for 3v3]
  WS --> Sim[Rust Fixed Tick Simulation]
  Sim --> Visibility[Server-Side Acoustic Visibility]
  Visibility --> Snapshot[Filtered Snapshots and Acoustic Events]
  Local --> Renderer[UI and Sound Renderer]
  Snapshot --> Renderer
  Renderer --> Audio[PCM WAV / Spatial Pan / TTS / Haptics]
```

## 联机协议（拟实现）
ClientHello {protocol_version, auth_token, locale, accessibility_profile};
QueueJoin {mode, region, party_id}; HeroPick {hero_id}; InputFrame {match_id, seq, client_tick, move_x, move_y, facing, action, target_id}; AudioScan {scan_id, heading}; ClientAck {server_tick}; Ping{kind}; Resume{resume_token,last_ack}; Report{category,subject_id};
ServerMatchFound {match_id,team,slot}; Snapshot {server_tick,self,allies,detected_enemies,objectives,seq_ack}; AcousticReturn {scan_id,kind,relative_angle,distance_bin,delay_ms}; Event {event_id,priority,source_visibility,kind}; Result {winner,stats}; ResumeState {snapshot,replay_window}.
所有请求携带单调seq，服务器重复包幂等；Client提交输入不提交伤害/命中/隐藏目标位置。服务器固定20Hz模拟，视距/技能/LOS/伤害/塔仇恨/经济/胜负在服务端唯一裁决。每客户端只订阅己方已知目标，按视野过滤状态，扫描中服务端返回可合法侦测的回声结果。

## 数据设计
accounts(account_id, created_at, locale, accessibility_settings, deleted_at);
heroes(hero_id, role, stats_version);
matches(match_id, rules_version, region, created_at, ended_at, winner_team);
participants(match_id, account_id, team, hero_id, mmr_delta, stats);
events(match_id, tick, event_id, event_type, payload_hash)以脱敏形式做回放;
reports(report_id, reporter, target, category, created_at, status);
matchmaking_tickets(ticket_id, account_id, team_size, region, mmr, expires_at);
friendships(source_id,target_id,status);
bans(account_id,reason,expires_at).
严格区分公开战绩与敏感设置；无障碍偏好无需收集医学信息。回放文件按保留政策自动删除。

## 算法与公平
- 公平视野：主动声波范围9，扇区120度，墙挡住直接探测。未来可用材质吸收、一次反射、绕射，但必须服务端模型一致。
- 输入防作弊：服务端校验移动速度/碰撞/距离/技能冷却/经济来源、签名与序列号；限制探测频率及连接速率。
- 预测：自机移动可本地预测，服务端定期纠正。其他角色插值；重要技能必须有可理解的预警。
- 并发：每比赛单线程决定性tick，外部房间服务只负责路由和存储。20Hz服务器tick不等于设备音频渲染频率。
- 断线：30秒内可用短期恢复令牌恢复，断线玩家进入原地保护/AI托管策略须经过公平性审查；不得使用旧视野推断敌方位置。
- 音频网络：不传PCM；传合法声学事件（类型/相对角/距离档/延时），本地音效生成，跨设备一致性由规则版本锁定。

## 部署架构
Flutter APK/iOS/Web客户端；边缘入口TLS/WSS；Rust Matchmaker、Session Gateway、Room Workers；PostgreSQL保存账号/战绩；Redis仅匹配队列/短期票据；对象存储保存脱敏回放。可观测性：队列等待时间、P50/P95输入延时、音效丢失、扫描作弊拒绝、音频初始化失败、断线率、对局时长。灰度按协议版本与规则版本隔离。

## 已实现与未实现边界
现有Flutter离线GameWorld和AcousticScene，另有Flutter联机大厅及WebSocket通信层；Rust `online.rs` + `server.rs` 实际提供本机访客房间、20Hz权威模拟、个性化快照与声波、基本序列/冷却安全校验、同进程断线重连。账号、匹配服务、战绩持久化、聊天和灰度部署为未来正式服务目标，不得描述为已经上线。优先顺序是音频/盲测→单机规则稳定→本地局域网3v3服务器→公网联机/安全/压测。
