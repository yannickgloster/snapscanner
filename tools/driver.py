"""Bundle only the Fujitsu backend and the runtime libraries it uses."""
from pathlib import Path
import shutil
import subprocess

prefix = Path("/opt/homebrew")
contents = Path("build/ScanSnapper.app/Contents")
libs = contents / "Frameworks"
resources = contents / "Resources"

for source in (
    "bin/scanimage",
    "lib/libsane.1.dylib",
    "lib/sane/libsane-fujitsu.1.so",
    "lib/libjpeg.8.dylib",
    "lib/libpng16.16.dylib",
    "lib/libusb-1.0.0.dylib",
):
    target = libs / Path(source).name
    shutil.copyfile(prefix / source, target)
    target.chmod(0o755)
    args = []
    linked = subprocess.check_output(["otool", "-L", target], text=True)
    for line in linked.splitlines()[1:]:
        dep = line.strip().split(" (")[0]
        if dep.startswith(str(prefix) + "/"):
            new = "@loader_path/" + Path(dep).name
            args.extend(["-id", new] if Path(dep).name == target.name else ["-change", dep, new])
    if args:
        subprocess.run(["install_name_tool", *args, target], check=True)
    subprocess.run(["codesign", "--force", "-s", "-", target], check=True)

for name in ("sane-backends", "libusb", "jpeg-turbo", "libpng"):
    package = prefix / "opt" / name
    for pattern in ("LICENSE*", "COPYING*", "share/doc/*/README.ijg"):
        for path in package.glob(pattern):
            shutil.copyfile(path, resources / f"{name}-{path.name}")
