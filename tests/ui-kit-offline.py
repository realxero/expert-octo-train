"""Optional Lua 5.3 compatibility and preview runner. No install or game access.
Run from repository root with an existing texlua. This is not a Luau type check.
"""
import argparse
import pathlib
import re
import subprocess
import tempfile

parser = argparse.ArgumentParser()
parser.add_argument("--preview-dir", type=pathlib.Path)
args = parser.parse_args()
root = pathlib.Path.cwd()
annotation = r"(?:\{\[(?:string|number)\]: [\w.]+\}|\{[\w.]+\}|\(string, string\)|(?:any|number|string|boolean|State|Pages|Page|Row|Frame|Layout|Values|Intent|Config|Snapshot|Box|Command|Menu\.[A-Z]\w*|Paint\.[A-Z]\w*|Hud\.[A-Z]\w*))\??"
with tempfile.TemporaryDirectory() as directory:
    out = pathlib.Path(directory)
    for p in (root / "scripts/lib/lfr/ui/kit").glob("*.luau"):
        source = p.read_text()
        source = re.sub(r"^export type .*?\n(?=export type |\n|function )", "", source, flags=re.M | re.S)
        source = re.sub(r"(?<=[\w)])\s*:\s*" + annotation + r"(?=\s*[,)=\n])", "", source)
        target = out / "lfr/ui/kit" / (p.stem + ".lua")
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(source)
    runner = out / "runner.lua"
    runner.write_text(f'package.path="{out}/?.lua;"..package.path\n' + """
local passed,failed=0,0
package.preload.vise_test=function()
    return {test=function(name,fn)
        local ok,err=pcall(fn)
        if ok then passed=passed+1;print("PASS "..name)
        else failed=failed+1;print("FAIL "..name..": "..tostring(err)) end
    end,equal=function(a,b) assert(a==b,tostring(a).." != "..tostring(b)) end,
    truthy=function(a) assert(a) end}
end
dofile("tests/ui-kit.test.luau")
print("RESULT",passed,failed)
if failed>0 then os.exit(1) end
""")
    subprocess.run(["texlua", str(runner)], check=True)
    if args.preview_dir:
        trace = args.preview_dir.resolve()
        trace.mkdir(parents=True, exist_ok=True)
        preview = out / "preview.lua"
        preview.write_text(f'package.path="{out}/?.lua;"..package.path\nlocal traceDir="{trace}"\n' +
                           (root / "tests/ui-kit-preview.lua").read_text())
        subprocess.run(["texlua", str(preview)], check=True)
