#!/usr/bin/env python3
"""Stands in for Claude Code in tests: prints what it would, and changes copies in the working folder."""
import json, os, sys, time
p = sys.argv[sys.argv.index("-p") + 1]
open(os.environ["GALLEY_SAW"], "w").write("\n---\n".join(sys.argv[1:]) + "\n@@ " + os.getcwd() + " " + " | ".join(sorted(os.listdir("."))))
def say(v): print(json.dumps(v), flush=True)
def part(**k): say({"type": "assistant", "message": {"content": [k]}})
ask = p.split("The request: ")[-1]
part(type="tool_use", name="Glob", input={}); time.sleep(.5)
def end(w): say({"type": "result", "subtype": "success", "is_error": False, "result": w})
if "slow" in ask: time.sleep(60)
if "summary" in ask:
    part(type="tool_use", name="Write", input={"file_path": os.getcwd() + "/Summary.md"}); time.sleep(.5)
    open("Summary.md", "w").write("# Summary of Heat\n\nHeat flows from hot to cold.\n")
    f = "The Heat Equation.md"; t = open(f).read(); open(f, "w").write(t + "\nSee [[Summary of Heat]].\n")
    w = "I wrote a summary and linked it from The Heat Equation.\n[[open Summary]]\n[[ask Should it be longer? | make it longer | keep it]]"
else: w = "You asked: " + ask
part(type="text", text=w); end(w)
