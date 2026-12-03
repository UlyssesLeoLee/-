# 共鸣战线 · ECHO FRONT

**Audio-first MOBA for blind and low-vision players.** Flutter playable 2-lane tactical combat prototype, original synthesized acoustic cues and a deterministic acoustic occlusion engine.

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
flutter pub get
flutter analyze
flutter test
flutter run
# or
flutter build apk --debug
```

Because platform scaffolding is intentionally generated, this repository keeps authored source code separate from SDK-generated templates. The included GitHub Actions workflow performs the full sequence and uploads the APK, web build and audio pack.

### Input map

W/S move forward/back; A/D strafe; Q/E rotate; Space ping; J basic attack; K sonic arrow; L shield; O echo storm; I status report; B upgrade at base. All actions have named on-screen buttons intended for TalkBack and VoiceOver standard focus navigation.

### Docs

- [Gameplay and systems](docs/game_design.md)
- [Requirements and acceptance criteria](docs/requirements.md)
- [System and online architecture](docs/architecture.md)
- [Rust authority rule core](server/README.md)
- [Complete audio plan and verification](docs/audio_design.md)
- [Test matrix / remaining gates](docs/test_plan.md)

### Important scope disclosure

This is a working **offline single-player MOBA vertical slice**, not a released 3v3 online service. Matchmaking, real-time authoritative 3v3, live voice chat, anti-cheat operations, production audio mastering, iOS signing and blind-player usability validation remain explicit follow-on gates. Audio assets are complete for the 51 defined v0.2 sound events, not for hypothetical future heroes or modes. No playable build is claimed until the CI artifacts actually pass.
