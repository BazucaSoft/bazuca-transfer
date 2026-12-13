"""Writes python3-deps.json, the Flatpak module with paramiko and what it needs, from PyPI:
python3 packaging/python-deps.py > packaging/python3-deps.json

cryptography, bcrypt and PyNaCl come as abi3 wheels (one per architecture, any Python 3); cffi is built from its
source (it depends on the runtime's Python version); the rest are pure Python."""
import json
import sys
import urllib.request

PINS = {"paramiko": "3.5.1", "cryptography": "44.0.2", "bcrypt": "4.3.0", "pynacl": "1.5.0", "cffi": "1.17.1",
        "pycparser": "2.22"}
ARCHES = {"x86_64": "x86_64", "aarch64": "aarch64"}


def files(name, version):
    with urllib.request.urlopen(f"https://pypi.org/pypi/{name}/{version}/json", timeout=30) as response:
        return json.load(response)["urls"]


def source(entry, arch=None):
    result = {"type": "file", "url": entry["url"], "sha256": entry["digests"]["sha256"]}
    if arch:
        result["only-arches"] = [arch]
    return result


def pick(entries, predicate):
    matches = [e for e in entries if predicate(e["filename"])]
    if not matches:
        raise SystemExit(f"no file matches among {[e['filename'] for e in entries]}")
    return min(matches, key=lambda e: len(e["filename"]))


sources = []
for name, version in PINS.items():
    entries = files(name, version)
    if name in ("paramiko", "pycparser"):
        sources.append(source(pick(entries, lambda f: f.endswith("py3-none-any.whl"))))
    elif name == "cffi":
        sources.append(source(pick(entries, lambda f: f.endswith(".tar.gz"))))
    else:
        for arch in ARCHES:
            sources.append(source(pick(entries, lambda f, a=arch: "abi3" in f and "manylinux" in f and a in f
                                       and "musllinux" not in f), arch))

module = {
    "name": "python3-deps",
    "buildsystem": "simple",
    "build-commands": [
        'pip3 install --verbose --exists-action=i --no-index --find-links="file://${PWD}" --prefix=${FLATPAK_DEST} '
        '--no-build-isolation ' + " ".join(f"{n}=={v}" for n, v in PINS.items())
    ],
    "sources": sources,
}
json.dump(module, sys.stdout, indent=2)
print()
