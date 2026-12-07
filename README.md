# 共鸣战线 · ECHO FRONT

**Audio-first MOBA for blind and low-vision players.** Flutter online guest 3v3 rooms + offline training, original acoustic cues and a server-authoritative Rust simulation.

## V0.6: Full 3v3 solo practice with authoritative AI

- Launch the Rust server and choose **单人练习 3v3** in the Flutter lobby. The server creates a private practice room and fills the other five slots with deterministic AI; ready once to begin. Unlike quick matchmaking, solo practice requires no other players.
- Bots follow both lanes, use the same wall-aware sonar and authoritative combat/cooldown rules, and may push towers and cores. All victory/defeat and scoreboard outcomes use the same match engine. Real players never receive hidden AI enemy coordinates from frames.
- Disconnected human teams forfeit after 90 seconds if an opponent remains online; reconnecting cancels the countdown. Practice matches are exempt. The final spoken result distinguishes core destruction, disconnection forfeiture, and time-limit judgment.
- Practice rooms have no ranked rewards, persistent accounts or remote bot identities; full 3v3 practice is for playability and regression testing, not production matchmaking.
- End-to-end tests assert a solo player enters an actual six-seat match, the AI moves, server snapshots hide opponents and acoustic scanning works.

## V0.5.1: three-round adversarial audit hardening

- **Round 1 — server trust and lifecycle:** pending rooms continue aging when every socket disconnects, so a stale seat can be reclaimed after 30 seconds; malformed protocol messages now count toward per-socket rate limits, and failed valid commands consume their sequence IDs to prohibit replay.
- **Round 2 — blind-first audio:** actual server-confirmed movement and turning trigger bounded footsteps / turn cues; urgent death/base warnings invalidate pending sonar narration; waiting-room controls no longer falsely announce movement or simulate a valid scan in known cooldown.
- **Round 3 — regression gates:** Rust arena and gateway tests, real WebSocket replay/invalid-protocol tests, and deterministic Dart audio-gating tests added. Each claim is conditional on the corresponding successful GitHub Actions run.
- **Release caveat:** browser Origin allowlisting and guest-room throttling are not production identity or anti-abuse. 3D binaural/HRTF and real blind-user listening evaluations are still pending.

See [V0.5.1 adversarial findings](docs/V0.5.1_adversarial_audit.md) for audit status and remaining risks.

## V0.5: tactical loadouts, perceptual target selection and team strategy

- **Three equipment paths (max. three tiers per path):** 战弦 / Blade costs 60 gold and adds +6 basic-attack damage per tier; 共鸣护甲 / Armor costs 70 and mitigates 8% incoming damage per tier; 谐波棱镜 / Sonar costs 80 and expands active acoustic range by 1m and shortens scan cooldown by 0.3s per tier. All changes are server-authoritative and purchases require returning to base. Sound occlusion still applies at every sonar tier.
- **Shared lane economy:** A nearby allied hero (within 4m) earns assist income and XP when another ally last-hits a creep or tower. The last-hit hero retains the full primary reward.
- **Audio tactical pings:** Five whitelisted team-only calls (request help / push day lane / push moon lane / assemble at altar / defend base), individually rate limited to one every 2 seconds. The game uses its existing original team-ping sound.
- **Acoustic target lock is truly usable:** After active scan, keyboard F or the accessible target-cycle button selects from received **enemy** echoes. The echo now carries the unit's team, preventing the UI from using stale frames or targeting allies. J or the basic-attack button sends the selected ID and Rust rechecks LOS, range, and sonar visibility.
- **Adversarial coverage:** shop inventory caps/invalid inputs and costs, mitigation, longer sonar and wall obstruction, nearby ally rewards, ping permissions and rate limits. Testing remains a developer-playtest requirement, not proof of real-world full-blind accessibility.

See [V0.5 tactics and review](docs/V0.5_design_review.md) for engineering gates and remaining release risks.

## V0.4: red-team hardening + audio-first playable beta

- **Six-player quick queue**: choose `快速匹配 3v3`; server routes six guests into one room, balances 3-versus-3, and waits for everyone to ready. Direct room codes still allow 1v1 playtesting.
- **Fair sonar**: every scan, including empty air, produces a response; acoustic events are prioritized before visibility is granted. Heroes behind walls stay hidden. Attacking without detection is not a free radar, and missed attacks consume cooldown.
- **Manual tactical target lock**: scan, select a detected unit using `F` / `切换锁定目标`, then use `J` / basic attack. All selected IDs, line-of-sight and range are revalidated by the Rust authority.
- **Screen-reader first**: talk-to-move / tap-to-stop navigation, immediate pulse, spoken spatial directions and stale target ages, team-only pings, critical core/tower alarms, a five-step in-room spoken tutorial and six-level guided offline missions.
- **Sound accessibility controls**: 51 original cues in an in-game listening gallery; adjustable master audio and speech rate, default speech-on with TalkBack/VoiceOver semantics. The sounds still need professional human identification testing.
- **Deterministic battle end**: win/lose/tie without blue-side bias, results include public kills/deaths/level, cooldown data included in filtered server frame, creep and abandoned waiting-seat lifecycle capped.
- **Network safety for playtests**: default localhost binding, explicit opt-in for LAN, browser Origin allowlist, 512-session global ceiling and 24 commands/sec per socket. It is not hardened for open internet production.
- **Automated red-team gates**: six-client real WebSocket queue/ready/start/sonar and reconnection, Rust tests for radar exploit, obstruction, last-seen precision, full match objective loop, tie, team privacy and memory limits, Flutter widget tests, WAV validation, Android/Web/Linux builds.

See [V0.4 red-team acceptance gate](docs/V0.4_acceptance.md) for checked scope and the non-negotiable real-blind-device release blockers.

## V0.3: locally hosted online matches

The **联机大厅** button on the existing Flutter home screen now opens a full online lobby: enter a WebSocket server URL and room code, select one of three hero roles, join as a guest, press Ready, and play a server-driven 1v1–3v3 tactical MOBA (two lanes, active sonar, wall occlusion, minions, towers, health, leveling, shop, altar, base win). Run `cargo run --manifest-path server/Cargo.toml --bin echo-front-server` to serve `ws://127.0.0.1:3000/ws`. Android emulator uses `ws://10.0.2.2:3000/ws`; phones require a reachable LAN host or a properly secured WSS endpoint. See [online guide](docs/online_setup.md).

The gateway is guest-only for local playtests: no accounts, production matchmaking or persistent ranking, and no external production deployment. The Rust server exclusively adjudicates hidden-unit visibility and combat.

### Playable local vertical slice

- 20 x 12 tactical arena; two lanes; waves and tower/core objectives; central altar, enemy hero AI, levels, gold and upgrade purchase.
- Sonic pulse scans the forward 120-degree cone, with raycast occlusion. A unit behind stone is not revealed. Delay represents virtual game distance; stereo pan conveys bearing, with semantic text fallback.
- Move, strafe, rotate, attack, three skills, report status, capture altar, push towers, destroy enemy core; death/respawn.
- Large labeled Flutter controls, keyboard fallback, on-demand spoken status, haptics and high contrast top-down map. Enemy locations only show after a valid acoustic detection.
- 51 **original deterministic sounds**, individually generated as PCM WAV with a verified manifest and hashes. No unknown third-party audio clips.
- CI checks audio, Dart logic and widget tests; packages Android debug APK and web build as downloadable Actions artifacts.

### Build locally

Requires Python 3.10+ and a supported Flutter SDK (Dart >=3.11).

```bash
python3 tools/generate_audio.py
python3 tools/generate_audio.py --check
flutter create --platforms=android,web --project-name echo_front .
python3 tools/configure_android_debug.py  # debug APK permits local ws:// only
flutter pub get
flutter analyze
flutter test
flutter run
# or
flutter build apk --debug
```

Because platform scaffolding is intentionally generated, this repository keeps authored source code separate from SDK-generated templates. The included GitHub Actions workflow performs the full sequence and uploads the APK, web build and audio pack.

### Input map

In online mode W/S toggle forward/back movement, A/D toggle strafe; press again or Escape to stop; Q/E rotate; Space sonar; F lock target; J basic attack; P tactical ping panel; H request help; K sonic arrow; L shield; O echo storm; I status report; B purchase blade; choose armor/sonar from on-screen shop at base. All actions have named on-screen buttons intended for TalkBack and VoiceOver standard focus navigation.

### Docs

- [Gameplay and systems](docs/game_design.md)
- [Requirements and acceptance criteria](docs/requirements.md)
- [System and online architecture](docs/architecture.md)
- [Rust authority rule core](server/README.md)
- [Online room setup and protocol](docs/online_setup.md)
- [Complete audio plan and verification](docs/audio_design.md)
- [Test matrix / remaining gates](docs/test_plan.md)

### Important scope disclosure

This is a working **offline prototype and self-hosted guest 1v1–3v3 online playtest**, not a released commercial live service. Persistent accounts, MMR matchmaking, voice chat, security operations, production audio mastering, iOS signing and blind-player usability validation remain explicit follow-on gates. Audio assets are complete for the 51 defined v0.2 sound events, not for hypothetical future heroes or modes. No playable build is claimed until the CI artifacts actually pass.
