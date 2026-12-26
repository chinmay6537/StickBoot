"""Copy every Homebrew library the tools use next to them, so the app runs on a Mac without Homebrew."""
import shutil, subprocess as sp, sys
from pathlib import Path

tools = Path(sys.argv[1]).resolve()
brew = Path("/opt/homebrew")

def refs(path):
    lines = sp.check_output(["otool", "-L", str(path)], text=True).splitlines()[1:]
    return [line.strip().split(" (")[0] for line in lines]

def locate(ref):
    if ref.startswith("/opt/homebrew/"):
        return Path(ref)
    if ref.startswith("@rpath/"):
        found = sorted(brew.glob("opt/*/lib/" + Path(ref).name))
        if not found:
            sys.exit("Missing library: " + ref)
        return found[0]
    return None

todo = [p for p in tools.iterdir() if p.is_file()]
while todo:
    path = todo.pop()
    changes = []
    for ref in refs(path):
        source = locate(ref)
        if source is None:
            continue
        target = tools / source.name
        if source.name != path.name and not target.exists():
            shutil.copyfile(source, target)
            todo.append(target)
        changes += ["-change", ref, "@loader_path/" + source.name]
    path.chmod(0o755)
    if path.suffix == ".dylib":
        changes += ["-id", "@loader_path/" + path.name]
    if changes:
        sp.run(["install_name_tool", *changes, str(path)], check=True, stderr=sp.DEVNULL)
        sp.run(["codesign", "-fs", "-", str(path)], check=True, stderr=sp.DEVNULL)

left = [f"{p.name}: {r}" for p in tools.iterdir() for r in refs(p) if "homebrew" in r.lower() or r.startswith("@rpath")]
if left:
    sys.exit("Still tied to Homebrew:\n" + "\n".join(left))
print(len(list(tools.iterdir())), "tools and libraries, none tied to Homebrew")
