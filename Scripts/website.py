#!/usr/bin/env python3
"""Checks the site of Hey Reachy in `docs/`. It needs only Python.

website.py check   compares the site with the app and looks for mistakes
website.py store   asks the App Store which version people have, and compares it with the site

GitHub Pages builds the site with Jekyll, so the check reads the sources and not a build.
`docs/_data/site.json` has the values that change with a release:
version         the version of the app in Apps/Project.swift
released        the version in the App Store for iPhone and iPad
robotSoftware   `testedVersion` in DaemonCompatibility.swift
notReleased     for each version that people do not have yet, the words that must not be on the page
"""

import html.parser
import json
import pathlib
import re
import sys
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
SKILL = "Follow .claude/skills/hey-reachy-site/SKILL.md"
STORE = "https://itunes.apple.com/lookup?id=6799644194"
FACTS = {
    "version": ("Apps/Project.swift", r'"MARKETING_VERSION": "([^"]+)"'),
    "robotSoftware": ("Sources/ReachyKit/Model/DaemonCompatibility.swift", r'testedVersion = "([^"]+)"'),
}
# App Store Connect and older links point at these addresses.
ADDRESSES = {"support.md": "/support.html", "privacy.md": "/privacy.html"}


class Page(html.parser.HTMLParser):
    """Collects the files that the browser loads, the links, and the images without a size or a text."""

    def __init__(self):
        super().__init__()
        self.loads, self.links, self.ids, self.poor = [], [], set(), []

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        self.ids.add(a.get("id"))
        if tag == "a" and a.get("href"):
            self.links.append(a["href"])
        if tag == "link":
            self.loads.append(a.get("href"))
        self.loads += [a[key] for key in ("src", "poster") if a.get(key)]
        self.loads += [part.split()[0] for part in (a.get("srcset") or "").split(",") if part.strip()]
        if tag == "img" and not ("alt" in a and a.get("width") and a.get("height")):
            self.poor.append(a.get("src"))


def numbers(version):
    return tuple(int(part) for part in version.split("."))


def problems(root=ROOT):
    docs = root / "docs"
    values = json.loads((docs / "_data/site.json").read_text())
    errors = []
    for key, (name, pattern) in FACTS.items():
        match = re.search(pattern, (root / name).read_text())
        found = match[1] if match else None
        if found != values[key]:
            errors.append(f"site.json: {key} is {values[key]}, but {name} has {found}. {SKILL}")
    if numbers(values["released"]) > numbers(values["version"]):
        errors.append(f"site.json: released is {values['released']}, but the app has only {values['version']}")

    for name, address in ADDRESSES.items():
        if f"permalink: {address}\n" not in (docs / name).read_text():
            errors.append(f"{name}: the address {address} must not change, because App Store Connect points at it")

    # The first page as the browser gets it, without the tags that Jekyll adds.
    text = (docs / "_layouts/default.html").read_text().replace("{{ content }}", (docs / "index.html").read_text())
    text = re.sub(r"\{% include (\S+) %\}", lambda m: (docs / "_includes" / m[1]).read_text(), text)
    for key in re.findall(r"site\.data\.site\.(\w+)", text):
        if key not in values:
            errors.append(f"index.html: site.json has no {key}")
    sources = {"index.html": text} | {name: (docs / name).read_text() for name in ("support.md", "_config.yml")}
    for version, words in values["notReleased"].items():
        if numbers(version) <= numbers(values["released"]):
            errors.append(f"site.json: people have {version} now. Describe its functions, and remove it from notReleased")
            continue
        for word in words:
            for name, source in sources.items():
                if word.lower() in source.lower():
                    errors.append(f'{name}: "{word}" comes with {version}, so the page must not name it yet')
    if "not affiliated" not in text:
        errors.append("index.html: the statement about Pollen Robotics and Hugging Face is missing")

    page = Page()
    page.feed(text)
    loads = page.loads + re.findall(r"url\(\s*['\"]?([^'\")]+)", (docs / "assets/site.css").read_text())
    for item in loads:
        if re.match(r"(\w+:)?//|\w+:", item):
            errors.append(f"the page loads {item}: all files must come from the site itself")
        elif not (docs / item).is_file():
            errors.append(f"the file docs/{item} is missing")
    for link in page.links:
        anchor = re.fullmatch(r"(?:index\.html)?#(.+)", link)
        if anchor and anchor[1] not in page.ids:
            errors.append(f"index.html: no target for {link}")
    errors += [f"index.html: {src} needs alt, width and height" for src in page.poor]
    return errors


def store():
    with urllib.request.urlopen(STORE, timeout=20) as answer:
        people = json.load(answer)["results"][0]["version"]
    site = json.loads((ROOT / "docs/_data/site.json").read_text())["released"]
    return [] if people == site else [f"the App Store has {people}, but the site says {site}. {SKILL}"]


def main():
    commands = {"check": problems, "store": store}
    command = sys.argv[1] if len(sys.argv) > 1 else "check"
    if command not in commands:
        sys.exit(__doc__)
    errors = commands[command]()
    print("\n".join(errors) or "The site agrees with the app.")
    sys.exit(1 if errors else 0)


if __name__ == "__main__":
    main()
