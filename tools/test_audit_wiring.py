#!/usr/bin/env python3
"""Structural integration smoke checks for key red-team patches.

These checks guard against accidentally reverting the *wiring* while keeping
standalone unit tests for helpers. They are not substitutes for behavior tests.
"""
import unittest
from pathlib import Path

ROOT=Path(__file__).resolve().parents[1]

class AuditWiringTest(unittest.TestCase):
    def text(self,path):
        return (ROOT/path).read_text(encoding="utf-8")

    def test_abandoned_lobby_reclaim_is_called_by_server_ticker(self):
        s=self.text("server/src/bin/server.rs")
        self.assertIn("fn advance_room(",s)
        self.assertIn("advance_room(&mut entry.idle,&mut arena)",s)
        self.assertIn("if arena.phase==MatchPhase::Waiting{arena.step();}",s)

    def test_bad_json_is_rate_limited_before_parse(self):
        s=self.text("server/src/bin/server.rs")
        a=s.index("command_count+=1;")
        b=s.index("let parsed:ClientMessage=match serde_json::from_str(&message)")
        self.assertLess(a,b)
        # Even binary frames are counted before the packet is identified as Text.
        self.assertLess(a,s.index("let message=match packet{"))

    def test_acoustic_motion_cues_use_confirmed_server_frame(self):
        s=self.text("lib/online/online_battle.dart")
        self.assertIn("final previousMe=map(frame?['me']);",s)
        self.assertIn("final currentMe=map(data['me']);",s)
        self.assertIn("motionCue.confirmedStep(",s)
        self.assertIn("motionCue.confirmedTurn(",s)
        self.assertIn("audio.play('step',gain:.45)",s)
        self.assertIn("audio.play('turn',gain:.7)",s)

    def test_urgent_speech_invalidates_stale_sonar(self):
        s=self.text("lib/online/online_battle.dart")
        self.assertIn("cueEpoch.interrupt();",s)
        self.assertIn("cueEpoch.beginSonar()",s)
        self.assertIn("cueEpoch.valid(epoch)",s)

    def test_invalid_business_operations_consume_anti_replay_sequence(self):
        s=self.text("server/src/online.rs")
        a=s.index('self.players.get_mut(&id).expect("validated").seq=seq;')
        b=s.index('if matches!(cmd,Command::Ready)')
        self.assertLess(a,b)

if __name__=="__main__":
    unittest.main()
