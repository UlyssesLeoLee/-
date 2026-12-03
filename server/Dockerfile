FROM rust:1.100-bookworm AS builder
WORKDIR /src
COPY Cargo.toml Cargo.toml
COPY src src
RUN cargo build --release --bin echo-front-server

FROM debian:bookworm-slim
RUN useradd --create-home --uid 10001 game
USER game
COPY --from=builder /src/target/release/echo-front-server /usr/local/bin/echo-front-server
EXPOSE 3000
ENTRYPOINT ["/usr/local/bin/echo-front-server"]
