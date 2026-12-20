"""Generate a Sparkle feed with per-release asset URLs for GitHub downloads."""

import re
import shutil
import subprocess
import sys
from pathlib import Path
from tempfile import TemporaryDirectory
from urllib.parse import quote
from xml.etree.ElementTree import TreeBuilder
from xml.parsers import expat

VERSION = r"[0-9]+(?:\.[0-9]+){1,2}"
SPARKLE_NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"


def required_child(item, name):
    children = item.findall(name)
    if len(children) != 1:
        raise ValueError(f"Expected exactly one {name} in a Sparkle item")
    return children[0]


def github_feed(data, base, product, release):
    # Keep byte offsets so only enclosure URLs change. Serializing XML again
    # can change embedded release notes, comments and whitespace.
    offsets = {}
    tree = TreeBuilder()
    parser = expat.ParserCreate()

    def start(name, attributes):
        element = tree.start(name, attributes)
        if name == "enclosure":
            offsets[element] = parser.CurrentByteIndex

    parser.StartElementHandler = start
    parser.EndElementHandler = tree.end
    parser.CharacterDataHandler = tree.data
    parser.Parse(data, True)
    root = tree.close()
    if root.tag != "rss" or root.get("xmlns:sparkle") != SPARKLE_NS:
        raise ValueError("Expected a Sparkle RSS feed")

    edits = []
    versions = set()
    for item in root.findall("channel/item"):
        version = required_child(item, "sparkle:shortVersionString").text or ""
        build = required_child(item, "sparkle:version").text or ""
        if not re.fullmatch(VERSION, version) or not re.fullmatch(r"[0-9]+", build):
            raise ValueError("Missing or invalid Sparkle version or build")
        versions.add(version)
        archive = required_child(item, "enclosure")
        assets = [(archive, f"{product}-{version}.zip")]
        for deltas in item.findall("sparkle:deltas"):
            for delta in deltas.findall("enclosure"):
                source = delta.get("sparkle:deltaFrom", "")
                if not re.fullmatch(r"[0-9]+", source):
                    raise ValueError(f"Invalid delta source for {version}")
                assets.append((delta, f"{product}{build}-{source}.delta"))

        for enclosure, name in assets:
            offset = offsets.pop(enclosure)
            url = enclosure.get("url", "")
            asset = quote(name)
            if not re.fullmatch(rf"{re.escape(base)}v{VERSION}/{re.escape(asset)}", url):
                raise ValueError(f"Unexpected download URL for {name}: {url}")
            target = f"{base}v{version}/{asset}"
            if target != url:
                tag = data[offset:data.index(b">", offset)]
                attr = re.search(rb"""\surl\s*=\s*(["'])([^"']+)\1""", tag)
                if not attr or attr[2] != url.encode():
                    raise ValueError(f"Cannot locate URL for {name}")
                edits.append((offset + attr.start(2), offset + attr.end(2), target.encode()))

    if release not in versions or offsets:
        raise ValueError(f"Missing release {release} or unexpected enclosure")
    for start, end, target in sorted(edits, reverse=True):
        data = data[:start] + target + data[end:]
    return data


def generate(bin_dir, account, base, product, version, directory):
    tools = Path(bin_dir)
    releases = Path(directory)
    github = re.fullmatch(r"https://github\.com/[^/]+/[^/]+/releases/download/", base)
    prefix = f"{base}v{version}/" if github else base
    command = [
        tools / "generate_appcast", "--account", account, "--download-url-prefix", prefix,
        "--embed-release-notes", "--maximum-deltas", "3",
    ]
    if not github:
        subprocess.run([*command, releases], check=True)
        return

    # Sparkle reads history from its output path and applies a single prefix to
    # every regenerated entry. Keep the old feed intact until all checks pass.
    feed = releases / "appcast.xml"
    with TemporaryDirectory(dir=releases / ".vx") as temporary:
        staged = Path(temporary) / feed.name
        if feed.exists():
            shutil.copyfile(feed, staged)
        subprocess.run([*command, "-o", staged, releases], check=True)
        generated = staged.read_bytes()
        corrected = github_feed(generated, base, product, version)
        if corrected != generated:
            staged.write_bytes(corrected)
            # A feed-level signature is separate from ZIP and delta signatures.
            if b"<!-- sparkle-signatures:\n" in generated.rsplit(b"</rss>", 1)[-1]:
                subprocess.run([tools / "sign_update", "--account", account, staged], check=True)
        staged.replace(feed)


if __name__ == "__main__":
    try:
        generate(*sys.argv[1:])
    except (ValueError, expat.ExpatError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f"Failed to generate appcast: {error}")
