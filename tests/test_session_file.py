import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


class SessionFileTests(unittest.TestCase):
    def test_offline_import(self):
        script = Path("tools/session_file.py").resolve()
        self.assertTrue(script.is_file())
        with tempfile.TemporaryDirectory() as tmp:
            source = Path(tmp, "example.json")
            output = Path(tmp, "insta9-session.json")
            token = "123%3Aexample%3Atest"

            def run(data, success):
                source.write_text(json.dumps(data), encoding="utf8")
                proc = subprocess.run([sys.executable, str(script), str(source)],
                                      cwd=tmp, capture_output=True)
                self.assertEqual(proc.returncode == 0, success)
                self.assertNotIn(token.encode(), proc.stdout + proc.stderr)

            for bad in ([], {}, {"sessionid": "bad"}, {"sessionid": token, "ds_user_id": "234"},
                        {"sessionid": "123:foo%0Abar"}, {"sessionid": "123:foo; other=value"}):
                run(bad, False)
                self.assertFalse(output.exists())
            auth = {"sessionid": token, "ds_user_id": "123"}
            run({"authorization_data": dict(auth, password="discard"), "settings": {"cookies": {}}}, True)
            self.assertEqual(json.loads(output.read_text()), {"authorization_data": auth})
            if os.name == "posix":
                self.assertEqual(output.stat().st_mode & 0o077, 0)
            run({"sessionid": "456:example"}, False)
            self.assertEqual(json.loads(output.read_text())["authorization_data"], auth)
            output.unlink()
            run({"sessionid": token}, True)
            self.assertEqual(json.loads(output.read_text())["authorization_data"], auth)
