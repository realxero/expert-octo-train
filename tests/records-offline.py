"""Optional compatibility harness (Python + already-installed texlua).
Run from repository root. No installs, VISE, game or writes to checkout.
The temporary conversion exercises behavior on Lua 5.3; NOT a Luau type check.
"""
import json
from pathlib import Path
import re
import subprocess
import tempfile

root = Path.cwd()
lib = root / "scripts/lib/lfr"
# Cross-check the exact hand-derived memory rows and emitted radio situations
# against the branch content rather than relying on test fixtures alone.
memory = (lib / "records/memory.luau").read_text()
rows = json.loads((root / "content/driver-personalities.json").read_text())["personalities"]
for row in rows:
    fields = {"base": row["traits"]["cooperation"]}
    for key in ("warning", "citation", "arrest"):
        fields[key] = row["memory"][key]
    fields["respectful"] = row["memory"]["respectful_stop"]
    fields["rude"] = row["memory"]["rude_stop"]
    match = re.search(r'\["' + re.escape(row["id"]) + r'"\]\s*=\s*\{([^}]+)\}', memory)
    assert match, row["id"]
    actual = {k: float(v) for k, v in re.findall(r"(\w+)\s*=\s*(-?[\d.]+)", match.group(1))}
    assert actual == fields, row["id"]
radio = {line["situation"] for line in json.loads((root / "content/radio-lines.json").read_text())["lines"]}
source = (lib / "records/records.luau").read_text()
for situation in ("plate_clear", "license_clear", "license_suspended", "warrant_hit", "stolen_vehicle",
                  "warrant_confirmed", "warrant_cleared"):
    assert situation in radio and '"' + situation + '"' in source
print("Content cross-check: memory rows and radio situations match", flush=True)

basic = r"(?:any|number|string|boolean|Backend|Entry|Result|DecodeStep|RowSizes|Encoded|Person|Vehicle|Clock|Random|Store|Candidate|VehicleInput|Encounter|PlateResult|LicenseResult|Warrant|Recall|Save|Stop|Outcome|Citation|Row|Rule|(?:Types|Schema)\.\w+)\??"
annotation = rf"(?:\{{\s*\[\s*(?:string|number)\s*\]\s*:\s*{basic}\s*\}}|\{{\s*{basic}\s*\}}|\(\s*{basic}(?:\s*,\s*{basic})+\s*\)|{basic})\??"
def convert(src):
    # Type declarations have balanced record braces; one-line aliases (e.g.
    # Random = () -> number) are stripped, as are the known annotations.
    out, depth = [], 0
    for line in src.splitlines():
        if depth or re.match(r"^(?:export )?type \w+\s*=", line):
            depth += line.count("{") - line.count("}")
        else:
            out.append(line)
    assert depth == 0
    src = "\n".join(out) + "\n"
    src = src.replace(": { { chance: number, offense: string } }", "").replace(": ({Schema.Person}, string)", "")
    # Existing core Store's few Luau-specific constructs; explicit conversion
    # is limited to these pinned source expressions.
    src = src.replace("clock: () -> number", "clock").replace("log: (string) -> ()", "log")
    src = src.replace(":: any", "")
    src = src.replace('return if unchanged then "unchanged" else "saved", 0', 'if unchanged then return "unchanged", 0 else return "saved", 0 end')
    src = src.replace('wait_s = if result == "failed" then math.max(GAP_S, retry) else GAP_S', 'if result == "failed" then wait_s = math.max(GAP_S, retry) else wait_s = GAP_S end')
    src = src.replace("for k, x in v do", "for k, x in pairs(v) do").replace("for k, x in a do", "for k, x in pairs(a) do")
    src = src.replace("for k in b do", "for k in pairs(b) do")
    src = src.replace("entry.failures += 1", "entry.failures = entry.failures + 1")
    src = re.sub(r"(?<=[\w)])\s*:\s*" + annotation + r"(?=\s*[,)=\n])", "", src)
    # Person.make uses Luau's generalized list iteration and +=/-=.
    src = re.sub(r"(for \w+, \w+ in )(\w+)( do)", r"\1ipairs(\2)\3", src)
    src = re.sub(r"(?m)^(\s*)(\w+) ([+-])= (.+)$", r"\1\2 = \2 \3 \4", src)
    return src

paths = [*sorted((lib / "records").glob("*.luau")),
         lib / "stop/person.luau", lib / "data/names.luau",
         lib / "data/offenses.luau", lib / "data/personalities.luau", lib / "core/store.luau"]
with tempfile.TemporaryDirectory() as tmp:
    tmp = Path(tmp)
    for path in paths:
        target = tmp / "lfr" / path.relative_to(lib).with_suffix(".lua")
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(convert(path.read_text()))
    # core/types contains types and returns an empty table at runtime.
    (tmp / "lfr/core").mkdir(exist_ok=True)
    (tmp / "lfr/core/types.lua").write_text("return {}\n")
    (tmp / "lfr/core/log.lua").write_text("return {info=function() end}\n")
    runner = tmp / "run.lua"
    runner.write_text(f'package.path="{tmp}/?.lua;"..package.path\n' + """
math.clamp=function(n,lo,hi) return math.max(lo,math.min(n,hi)) end
local scratch={}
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
vise={storage={get=function(k) return copy(scratch[k]) end,
    set=function(k,v) scratch[k]=copy(v); return true end,
    remove=function(k) scratch[k]=nil; return true end},
    time={clock=function() return 0 end},log=print}
local passed,failed=0,0
package.preload.vise_test=function()
    return {test=function(name,fn)
        local ok,err=pcall(fn)
        if ok then passed=passed+1; print("PASS "..name)
        else failed=failed+1; print("FAIL "..name..": "..tostring(err)) end
    end,equal=function(a,b) assert(equal(a,b),tostring(a).." != "..tostring(b)) end,
    truthy=function(a,msg) assert(a,msg) end,wait=function() end}
end
dofile("tests/records.test.luau")
dofile("tests/records-store.test.luau")
print("NOTE: storage stress below uses a simulated adapter, not real VISE storage")
dofile("tests/records-storage.test.luau")
print("RESULT",passed,failed)
if failed>0 then os.exit(1) end
""")
    subprocess.run(["texlua",str(runner)],check=True)
