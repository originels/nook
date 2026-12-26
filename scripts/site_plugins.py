#!/usr/bin/env python3
"""Puts Nook's plugin list into the site's Explorer page, in the site's four languages.

Reads the app's catalog (PluginCatalog.swift, PluginModel.swift) and its translations
(Localizable.xcstrings), then rewrites the plugin data in docs/explorer.html, between
<!-- plugins --> and <!-- /plugins -->. The page picks the texts of its own language, so
these words stay out of site_langs.txt (short words like "music" would change the code of
the other pages). Run it after changing the catalog, then: python3 scripts/site_langs.py
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "apps/mac/Sources/Core/Plugins"
PAGE = ROOT / "docs/explorer.html"

# English texts of the app that read better another way on the site (French stays the app's).
ENGLISH = {
    "Tes actions du jour.": "Your stocks today.",
    "Lecture": "Playback",
    "Caméra miroir": "Camera mirror",
    "Agenda": "Events",
    "Calculs": "Math",
}

# German and Spanish texts of the app that read better another way on the site.
OTHER = {
    "Tes actions du jour.": {"de": "Deine Aktien heute."},
    "Lecture": {"es": "Reproducción"},
}

strings = json.loads((ROOT / "apps/mac/Resources/Localizable.xcstrings").read_text())["strings"]


def text(french):
    """The four languages of a text of the app."""
    found = strings.get(french, {}).get("localizations", {})
    value = lambda lang: found.get(lang, {}).get("stringUnit", {}).get("value")
    fix = OTHER.get(french, {})
    cells = [ENGLISH.get(french) or value("en"), french, fix.get("de") or value("de"), fix.get("es") or value("es")]
    if None in cells:
        sys.exit(f"No translation for « {french} » in Localizable.xcstrings")
    return dict(zip(("en", "fr", "de", "es"), cells))


def same(name):
    return dict.fromkeys(("en", "fr", "de", "es"), name)


catalog = (SRC / "PluginCatalog.swift").read_text()
model = (SRC / "PluginModel.swift").read_text()

plugins = []
for m in re.finditer(r'make\("(\w+)", (?:tr\("([^"]+)"\)|"([^"]+)"), tr\("([^"]+)"\), "[^"]+",(.*?)\n(?=\s*make\(|\s*\])', catalog, re.S):
    pid, rest = m[1], m[5]
    features = []
    for f in re.finditer(r'PluginFeature\("(\w+)", tr\("([^"]+)"\), sizeKB: (\d+)([^)]*)\)', rest):
        needs = re.search(r"needs: \[([^\]]*)\]", f[4])
        features.append({
            "id": f[1], "name": text(f[2]), "kb": int(f[3]),
            "required": "required: true" in f[4], "on": "onByDefault: false" not in f[4],
            "needs": [n.strip(" .") for n in needs[1].split(",")] if needs else [],
        })
    places = re.search(r"places: \[([^\]]*)\]", rest)[1]
    based = re.search(r'PluginBasedOn\(name: "([^"]+)", url: (\w+)\)', rest)
    plugins.append({
        "id": pid,
        "name": text(m[2]) if m[2] else same(m[3]),
        "summary": text(m[4]),
        "features": features,
        "places": [p.strip(" .") for p in places.split(",")],
        "beta": "beta: true" in rest,
        "basedOn": {"name": based[1], "url": re.search(rf'{based[2]} = URL\(string: "([^"]+)"', catalog)[1]} if based else None,
        "tags": [],
    })

for t in re.finditer(r'case "(\w+)":\s+return \[(.*?)\]', catalog):
    for p in plugins:
        if p["id"] == t[1]:
            p["tags"] = [text(x) for x in re.findall(r'tr\("([^"]+)"\)', t[2])]

permissions = {m[1]: text(m[2]) for m in re.finditer(r'case \.(\w+):\s+return tr\("([^"]+)"\)', model)}

data = json.dumps({"plugins": plugins, "permissions": permissions}, ensure_ascii=False, indent=1)
page = PAGE.read_text()
page, found = re.subn(r"<!-- plugins -->.*?<!-- /plugins -->",
                      lambda _: f'<!-- plugins --><script type="application/json" id="plugin-data">\n{data}\n</script><!-- /plugins -->',
                      page, flags=re.S)
if not found:
    sys.exit("docs/explorer.html has no <!-- plugins --> place")
PAGE.write_text(page)

print(f"{len(plugins)} plugins")
