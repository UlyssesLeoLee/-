import tempfile
import unittest
from pathlib import Path
from configure_android_debug import configure, DEBUG

class DebugNetworkTest(unittest.TestCase):
    def test_local_ws_only_in_debug_manifest(self):
        with tempfile.TemporaryDirectory() as temp:
            root=Path(temp)
            (root/DEBUG).mkdir(parents=True)
            configure(root)
            manifest=(root/DEBUG/'AndroidManifest.xml').read_text()
            network=(root/DEBUG/'res/xml/echo_debug_network_security.xml').read_text()
            self.assertIn('networkSecurityConfig',manifest)
            self.assertIn('cleartextTrafficPermitted="true"',network)
            self.assertFalse((root/'android/app/src/release/res/xml/echo_debug_network_security.xml').exists())
