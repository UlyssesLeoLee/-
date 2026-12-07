#!/usr/bin/env python3
import json
import unittest
from pathlib import Path

root = Path(__file__).resolve().parents[1]
catalog = json.loads((root / 'tools/audio_catalog.json').read_text(encoding='utf-8'))

class CatalogTest(unittest.TestCase):
    def test_catalog_is_unique_and_complete(self):
        ids = [c['id'] for c in catalog]
        self.assertEqual(len(ids), len(set(ids)))
        self.assertGreaterEqual(len(ids), 45)
        for cue in catalog:
            self.assertGreater(cue['seconds'], .05)
            self.assertIn(cue['style'], {
                'sonar', 'tone', 'metal', 'chord', 'noise', 'percussion', 'pulse', 'sweep', 'ambient'
            })
    def test_required_gameplay_events(self):
        ids = {c['id'] for c in catalog}
        required = {'pulse','wall','indirect','creep','enemy','ally','tower','core','altar',
            'attack','hit','miss','skill_arrow','skill_shield','skill_storm',
            'wave','tower_down','altar_claim','victory','defeat','low_health',
            'death','respawn','blocked','cooldown','ui_confirm','recon_contact',
            'lane_alert','base_under_attack'}
        self.assertTrue(required <= ids, required - ids)

if __name__ == '__main__':
    unittest.main()
