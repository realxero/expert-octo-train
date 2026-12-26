"""Optional compatibility runner using already-installed texlua (Lua 5.3).
Run from repo root. Does not install anything or modify existing files.
NOT strict Luau, VISE step-budget or real VISE-storage evidence; CI is native.
"""
from pathlib import Path
import re
import subprocess
import tempfile

root = Path.cwd()
lib = root / "scripts/lib/lfr"
subprocess.run(["python3", "-I", "tests/callouts-content.py", "--check"], check=True)

# Erase only the known type syntax used by these files and the pinned Store.
# Recursively balanced brace/tuple annotations, rather than erasing colons
# inside Lua strings or method calls.
atom = r"(?:any|number|string|boolean|PersonSlot|Update|Followup|Outcome|Callout|Line|Index|Step|Input|Random|Values|Message|Picker|Store|Entry|Context|Clock|Active|RecordUpdate|LaterEncounter|Event|Backend|Result|(?:Content|History|Radio)\.\w+)\??"
typ = atom
for _ in range(4):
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
    src = "\n".join(out) + "\n"
    src = src.replace("clock: () -> number", "clock").replace("log: (string) -> ()", "log")
    src = src.replace(":: any", "")
    src = src.replace('return if unchanged then "unchanged" else "saved", 0', 'if unchanged then return "unchanged", 0 else return "saved", 0 end')
    src = src.replace('wait_s = if result == "failed" then math.max(GAP_S, retry) else GAP_S', 'if result == "failed" then wait_s = math.max(GAP_S, retry) else wait_s = GAP_S end')
    src = src.replace("for k, x in v do", "for k, x in pairs(v) do").replace("for k, x in a do", "for k, x in pairs(a) do")
    src = src.replace("for k in b do", "for k in pairs(b) do").replace("entry.failures += 1", "entry.failures = entry.failures + 1")
    return annotation.sub("", src)

with tempfile.TemporaryDirectory() as tmp:
    tmp = Path(tmp)
    for path in [*sorted((lib / "callouts").glob("*.luau")), lib / "core/store.luau"]:
        dst = tmp / "lfr" / path.relative_to(lib).with_suffix(".lua")
        dst.parent.mkdir(parents=True, exist_ok=True)
        dst.write_text(convert(path.read_text(encoding="utf-8")))
    (tmp / "lfr/core/log.lua").write_text("return {info=function() end}\n")
    runner = tmp / "run.lua"
    runner.write_text(f'package.path="{tmp}/?.lua;"..package.path\n' + r'''
local disk={}
local function copy(v)
    if type(v)~="table" then return v end
    local out={}; for k,x in pairs(v) do out[k]=copy(x) end; return out
end
local function equal(a,b)
    if a==b then return true end
    if type(a)~="table" or type(b)~="table" then return false end
    for k,v in pairs(a) do if not equal(v,b[k]) then return false end end
    for k in pairs(b) do if a[k]==nil then return false end end
    return true
end
-- A deliberately simulated shared storage adapter; native CI must run real
-- vise.storage. Callouts and padding are all string values.
local function bytes(v)
    if type(v)~="string" then return 100000 end
    local _,esc=v:gsub('[\\"\n\t]',"")
    return #v+esc+2
end
vise={storage={get=function(key) return copy(disk[key]) end,
    set=function(key,v)
        if type(v)~="string" or #v>16384 then return false end
        local n=2+#key+3+bytes(v)
        for k,x in pairs(disk) do if k~=key then n=n+#k+4+bytes(x) end end
        if n>65536 then return false end
        disk[key]=copy(v); return true
    end,
    remove=function(key) disk[key]=nil; return true end},
    time={clock=function() return 0 end},log=print}
local pass,fail=0,0
package.preload.vise_test=function()
    return {test=function(name,fn)
        local ok,err=pcall(fn)
        if ok then pass=pass+1; print("PASS "..name)
        else fail=fail+1; print("FAIL "..name..": "..tostring(err)) end
    end,truthy=function(v,msg) assert(v,msg) end,
    equal=function(a,b,msg) assert(equal(a,b),msg or (tostring(a).." != "..tostring(b))) end,wait=function() end}
end
print("NOTE: VISE adapter simulated in compatibility runner")
dofile("tests/callouts.test.luau")
print("RESULT",pass,fail)
if fail>0 then os.exit(1) end
''')
    subprocess.run(["texlua", str(runner)], check=True)
