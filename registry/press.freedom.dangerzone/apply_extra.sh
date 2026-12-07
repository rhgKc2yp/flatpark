#!/bin/sh
set -eu
mkdir -p dangerzone
bsdtar -xOf dangerzone.deb data.tar.xz | tar -xJf - --no-same-owner --no-same-permissions -C dangerzone
site=dangerzone/usr/lib/python3/dist-packages
resources=dangerzone/usr/share/dangerzone
mkdir -p "$resources/tessdata"
# Dangerzone exposes language models from ocr-languages.json. The separate
# script profiles are not selectable. Keep the top-level auxiliary models too.
tar -xzf tessdata-fast.tar.gz --no-same-owner --no-same-permissions --strip-components=1 \
    -C "$resources/tessdata" --wildcards --no-wildcards-match-slash -- '*/[a-z]*.traineddata' '*/LICENSE'
python3 - "$site" "$resources" <<'PY'
"""Apply the package-specific resource and rootless Podman adjustments."""

import hashlib
import json
import sys
from pathlib import Path

site = Path(sys.argv[1])
resources = Path(sys.argv[2])
languages = json.loads((resources / "ocr-languages.json").read_text())
missing = [code for code in sorted(set(languages.values()))
           if not (resources / "tessdata" / f"{code}.traineddata").is_file()]
if not languages or missing:
    raise SystemExit(f"Missing OCR language models: {', '.join(missing)}")

def replace(path: Path, before: str, after: str) -> None:
    source = path.read_text()
    if source.count(before) != 1:
        raise SystemExit(f"Unexpected upstream code in {path}")
    path.write_text(source.replace(before, after))

path = site / "dangerzone/container_utils.py"
replace(path, '''import json
''', '''import hashlib
import json
''')
replace(path, '''import subprocess
''', '''import stat
import subprocess
import tempfile
''')
replace(path, '''TIMEOUT_KILL = 5  # Timeout in seconds until the kill command returns.
''', '''PODMAN_SOCKET = Path(f"/run/user/{os.getuid()}/podman/podman.sock")
PODMAN_CLIENT = Path("/app/lib/flatpark-podman/bin/podman-remote")
SUPPORTED_PODMAN_VERSION = "6.2.1"
TIMEOUT_KILL = 5  # Timeout in seconds until the kill command returns.
''')
replace(path, '''    query = "{{.Client.Version}}"

    try:
        version = podman.run(["version", "-f", query])
        assert isinstance(version, str)
    except Exception as e:
        msg = f"Could not get the version of Podman: {e}"
        raise RuntimeError(msg) from e
''', '''    version = check_podman_versions(podman)
''')
replace(path, '''        return src
''', '''        # Remote Podman opens the policy on the host. Traverse the cache path
        # without following symlinks and publish only a complete private file.
        try:
            return stage_seccomp_policy(src)
        except OSError as e:
            raise errors.ContainerException(
                f"Could not stage Dangerzone's seccomp profile: {e}"
            ) from e
''')
replace(path, '''def create_containers_conf() -> Path:
''', '''def stage_seccomp_policy(src: Path) -> Path:
    policy_dir = SECCOMP_PATH.parent
    if not policy_dir.is_absolute() or len(policy_dir.parts) < 2 or ".." in policy_dir.parts:
        raise OSError("Expected an absolute cache path without parent traversal")
    policy = src.read_bytes()
    flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    fd = os.open("/", flags)
    try:
        for part in policy_dir.parts[1:]:
            try:
                os.mkdir(part, mode=0o700, dir_fd=fd)
            except FileExistsError:
                pass
            child = os.open(part, flags, dir_fd=fd)
            os.close(fd)
            fd = child
            directory = os.fstat(fd)
            if directory.st_uid not in (0, os.getuid()) or directory.st_mode & 0o022:
                raise OSError(f"Unsafe permissions on cache path component {part!r}")
        if directory.st_uid != os.getuid() or stat.S_IMODE(directory.st_mode) != 0o700:
            raise OSError("The seccomp cache directory must be private (mode 0700)")

        dst = policy_dir / f"{hashlib.sha256(policy).hexdigest()}.json"
        with tempfile.NamedTemporaryFile(dir=f"/proc/self/fd/{fd}", delete=False) as tmp:
            name = Path(tmp.name).name
            try:
                tmp.write(policy)
                tmp.close()
                os.replace(name, dst.name, src_dir_fd=fd, dst_dir_fd=fd)
            finally:
                try:
                    os.unlink(name, dir_fd=fd)
                except FileNotFoundError:
                    pass
        return dst
    finally:
        os.close(fd)


def check_podman_versions(podman: PodmanCommand) -> str:
    try:
        versions = json.loads(podman.run(["version", "--format", "json"], timeout=10))
        client, server = (versions[side]["Version"] for side in ("Client", "Server"))
    except (CommandError, OSError, subprocess.TimeoutExpired, ValueError, KeyError, TypeError) as e:
        raise errors.ContainerException(
            f"Could not read the client and server versions from {PODMAN_SOCKET}: {e}"
        ) from e
    if client != SUPPORTED_PODMAN_VERSION or server != SUPPORTED_PODMAN_VERSION:
        raise errors.ContainerException(
            f"This Dangerzone package requires Podman {SUPPORTED_PODMAN_VERSION} "
            f"on both sides (client: {client}, server: {server})."
        )
    return client


def create_containers_conf() -> Path:
''')
source = path.read_text()
start = source.index("@functools.cache\ndef init_podman_command()")
end = source.index("def list_image_digests()", start)
if hashlib.sha256(source[start:end].encode()).hexdigest() != "8bbc04e319c95e2743e61b946402aa69fdbecb1e03657421f9966da9ba6e9960":
    raise SystemExit(f"Unexpected upstream Podman initialization in {path}")
replace(path, source[start:end], '''@functools.cache
def init_podman_command() -> PodmanCommand:
    if Settings().custom_runtime_specified():
        raise errors.ContainerException(
            "Custom Podman executables are unsupported in the Dangerzone Flatpak."
        )
    if not os.access(PODMAN_CLIENT, os.X_OK):
        raise errors.ContainerException("Install the org.flatpark.Podman Flatpak extension.")
    if not PODMAN_SOCKET.is_socket():
        raise errors.ContainerException(
            "The host rootless Podman socket is unavailable. Run "
            "'systemctl --user start podman.socket' on the host and restart Dangerzone."
        )
    env = os.environ.copy()
    for key in ("CONTAINER_HOST", "CONTAINER_CONNECTION", "CONTAINER_SSHKEY"):
        env.pop(key, None)
    options = PodmanCommand.GlobalOptions(url=f"unix://{PODMAN_SOCKET}")
    podman = PodmanCommand(path=PODMAN_CLIENT, env=env, options=options)
    check_podman_versions(podman)
    try:
        host = json.loads(podman.run(["info", "--format", "json"], timeout=10))["host"]
        security = host["security"]
        if security["rootless"] is not True or security["seccompEnabled"] is not True:
            raise errors.ContainerException(
                "Dangerzone requires a rootless host Podman service with seccomp enabled."
            )
    except (CommandError, OSError, subprocess.TimeoutExpired, ValueError, KeyError, TypeError) as e:
        raise errors.ContainerException(
            f"The host Podman service could not report its security capabilities: {e}"
        ) from e
    return podman


''')
replace(path, '''    if (
        progress_callback
        and platform.system() == "Linux"
        and not Settings().custom_runtime_specified()
    ):
        try:
            with api.service(podman) as socket_path:
                api.pull(socket_path, reference, progress_callback)
            return
        except (ServiceTerminated, ServiceTimeout) as e:
            log.warning(f"Pulling without progress reporting: {e}")
''', '''    check_podman_versions(podman)
    if progress_callback:
        try:
            api.pull(PODMAN_SOCKET, reference, progress_callback)
            return
''')
replace(path, '''import sys
''', '')
replace(path, '''from dangerzone.podman.errors.exceptions import PodmanNotInstalled

''', '')
replace(path, '''from .podman.errors import CommandError, PodmanError, ServiceTerminated, ServiceTimeout
''', '''from .podman.errors import CommandError, PodmanError
''')
replace(path, '''    get_tails_socks_proxy,
''', '')
replace(path, '''    linux_system_is,
''', '')

path = site / "dangerzone/isolation_provider/container.py"
replace(path, '''        security_args += ["--network=none"]
''', '''        security_args += ["--network=none", "--http-proxy=false"]
        security_args += ["--mount=type=tmpfs,destination=/run/secrets,tmpfs-mode=0555"]
''')

path = site / "dangerzone/util.py"
replace(path, '''            prefix = Path(sys.prefix) / "share" / "dangerzone"
''', '''            prefix = Path("/app/extra/dangerzone/usr/share/dangerzone")
''')
replace(path, '''        Path("/usr/share/tessdata/"),  # on some Debian
''', '''        get_resource_path("tessdata"),
        Path("/usr/share/tessdata/"),  # on some Debian
''')
PY
for wheel in ./*.whl; do
    bsdtar -xf "$wheel" --no-same-owner --no-same-permissions -C "$site"
done
test -x "$resources/vendor/cosign"
rm dangerzone.deb tessdata-fast.tar.gz ./*.whl
