#!/usr/bin/python3 -I
"""Check the packaged CLI in an empty home without a display or input devices."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile


def main(app):
    with tempfile.TemporaryDirectory() as directory:
        home = Path(directory)
        env = {"HOME": str(home), "PATH": "/usr/bin:/bin", "LC_ALL": "C.UTF-8",
               "XDG_CONFIG_HOME": str(home / "preferences with spaces")}
        if "LD_LIBRARY_PATH" in os.environ:  # development toolchain
            env["LD_LIBRARY_PATH"] = os.environ["LD_LIBRARY_PATH"]
        config = Path(env["XDG_CONFIG_HOME"]) / "arpino/config.json"

        def run(*arguments, code=0):
            result = subprocess.run([app, *arguments], cwd=home, env=env, capture_output=True, timeout=5)
            assert result.returncode == code, (arguments, result.returncode, result.stderr[:512])
            return result.stderr if code else result.stdout

        assert b"uses the defaults" in run("check")
        example = run("defaults")
        schema = json.loads(run("schema"))
        taps = schema["$defs"]["tap"]["enum"]
        assert len(taps) == len(set(taps)) and {"tap rightCommand", "tap rightControl"} <= set(taps)
        shortcuts = schema["properties"]["shortcuts"]["properties"]
        assert shortcuts["grid"]["default"] == "tap rightControl"
        assert shortcuts["pause"]["default"] == "control+option+shift+P"
        appearance = schema["properties"]["appearance"]["properties"]
        assert appearance["translucent"]["default"] is False and b'"translucent": false' in example
        assert appearance["opacity"]["default"] == 0.5
        assert b"//" in example and b"Screen Recording" not in example
        assert not config.parent.exists()
        print("PASS   Read-only defaults, Linux schema and missing profile")

        run("init")
        assert config.read_bytes() == example and config.stat().st_mode & 0o077 == 0
        assert b"No errors" in run("check")
        config.write_bytes(b'{\n  // shared settings\n  "shortcuts":{"grid":"tap rightCommand",},\n'
                           b'  "loupe":{"enabled":true, "magnification":1.9}, "freeMode":{"scrollLines":4},\n}\n')
        before, stamp = config.read_bytes(), config.stat().st_mtime_ns
        assert b"No errors" in run("check")
        run("init")
        assert config.read_bytes() == before and config.stat().st_mtime_ns == stamp
        assert set(config.parent.iterdir()) == {config}
        run("check", app.parent / "config-v1.linux.default.json")
        print("PASS   Private initialization, comments, trailing commas and legacy profile")

        config.unlink()
        guidance = config.parent / "guidance.json"
        guidance.write_text('{"enabled":false, "automaticMove":false}')
        assert b"saved button guidance" in run("check") and not config.exists()
        run("init")
        created = config.read_text()
        assert '"guided": false' in created and '"moveToOnlyControl": false' in created
        assert b"No errors" in run("check")
        guidance.unlink()
        before = config.read_bytes()
        print("PASS   Preserved standalone guidance from 0.2.x")

        bad = home / "bad\nfile.json"
        bad.write_bytes(b'{\n "loupe":{"magnification":9},\n "freeMode":{"scrollLines":-1},\n "wrong":true\n}')
        errors = run("check", bad, code=1).decode().splitlines()
        assert len(errors) == 3 and all("bad\\u000afile.json" in line for line in errors), errors
        for line, problem in enumerate(("loupe.magnification", "freeMode.scrollLines", "wrong"), start=2):
            assert any(f":{line}:" in error and problem in error for error in errors), errors
        bad.write_text('{"actions":{}, "actions":{}}')
        run("check", bad, code=1)
        run("check", "does-not-exist", code=2)
        run("check", "one", "two", code=2)
        print("PASS   Diagnostic locations, visible paths, duplicate keys and exit codes")

        personal = config.rename(home / "personal.json")
        config.symlink_to(personal)
        run("check", code=2)
        run("check", config, code=2)
        run("init", code=2)
        assert config.is_symlink() and personal.read_bytes() == before
        print("PASS   No symlink reads or replacement")


if __name__ == "__main__":
    main(Path(sys.argv[1]).resolve(strict=True))
