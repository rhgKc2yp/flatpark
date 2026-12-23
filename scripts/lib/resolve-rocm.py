#!/usr/bin/env python3
"""Append the newest complete stable ROCm 10.0 SDK to a resolver's JSON."""
import json
import re
import sys
from concurrent.futures import ThreadPoolExecutor
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import urldefrag, urljoin
from urllib.request import Request, urlopen

INDEX = "https://stable.repo.amd.com/rocm/core/whl-next/"
ALIAS = "https://stable.repo.amd.com/rocm/whl-next/"
TARGETS = ("908 90a 942 950 1010 1011 1012 1030 1031 1032 1033 1034 "
           "1035 1036 1100 1101 1102 1103 1150 1151 1152 1200 1201").split()
PROJECTS = {"rocm-core.whl": "rocm-sdk-core",
            "rocm-libraries.whl": "rocm-sdk-libraries",
            **{f"rocm-gfx{t}.whl": f"rocm-sdk-device-gfx{t}" for t in TARGETS}}


def wheel(project, version, base=INDEX):
    return f"{base}{project}/{project.replace('-', '_')}-{version}-py3-none-linux_x86_64.whl"


class WheelIndex(HTMLParser):
    def __init__(self, project):
        super().__init__()
        self.project = project
        self.versions = {}

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if tag != "a" or "data-yanked" in attrs or not attrs.get("href"):
            return
        url, digest = urldefrag(urljoin(INDEX + self.project + "/", attrs["href"]))
        match = re.fullmatch(re.escape(self.project.replace("-", "_"))
                             + r"-(10\.0\.\d+)-py3-none-linux_x86_64\.whl",
                             url.rsplit("/", 1)[-1])
        if not match:
            return
        version = match[1]
        if url not in (wheel(self.project, version), wheel(self.project, version, ALIAS)):
            raise ValueError(f"Unexpected ROCm wheel URL: {url}")
        if digest and not re.fullmatch(r"sha256=[0-9a-f]{64}", digest):
            raise ValueError(f"Invalid ROCm digest: {url}")
        if version in self.versions:
            raise ValueError(f"Duplicate ROCm wheel: {url}")
        self.versions[version] = digest.removeprefix("sha256=") or None


def index(project):
    parser = WheelIndex(project)
    with urlopen(INDEX + project + "/", timeout=20) as response:
        parser.feed(response.read().decode())
    return parser.versions


def resolve(manifest):
    # Read the current pins to preserve ordering and alias URLs, and never downgrade.
    block = manifest.split("# BEGIN MANAGED EXTRA-DATA", 1)[1].split("# END MANAGED EXTRA-DATA", 1)[0]
    pins = dict(re.findall(r"filename: (rocm-[\w]+\.whl)\s+only-arches:[^\n]*\n"
                           r"(?:\s+- x86_64\n)?\s+url: (\S+)", block))
    if pins.keys() != PROJECTS.keys():
        raise ValueError("Expected the complete ROCm SDK wheel set in the managed block")
    old = set()
    for name, url in pins.items():
        version = url.rsplit("/", 1)[-1].split("-")[1]
        if not re.fullmatch(r"10\.0\.\d+", version) or url not in (
                wheel(PROJECTS[name], version), wheel(PROJECTS[name], version, ALIAS)):
            raise ValueError(f"Unexpected pinned ROCm wheel: {url}")
        old.add(version)
    if len(old) != 1:
        raise ValueError("Mixed pinned ROCm versions")
    version_key = lambda v: tuple(map(int, v.split(".")))
    with ThreadPoolExecutor(max_workers=8) as pool:
        indexes = dict(zip(pins, pool.map(index, (PROJECTS[name] for name in pins))))
        common = set.intersection(*(set(versions) for versions in indexes.values()))
        if not common or version_key(max(common, key=version_key)) < version_key(next(iter(old))):
            raise ValueError("No complete stable ROCm 10.0 SDK at or above the pinned version")
        version = max(common, key=version_key)

        def source(name):
            url = pins[name] if version in old else wheel(PROJECTS[name], version, ALIAS)
            # AMD's index does not always publish hashes. HEAD supplies the size
            # that lets update-pins detect dependency-only updates without a download.
            with urlopen(Request(url, method="HEAD"), timeout=20) as response:
                size = int(response.headers["Content-Length"])
            if size <= 0:
                raise ValueError(f"Invalid ROCm wheel size: {url}")
            result = dict(filename=name, arch="x86_64", url=url, size=size)
            if digest := indexes[name][version]:
                result["sha256"] = digest
            return result

        return list(pool.map(source, pins))


if __name__ == "__main__":
    release = json.load(sys.stdin)
    release["sources"].extend(resolve(Path(sys.argv[1]).read_text()))
    print(json.dumps(release))
