"""Verify the imported Magpie Remote snapshot in memory. Downloads only the locked upstream ZIP."""
import collections
import io
import json
from pathlib import Path, PurePosixPath
import re
import subprocess
import sys
import urllib.request
import zipfile

ROOT = Path(__file__).resolve().parents[1]
source = json.loads((ROOT / "upstream/LOCK.json").read_text())["importedSources"][0]
assert source["repository"] == "zxfccmm4/magpie-remote" and re.fullmatch(r"[a-f0-9]{40}", source["commit"])
url = f"{source['url']}/archive/{source['commit']}.zip"
counts = collections.Counter()
methods = re.compile(rb"\bfunc\s+(test\w+)\s*\(")


def raster_chunks(data):
    """Only non-rendering metadata was removed. Retain order and bytes of all rendering chunks."""
    offset = 8
    while offset < len(data):
        length = int.from_bytes(data[offset:offset + 4], "big") + 12
        tag = data[offset + 4:offset + 8]
        if tag not in (b"eXIf", b"iTXt", b"tEXt", b"zTXt", b"tIME"):
            yield data[offset:offset + length]
        offset += length


with urllib.request.urlopen(url, timeout=60) as response, zipfile.ZipFile(io.BytesIO(response.read())) as archive:
    for entry in archive.infolist():
        parts = PurePosixPath(entry.filename).parts[1:]
        if entry.is_dir() or not parts:
            continue
        relative = "/".join(parts).replace("MagpieRemote", "MagpieOmni")
        target = ROOT / relative
        if target.name in ("LiquidTabOverflowMenu.swift", "MagpieCompactShellController.swift"):
            target = ROOT / "MagpieOmniTests/UpstreamNavigation" / target.name
        if parts[0] not in ("MagpieRemote", "MagpieRemoteTests") and target.suffix != ".png":
            continue
        assert target.is_file(), relative
        before, after = archive.read(entry), target.read_bytes()
        if target.suffix == ".swift":
            counts["original Swift files"] += 1
            tests = methods.findall(before)
            assert set(tests).issubset(methods.findall(after)), relative
            counts["original XCTest methods"] += len(tests)
        elif target.suffix == ".png":
            assert list(raster_chunks(before)) == list(raster_chunks(after)), relative
            counts["PNG rendering data preserved"] += 1
        elif target.suffix == ".xcstrings":
            old, new = (json.loads(data)["strings"] for data in (before, after))
            assert len(new) >= len(old), relative
            # Punctuation, path, endpoint and fixture sanitization may rename catalog keys.
            def locale_counts(strings):
                return collections.Counter(tag for item in strings.values() for tag in item.get("localizations", {}))
            assert not (locale_counts(old) - locale_counts(new)), relative
            counts["original localization keys"] += len(old)
        elif target.suffix in (".svg", ".json"):
            assert before == after, relative
            counts["identical vector/catalog assets"] += 1
print(source["commit"], dict(counts))

if "--check-heads" in sys.argv:
    for ledger in sorted((ROOT / 'upstream/memory').glob('*.json')):
        upstream = json.loads(ledger.read_bytes())
        remote = subprocess.check_output(['git', 'ls-remote', '--exit-code', 'https://github.com/' + upstream['repository'],
                                          'refs/heads/' + upstream['trackingBranch']], text=True, timeout=45)
        assert remote.split()[0] == upstream['newSha'], upstream['repository'] + ' has advanced'
        print(upstream['repository'], upstream['trackingBranch'], upstream['newSha'])
