"""Link the local apxinf-metal decoder to the omni encoders and tokenizer."""
import os
from pathlib import Path
import plistlib
import shlex
import subprocess
import tempfile
import shutil
import sys

app = Path(__file__).resolve().parents[1]
root = Path.home() / "Research/minicpm-o"
build = root / "build/tools/omni"
cmake = build / "CMakeFiles/llama-omni-cli.dir"
mlx = Path(os.environ["MLX_ROOT"]) / "lib"
bundle = Path(sys.argv[1]).resolve()
output = bundle / "MacOS/desk-voice-engine"
libs = bundle / "Frameworks"
cargo = ["cargo", "build", "--lib", "--release", "--locked", "--offline", "-j", "4"]
file_read = os.environ.get("APXEL_MLX_FILE_READ") == "1"
if file_read:
    cargo.extend(["--features", "mlx-file-read"])
subprocess.run(cargo, cwd=app / "Brain", check=True)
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
    link[link.index("-o") + 1] = str(exe)
    libdir = root / "build/bin"
    link[link.index("-Wl,-rpath," + str(libdir))] = "-Wl,-rpath,@executable_path/../Frameworks"
    link += [str(app / "Brain/target/release/libdesk_omni.a"), "-L"+str(mlx), "-lmlx",
             "-framework", "Foundation", "-framework", "Metal",
             "-framework", "Accelerate","-framework","SystemConfiguration","-framework","Security"]
    subprocess.run(link, cwd=build, check=True)
    exe.replace(output)
    for name in ["libomni.dylib", "libllama-common.0.dylib", "libllama.0.dylib", "libggml.0.dylib",
                 "libggml-metal.0.dylib", "libggml-base.0.dylib", "libggml-cpu.0.dylib", "libggml-blas.0.dylib"]:
        target = libs / name
        shutil.copyfile(libdir / name, target)
        if str(libdir) in subprocess.check_output(["otool", "-l", target], text=True):
            subprocess.run(["install_name_tool","-delete_rpath",str(libdir),target], check=True)
        subprocess.run(["codesign","-f","-s","-",target], check=True)
    subprocess.run(["codesign","-f","-s","-",output], check=True)

plist = bundle / "Info.plist"
info = plistlib.loads(plist.read_bytes())
capability = "ApxelSupportsStreamedLayers"
if file_read or capability in info:
    if file_read:
        info[capability] = True
    else:
        del info[capability]
    plist.write_bytes(plistlib.dumps(info, sort_keys=False))
