"""Compare the Windows plugin binary's machine code to the pinned runtime."""

import hashlib
import json
import shutil
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

from python.runfiles import runfiles


def require(condition, message):
    if not condition:
        raise AssertionError(message)


def text_digest(path):
    with open(path, "rb") as binary:
        binary.seek(0x3C)
        (pe_offset,) = struct.unpack("<I", binary.read(4))
        binary.seek(pe_offset)
        require(binary.read(4) == b"PE\0\0", path)
        machine, count, _, _, _, optional_size, _ = struct.unpack("<HHIIIHH", binary.read(20))
        require(machine == 0x8664, path)
        binary.seek(optional_size, 1)
        for _ in range(count):
            section = binary.read(40)
            if section[:8].rstrip(b"\0") == b".text":
                size, offset = struct.unpack_from("<II", section, 16)
                require(size > 0, path)
                binary.seek(offset)
                digest = hashlib.sha256()
                while size:
                    block = binary.read(min(size, 1024 * 1024))
                    require(block, path)
                    digest.update(block)
                    size -= len(block)
                return digest.digest()
    raise AssertionError(f"{path}: missing .text section")


def check_runtime_override(runtime, bun, runner, plugin, entry):
    # Change only the DOS stub message. A cached or downloaded release cannot
    # contain this marker, even when the worker itself runs Windows x64.
    original = b"This program cannot be run in DOS mode"
    marker = b"pinned plugin runtime fixture".ljust(len(original), b" ")
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        marked = root / "runtime.exe"
        shutil.copyfile(runtime, marked)
        with marked.open("r+b") as binary:
            offset = binary.read(512).index(original)
            binary.seek(offset)
            binary.write(marker)
        output = root / "plugin.exe"
        config = root / "config.json"
        config.write_text(json.dumps({
            "compileRuntime": str(marked),
            "entryPoint": str(Path(entry).resolve()),
            "outfile": str(output),
            "target": "bun-windows-x64",
            "plugins": [str(Path(plugin).resolve())],
            "external": [],
            "define": ["process.env.PLUGIN_BUILD_MODE='compiled'"],
            "compileExecArgv": [],
        }))
        subprocess.run([str(Path(bun).resolve()), "--no-install", str(Path(runner).resolve()),
                        str(config), tmp], cwd=tmp, check=True)
        with output.open("rb") as binary:
            binary.seek(offset)
            require(binary.read(len(marker)) == marker, "plugin runner ignored compile_runtime")


if __name__ == "__main__":
    resolver = runfiles.Create()
    output, runtime, bun, runner, plugin, entry, linux = [resolver.Rlocation(arg) for arg in sys.argv[1:]]
    require(text_digest(output) == text_digest(runtime), "Bun runtime machine code differs")
    check_runtime_override(runtime, bun, runner, plugin, entry)
    with open(linux, "rb") as elf:
        header = elf.read(20)
        require(header[:6] == b"\x7fELF\x02\x01" and struct.unpack_from("<H", header, 18)[0] == 183,
                "expected a Linux arm64 plugin executable")
