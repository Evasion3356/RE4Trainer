"""Runs Lua inside the running game, through tools/re4_dev.lua. Development only.

    python tools/ingame.py install          # then Reset Scripts once
    python tools/ingame.py remove
    python tools/ingame.py run <file.lua>   # or - for standard input

The trainer's locals can be used by name. It acts on the real game: undo what a test changes.
"""
import json
import os
import shutil
import sys
import time
import uuid
from pathlib import Path

sys.stdout.reconfigure(encoding="utf-8", errors="replace")
GAME = Path(os.environ.get("RE4_DIR", r"D:\SteamLibrary\steamapps\common\RESIDENT EVIL 4  BIOHAZARD RE4")) / "reframework"
SCRIPT, IN, OUT = GAME / "autorun" / "re4_dev.lua", GAME / "data" / "re4_dev_in.json", GAME / "data" / "re4_dev_out.json"


def send(code, timeout=15):
    request = {"id": uuid.uuid4().hex, "code": code}
    part = IN.with_suffix(".part")
    part.write_text(json.dumps(request), encoding="utf-8")
    os.replace(part, IN)
    end = time.time() + timeout
    while time.time() < end:
        try:
            answer = json.loads(OUT.read_text(encoding="utf-8"))
            if answer["id"] == request["id"]:
                return answer
        except (OSError, ValueError):
            pass  # being written
        time.sleep(0.05)
    return None


command = sys.argv[1] if len(sys.argv) > 1 else ""
if command == "install":
    IN.parent.mkdir(exist_ok=True)
    IN.write_text('{"id": "none", "code": ""}', encoding="utf-8")
    shutil.copyfile(Path(__file__).with_name("re4_dev.lua"), SCRIPT)
    print("Installed. Reset Scripts once.")
elif command == "remove":
    for path in (SCRIPT, IN, OUT):
        path.unlink(missing_ok=True)
elif command == "run":
    answer = send(sys.stdin.read() if sys.argv[2] == "-" else Path(sys.argv[2]).read_text(encoding="utf-8"))
    if not answer:
        sys.exit("No answer: is the game running, and were the scripts reset?")
    print(answer["out"])
    print("ok" if answer["ok"] else "ERROR", answer["result"])
    sys.exit(not answer["ok"])
else:
    sys.exit(__doc__)
