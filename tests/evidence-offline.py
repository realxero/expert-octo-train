#!/usr/bin/env python3
"""Optional Lua 5.3 compatibility smoke tests via existing texlua.
No dependencies installed. Not a Luau typecheck or a VISE step-budget test.
"""
from pathlib import Path
import re
import subprocess
import tempfile

root = Path.cwd()
subprocess.run(["python3", "-I", "tests/evidence-content.py", "--check"], check=True)
atom = r"(?:any|number|string|boolean|Clock|Model|Item|Profile|Personality|Clue|RoadTest|Line|Hidden|HiddenItem|Random|Permission|Authority|ItemView|ClueView|Observation|TestResult|Finding|SearchResult|ConsentResult|Inspection|Case|Engine|(?:Content|Facts)\.\w+)\??"
typ = atom
for _ in range(3):
    typ = rf"(?:{atom}|\{{\s*(?:\[\s*{atom}\s*\]\s*:\s*)?{typ}\s*\}}\??|\(\s*{typ}(?:\s*,\s*{typ})+\s*\)\??)"
annotation = re.compile(r"(?<=[\w)])\s*:\s*" + typ + r"(?=\s*[,)=\n]|\s+(?:return|end)\b)")

def convert(src):
    out, depth = [], 0
    for line in src.splitlines():
        if depth or re.match(r"^(?:export )?type \w+\s*=", line):
            depth += line.count("{") - line.count("}")
        else:
            out.append(line)
    assert depth == 0
    return annotation.sub("", "\n".join(out) + "\n").replace(" :: boolean", "").replace(" :: string", "")

with tempfile.TemporaryDirectory() as tmp:
    directory = Path(tmp)
    for path in sorted((root / "scripts/lib/lfr/evidence").glob("*.luau")):
        dst = directory / "lfr/evidence" / path.with_suffix(".lua").name
        dst.parent.mkdir(parents=True, exist_ok=True)
        dst.write_text(convert(path.read_text()))
    runner = directory / "run.lua"
    runner.write_text(f'package.path="{tmp}/?.lua;"..package.path\n' + r'''
table.clone=function(t) local out={}; for k,v in pairs(t) do out[k]=v end; return out end
local pass,fail=0,0
package.preload.vise_test=function()
    return {test=function(name,fn)
        local ok,err=pcall(fn)
        if ok then pass=pass+1; print("PASS "..name)
        else fail=fail+1; print("FAIL "..name..": "..tostring(err)) end
    end,truthy=function(v,msg) assert(v,msg) end,
    equal=function(a,b,msg) assert(a==b,msg or (tostring(a).." != "..tostring(b))) end,
    wait=function() end}
end
dofile("tests/evidence.test.luau")
print("RESULT",pass,fail)
if fail>0 then os.exit(1) end
''')
    subprocess.run(["texlua", str(runner)], check=True)
