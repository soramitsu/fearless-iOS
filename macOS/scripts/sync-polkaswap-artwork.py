#!/usr/bin/env python3
"""Copies Polkaswap's logo and the logos of its listed tokens into the Mac app.

    python3 -I macOS/scripts/sync-polkaswap-artwork.py [--check]

Both sources are pinned by commit and SHA-256. The app never downloads artwork:
an icon that arrived with the token list could imitate another token. Files are
named by SORA asset ID, never by symbol. --check compares without writing.
"""
import base64
import hashlib
import json
import pathlib
import re
import sys
import urllib.parse
import urllib.request

RAW = "https://raw.githubusercontent.com/sora-xor/"
WHITELIST = (
    RAW + "polkaswap-token-whitelist-config/aac95ad873dce1797ff018ffc537afcc08569cab/whitelist.json",
    "61e222c88a55cff25e4745d1515da6e2e68d9456e2c27eeff772e39166c9a268",
)
LOGO = (
    RAW + "polkaswap-exchange-web/edfac7be470bcc66dc3843926c97ee7ba908e541/src/components/shared/Logo/Polkaswap.vue",
    "4f9a6771cf76eb4a13dbd54f179753ccc4386552eeab5fba69dbde606bfa8534",
)
RESOURCES = pathlib.Path(__file__).resolve().parent.parent / "Packages/FearlessMacUI/Sources/DesignSystem/Resources"
# Scripts, event handlers, entities and anything that would load from outside the file.
UNSAFE = re.compile(
    r"<script|<foreignObject|<!ENTITY|\son[a-z]+\s*=|url\((?![\"']?#)|@import"
    r"|(?:xlink:)?href\s*=\s*[\"'](?!#|data:image/png;base64,)",
    re.IGNORECASE,
)


def fetch(source):
    url, digest = source
    with urllib.request.urlopen(url, timeout=40) as reply:
        data = reply.read()
    if hashlib.sha256(data).hexdigest() != digest:
        sys.exit(f"{url} does not match its pinned SHA-256")
    return data


def token_icons():
    files = {}
    for token in json.loads(fetch(WHITELIST)):
        address = token["address"].lower()
        if not re.fullmatch(r"0x[0-9a-f]{64}", address):
            sys.exit(f"bad asset ID {address!r}")
        head, _, body = token["icon"].partition(",")
        data = base64.b64decode(body) if head.endswith(";base64") else urllib.parse.unquote_to_bytes(body)
        if head.startswith("data:image/png"):
            kind = "png"
            if not data.startswith(b"\x89PNG\r\n\x1a\n"):
                sys.exit(f"{token['symbol']}: not a PNG")
        elif head.startswith("data:image/svg+xml"):
            kind = "svg"
            if UNSAFE.search(data.decode("utf-8")):
                sys.exit(f"{token['symbol']}: the SVG has a script or an outside reference")
        else:
            sys.exit(f"{token['symbol']}: unexpected icon type {head}")
        files[f"Icons/polkaswap/{address}.{kind}"] = data
    return files


def logo():
    """The site draws the name in the text colour and the flower in pink, so the app needs them apart."""
    source = fetch(LOGO).decode("utf-8")
    name = re.findall(r'<path\s+d="([^"]+)"\s+:fill="textColor"', source)
    flower = re.findall(r'<path\s+d="([^"]+)"\s+fill="(#ED145B)"', source)
    if (len(name), len(flower)) != (3, 8):
        sys.exit("the logo's shape changed")

    def svg(box, paths):
        width, height = box.split()[2:]
        body = "".join(f'<path d="{d}" fill="{fill}"/>\n' for d, fill in paths)
        return f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" viewBox="{box}" fill="none">\n{body}</svg>\n'.encode()

    return {
        "Brand/polkaswap-name.svg": svg("0 0 172 46", [(d, "#000000") for d in name]),
        "Brand/polkaswap-flower.svg": svg("133.6 0 38.46 38.46", flower),
    }


def main():
    files = {**token_icons(), **logo()}
    folder = RESOURCES / "Icons/polkaswap"
    extra = {f"Icons/polkaswap/{p.name}" for p in folder.glob("*")} - files.keys()
    if "--check" in sys.argv[1:]:
        wrong = [n for n, d in files.items() if not (RESOURCES / n).is_file() or (RESOURCES / n).read_bytes() != d]
        if wrong or extra:
            sys.exit(f"out of date: {len(wrong)} missing or different, {len(extra)} not listed")
    else:
        folder.mkdir(parents=True, exist_ok=True)
        for name, data in files.items():
            (RESOURCES / name).write_bytes(data)
        if extra:
            sys.exit(f"not in the list, remove by hand: {sorted(extra)}")
    print(f"{len(files)} files match Polkaswap's published artwork")


main()
