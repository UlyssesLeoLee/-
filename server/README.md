# Rust authoritative rule core (not yet a hosted 3v3 server)

This self-contained Rust 2024 library implements six-player team slots, replay-safe sequential input, movement speed and collision limits, combat range/cooldown validation, 120-degree sonar scan with wall occlusion, server-only visibility state and filtered snapshots.

```bash
cd server
cargo test
cargo clippy --all-targets
```

No HTTP/WebSocket gateway, authentication, matchmaking, persistence, client integration, authoritative tower simulation or full 3v3 synchronized game loop has been shipped yet. These must be implemented and integration-tested before claiming real online play. The Rust match core is intentionally not trusted to the Flutter offline simulator; the authoritative server should eventually own the common rules and Flutter should only render allowed snapshots. The current two implementations are parallel prototypes, not a finalized shared rules package.
