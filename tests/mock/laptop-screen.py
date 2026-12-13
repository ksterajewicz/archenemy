#!/usr/bin/env python3
"""Atrapy IPC i jasności z jednym zapisanym stanem dla tests/laptop-screen.sh."""

import json
import os
import re
import sys
from pathlib import Path


command = Path(sys.argv[0]).name
args = sys.argv[1:]
state_file = Path(os.environ["MOCK_LAPTOP_SCREEN"])
state = json.loads(state_file.read_text())
selector = "desc:Test Panel 123"
panel, external = state["monitors"]

if command == "hyprctl":
    if args in (["monitors", "all", "-j"], ["monitors", "-j"]):
        outputs = [panel]
        if state.get("connected", True):
            outputs.append(external)
        if args == ["monitors", "-j"]:
            outputs = [output for output in outputs if not output["disabled"]]
        print(json.dumps(outputs))
        sys.exit(0)
    if args == ["eval", f'hl.monitor({{ output = "{selector}", disabled = true }})']:
        state["evals"] = state.get("evals", 0) + 1
        if not state.get("ignore_eval"):
            panel["disabled"] = True
        if state.get("unplug_on_eval"):
            state["connected"] = False
    elif args == ["reload"]:
        config = Path.home() / "archenemy/config/hypr/monitorshyprl.lua"
        rule = re.search(
            rf'hl\.monitor\(\{{ output = "{re.escape(selector)}", '
            r'mode = "(\d+)x(\d+)@([\d.]+)", position = "(-?\d+)x(-?\d+)", scale = ([\d.]+) \}\)',
            config.read_text(),
        )
        assert rule, config.read_text()
        width, height, rate, x, y, scale = map(float, rule.groups())
        panel.update(disabled=False, width=width, height=height, refreshRate=rate, x=x, y=y, scale=scale)
    else:
        sys.exit(f"Nieobsługiwane wywołanie hyprctl: {args}")
    print("ok")
elif command == "brightnessctl":
    if args == ["-m", "info"]:
        print(f'test-backlight,backlight,{state["brightness"]},0%,255')
        sys.exit(0)
    assert args[:4] == ["--device", "test-backlight", "--quiet", "set"], args
    state["brightness"] = int(args[4])
elif command == "swayosd-client":
    assert len(args) == 2 and args[0] == "--brightness", args
    floor = state.get("floor", 13)
    if args[1] == "lower":
        state["brightness"] = max(state["brightness"] - 13, floor)
    elif args[1] == "raise":
        if not state.get("ignore_raise"):
            state["brightness"] = min(max(state["brightness"] + 13, floor), 255)
    else:
        sys.exit(f"Nieobsługiwana akcja SwayOSD: {args}")
else:
    sys.exit(f"Nieznana atrapa: {command}")

state_file.write_text(json.dumps(state))
