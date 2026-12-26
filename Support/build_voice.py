"""Link the Studio voice worker to the installed fused omni runtime and apxinf-mlx."""
import os
from pathlib import Path
import shlex
import subprocess
import tempfile

app = Path(__file__).resolve().parents[1]
root = Path.home() / "Research/minicpm-o"
build = root / "build/tools/omni"
cmake = build / "CMakeFiles/llama-omni-cli.dir"
mlx = Path(os.environ["MLX_ROOT"]) / "lib"
output = root / "perf/omni/desk-voice-engine"
subprocess.run(["cargo","build","--lib","--release","--locked","--offline","-j","4"],
               cwd=app / "Brain",check=True)
flags = []
for line in (cmake / "flags.make").read_text().splitlines():
    k, _, v = line.partition(" = ")
    if k in {"CXX_DEFINES","CXX_INCLUDES","CXX_FLAGS"}:
        flags.extend(shlex.split(v))
link = shlex.split((cmake / "link.txt").read_text())
with tempfile.TemporaryDirectory(dir=output.parent) as tmp:
    obj = str(Path(tmp) / "engine.o")
    exe = Path(tmp) / "engine"
    subprocess.run([link[0], *flags, "-c", str(app / "Support/voice_engine.cpp"), "-o", obj], check=True)
    link[link.index("CMakeFiles/llama-omni-cli.dir/omni-cli.cpp.o")] = obj
    link[link.index("../../bin/libomni.dylib")] = str(output.parent / "libomni-fused.dylib")
    link[link.index("-o") + 1] = str(exe)
    link += [str(app / "Brain/target/release/libdesk_selector.a"), "-L"+str(mlx), "-lmlx",
             "-Wl,-rpath,"+str(mlx), "-framework", "Foundation", "-framework", "Metal",
             "-framework", "Accelerate","-framework","SystemConfiguration","-framework","Security"]
    subprocess.run(link, cwd=build, check=True)
    exe.replace(output)
