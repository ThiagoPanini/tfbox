"""Installs the requirements once for each runtime and packs the layer."""

import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

MACHINES = {"x86_64": "x86_64", "arm64": "aarch64"}

# Even when it installs for another Python, pip evaluates environment markers,
# such as python_version < "3.13", for the one that runs it. The layer would miss
# packages without any warning: https://github.com/pypa/pip/issues/11664
PIP = """
import platform, runpy, sys
version, machine = sys.argv[1:3]
del sys.argv[1:3]
platform.python_version = lambda: version + ".0"
platform.python_version_tuple = lambda: (*version.split("."), "0")
platform.machine = lambda: machine
runpy.run_module("pip", run_name="__main__", alter_sys=True)
"""


def platforms(version, architectures):
    if len(architectures) > 1:
        return ["any"]
    machine = MACHINES[architectures[0]]
    # The glibc of Amazon Linux 2023, or of Amazon Linux 2 up to Python 3.11.
    glibc = 34 if int(version.split(".")[1]) >= 12 else 26
    return [f"manylinux_2_{minor}_{machine}" for minor in range(glibc, 4, -1)] + [f"manylinux2014_{machine}"]


def install(requirements, version, architectures, target):
    options = [f"--platform={platform}" for platform in platforms(version, architectures)]
    subprocess.run(
        [
            *(sys.executable, "-c", PIP, version, MACHINES[architectures[0]]),
            *("install", "--quiet", "--disable-pip-version-check", "--no-input", "--no-compile"),
            *("--only-binary=:all:", f"--python-version={version}", *options),
            *("--requirement", requirements, "--target", target),
        ],
        check=True,
    )


build = json.loads(os.environ["BUILD"])
artifact = Path(sys.argv[1])
artifact.parent.mkdir(parents=True, exist_ok=True)
# Lambda reads the files of the layer as another user.
os.umask(0o022)

# In the same directory, so that the artifact only appears once it is complete.
with tempfile.TemporaryDirectory(dir=artifact.parent) as work:
    layer = os.path.join(work, "layer")
    requirements = Path(work, "requirements.txt")
    requirements.write_text("\n".join(build["requirements"]))
    for runtime in build["compatible_runtimes"]:
        version = runtime.removeprefix("python")
        target = Path(layer, "python", "lib", runtime, "site-packages")
        try:
            install(requirements, version, build["compatible_architectures"], target)
        except subprocess.CalledProcessError:
            sys.exit(f"pip could not install the requirements for {runtime}")
    os.replace(shutil.make_archive(layer, "zip", layer), artifact)
