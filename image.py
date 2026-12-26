"""Builds the image and sends it to ECR, in the two steps that build.tf calls."""

import json
import os
import signal
import subprocess
import sys
import tempfile
from pathlib import Path

PLATFORMS = {"X86_64": "linux/amd64", "ARM64": "linux/arm64"}


def docker(*arguments, **options):
    try:
        return subprocess.run(["docker", *arguments], text=True, **options)
    except OSError as error:
        sys.exit(f"docker did not run, and the machine needs it to build the image: {error}")


def build(image):
    source_dir = os.environ["SOURCE_DIR"]
    arguments = json.loads(os.environ["BUILD_ARGS"])
    result = docker(
        "build",
        f"--platform={PLATFORMS[os.environ['ARCHITECTURE']]}",
        f"--file={os.path.join(source_dir, os.environ['DOCKERFILE'])}",
        *(f"--build-arg={name}={value}" for name, value in arguments.items()),
        f"--tag={image}",
        # The base image of the registry, and not an older one that this machine has.
        "--pull",
        # Some builders, such as the ones of a CI, leave the image out of the daemon that sends it.
        "--load",
        # By default, only some versions of Docker add them, and with them the image is more than one in ECR.
        "--provenance=false",
        "--sbom=false",
        source_dir,
    )
    if result.returncode:
        sys.exit("docker could not build the image")


def push(image):
    registry = image.split("/")[0]
    # Without the configuration of the user, docker does not know the context in use, which has the daemon.
    context = docker("context", "inspect", "--format={{.Endpoints.docker.Host}}", capture_output=True)
    if context.returncode:
        sys.exit(f"docker could not tell where its daemon is: {context.stderr}")

    with tempfile.TemporaryDirectory() as config:
        # With no registry in this file, docker would keep the password in the keychain of the machine.
        Path(config, "config.json").write_text(json.dumps({"auths": {registry: {}}}))
        options = [f"--config={config}", f"--host={context.stdout.strip()}"]

        login = docker(
            *(*options, "login", "--username=AWS", "--password-stdin", registry),
            input=os.environ["ECR_PASSWORD"],
            capture_output=True,
        )
        if login.returncode:
            sys.exit(f"docker could not log in to {registry}: {login.stderr}")

        # ECR refuses a tag it already has, which is the case when the code goes back to a recent version.
        if docker(*options, "manifest", "inspect", image, capture_output=True).returncode == 0:
            print("the repository already has the image, which was not sent again")
        elif docker(*options, "push", "--quiet", image).returncode:
            sys.exit("docker could not send the image")


# Python would leave without removing the temporary directory.
signal.signal(signal.SIGTERM, lambda *_: sys.exit("terminated"))

step, image = sys.argv[1:]
{"build": build, "push": push}[step](image)
