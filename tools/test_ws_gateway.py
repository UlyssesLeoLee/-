#!/usr/bin/env python3
"""Dependency-free WebSocket handshake and real two-player room integration test."""
from __future__ import annotations
import argparse
import base64
import hashlib
import json
import os
import socket
import struct
import time
import urllib.request

class Client:
    def __init__(self, port: int):
        self.s = socket.create_connection(("127.0.0.1", port), timeout=5)
        self.s.settimeout(8)
        key = base64.b64encode(os.urandom(16)).decode()
        request = (
            "GET /ws HTTP/1.1\r\nHost: 127.0.0.1:%d\r\n"
            "Upgrade: websocket\r\nConnection: Upgrade\r\n"
            "Sec-WebSocket-Version: 13\r\nSec-WebSocket-Key: %s\r\n\r\n"
            % (port, key)
        )
        self.s.sendall(request.encode("ascii"))
        self.reader = self.s.makefile("rb")
        status = self.reader.readline().decode()
        assert "101" in status, status
        headers = {}
        while True:
            line = self.reader.readline().decode("latin-1").strip()
            if not line:
                break
            k, _, v = line.partition(":")
            headers[k.lower()] = v.strip()
        expected = base64.b64encode(hashlib.sha1(
            (key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()
        ).digest()).decode()
        assert headers.get("sec-websocket-accept") == expected
    def send(self, payload: dict):
        data = json.dumps(payload, ensure_ascii=False).encode()
        mask = os.urandom(4)
        header = bytearray([0x81])
        if len(data) < 126:
            header.append(len(data) | 0x80)
        elif len(data) <= 65535:
            header.extend((0xFE, *struct.pack("!H", len(data))))
        else:
            header.append(0xFF)
            header.extend(struct.pack("!Q", len(data)))
        header.extend(mask)
        self.s.sendall(bytes(header) + bytes(v ^ mask[i % 4]
                            for i, v in enumerate(data)))
    def send_binary(self, data=b'ignored'):
        mask = os.urandom(4)
        assert len(data) < 126
        self.s.sendall(bytes([0x82, len(data) | 0x80]) + mask +
                       bytes(v ^ mask[i % 4] for i, v in enumerate(data)))
    def recv(self):
        first, second = self.reader.read(2)
        opcode = first & 0x0F
        n = second & 0x7F
        if n == 126:
            n = struct.unpack("!H", self.reader.read(2))[0]
        elif n == 127:
            n = struct.unpack("!Q", self.reader.read(8))[0]
        if second & 0x80:
            mask = self.reader.read(4)
            body = bytes(x ^ mask[i % 4]
                         for i, x in enumerate(self.reader.read(n)))
        else:
            body = self.reader.read(n)
        if opcode == 8:
            raise ConnectionError("server closed connection")
        if opcode != 1:
            return {}
        return json.loads(body)
    def until(self, typ: str, cond=lambda p: True, timeout=7):
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            packet = self.recv()
            if packet.get("type") == "error":
                raise AssertionError("unexpected server error: " + str(packet))
            if packet.get("type") == typ and cond(packet):
                return packet
        raise TimeoutError(typ)
    def close(self):
        try:
            self.s.sendall(bytes([0x88, 0x80, 0, 0, 0, 0]))
        except OSError:
            pass
        self.reader.close()
        self.s.close()

def main(port):
    health = json.load(urllib.request.urlopen(
        "http://127.0.0.1:%d/health" % port, timeout=5))
    assert health["status"] == "ok"
    a = Client(port)
    b = Client(port)
    try:
        a.send({"type": "join", "name": "测试甲", "room": "integration-42",
                "hero": "lyra", "resume_token": None})
        w1 = a.until("welcome")
        b.send({"type": "join", "name": "测试乙", "room": "integration-42",
                "hero": "guardian", "resume_token": None})
        w2 = b.until("welcome")
        assert w1["team"] != w2["team"]
        assert w1["player_id"] != w2["player_id"]
        f = a.until("frame")
        assert f["data"]["enemies"] == [], "live enemy positions leaked without scan"
        a.send({"type": "ready", "seq": 1})
        b.send({"type": "ready", "seq": 1})
        a.until("frame", lambda p: p["data"]["phase"] == "fighting")
        b.until("frame", lambda p: p["data"]["phase"] == "fighting")
        # Turn into an empty forward scan. Empty returns must still be acknowledged.
        for seq in (2, 3, 4):
            a.send({"type": "rotate", "seq": seq, "steps": -1})
        a.send({"type": "scan", "seq": 5})
        empty = a.until("echoes")
        assert empty["seq"] == 5
        assert empty["returns"] == [], "empty sonar must be an explicit acknowledgment"
        # Same seq is not replayable, even though message type differs.
        a.send({"type": "attack", "seq": 5})
        err = None
        for _ in range(8):
            p = a.recv()
            if p.get("type") == "error":
                err = p
                break
        assert err and ("重复" in err["message"]), err
        old_id = w1["player_id"]
        token = w1["resume_token"]
        a.close()
        time.sleep(.4)
        a2 = Client(port)
        try:
            a2.send({"type": "join", "name": "测试甲", "room": "integration-42",
                     "hero": "lyra", "resume_token": token})
            new = a2.until("welcome")
            assert new["player_id"] == old_id
            assert new["resume_token"] == token
            assert new["last_seq"] >= 5
            a2.until("frame")
        finally:
            a2.close()
        # Full six-player queue is a separate match, never starts prematurely.
        quick = [Client(port) for _ in range(6)]
        try:
            joins = []
            for index, client in enumerate(quick):
                client.send({"type": "join", "room": "quick",
                    "name": "快速玩家"+str(index), "hero": "lyra",
                    "resume_token": None})
                joins.append(client.until("welcome"))
            assert len({item["room"] for item in joins}) == 1, joins
            assert joins[0]["room"].startswith("quick-"), joins
            assert sorted(x["team"] for x in joins) == ["blue"]*3+["red"]*3
            for client in quick[:-1]:
                client.send({"type": "ready", "seq": 1})
            waiting = quick[0].until("frame",lambda p:p["data"]["ready_count"]==5)
            assert waiting["data"]["phase"] == "waiting"
            assert waiting["data"]["required_players"] == 6
            quick[-1].send({"type": "ready", "seq": 1})
            for client in quick:
                client.until("frame",lambda p:p["data"]["phase"]=="fighting")
            quick[0].send({"type": "scan", "seq": 2})
            quick[0].until("echoes")
            print("PASS: actual six-player quick queue, two teams, all-ready gate, battle sonar")
        finally:
            for client in quick:
                try:
                    client.close()
                except OSError:
                    pass
        # Solo practice is a real 3v3 with five deterministic server AI seats.
        practice=Client(port)
        try:
            practice.send({"type":"join","room":"practice",
                "name":"练习真人","hero":"harmonia","resume_token":None})
            welcome=practice.until("welcome")
            assert welcome["room"].startswith("practice-"), welcome
            waiting=practice.until("frame",
                lambda packet: packet["data"]["ready_count"]==5)
            data=waiting["data"]
            assert data["required_players"]==6
            assert data["players_connected"]==1
            assert len(data["allies"])==2
            assert all(p["bot"] for p in data["allies"])
            assert data["enemies"]==[], "AI enemy coordinates must not leak"
            initial={x["id"]:(x["pos"]["x"],x["pos"]["y"])
                     for x in data["allies"]}
            practice.send({"type":"ready","seq":1})
            started=practice.until("frame",
                lambda packet: packet["data"]["phase"]=="fighting")
            moved=practice.until("frame",
                lambda packet: packet["data"]["tick"]>=25 and
                any((p["pos"]["x"],p["pos"]["y"])!=initial[p["id"]]
                    for p in packet["data"]["allies"]),timeout=8)
            assert moved["data"]["players_connected"]==1
            practice.send({"type":"scan","seq":2})
            practice.until("echoes")
            print("PASS: solo practice is a real match with 5 autonomous AI and hidden opponents")
        finally:
            practice.close()
        # Malformed command types must count against the socket's rate budget.
        malicious=Client(port)
        try:
            malicious.send({"type":"join","room":"malformed-test",
                "name":"恶意客户端","hero":"lyra","resume_token":None})
            malicious.until("welcome")
            for i in range(27):
                malicious.send({"type":"__not_a_valid_command__","seq":i+1})
            throttled=False
            for _ in range(60):
                message=malicious.recv()
                if message.get("type")=="error" and "频率过高" in message.get("message",""):
                    throttled=True
                    break
            assert throttled,"invalid protocol messages bypassed socket rate limit"
        finally:
            malicious.close()
        binary=Client(port)
        try:
            binary.send({"type":"join","room":"binary-limit",
                "name":"二进制攻击","hero":"lyra","resume_token":None})
            binary.until("welcome")
            for _ in range(27):
                binary.send_binary(b'abuse')
            limited=False
            for _ in range(45):
                message=binary.recv()
                if message.get("type")=="error" and "频率过高" in message.get("message",""):
                    limited=True
                    break
            assert limited,"binary frames bypassed per-socket throttle"
        finally:
            binary.close()
        print("PASS: rejected-sequence replay, invalid-protocol throttling, reconnect and 6-player match")
        print("PASS: WebSocket handshake, teams, ready, battle, sonar, replay rejection, reconnect")
    finally:
        try:
            b.close()
        except OSError:
            pass

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=34011)
    args = parser.parse_args()
    main(args.port)
