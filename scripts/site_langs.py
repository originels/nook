#!/usr/bin/env python3
"""Makes the French, German and Spanish pages of the site from the English ones.

Edit docs/*.html and scripts/site_langs.txt, then run: python3 scripts/site_langs.py
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DOCS = ROOT / "docs"
SITE = "https://originels.github.io/nook/"
LANGS = [("en", "English"), ("fr", "Français"), ("de", "Deutsch"), ("es", "Español")]
PAGES = ["index.html", "explorer.html", "support.html", "privacy.html"]
GLOBE = ('<svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.700" stroke-linecap="round" aria-hidden="true">'
         '<circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3c-5 5-5 13 0 18M12 3c5 5 5 13 0 18"/></svg>')
# The first visit follows the browser's language. A choice made in the menu always wins.
FOLLOW = ('<script>try {{ const kept = localStorage.getItem("nook-lang"), asked = kept || navigator.language.slice(0, 2); '
          'if (["fr", "de", "es"].includes(asked)) location.replace(asked + "/{page}" + location.hash); }} catch {{}}</script>')

CLOSE = ('<script>document.addEventListener("pointerdown", e => { const menu = document.querySelector(".lang"); '
         'if (!menu.contains(e.target)) menu.open = false; });</script>')


def read_table():
    table = []
    for number, line in enumerate((ROOT / "scripts/site_langs.txt").read_text().splitlines(), 1):
        if not line or line.startswith("#"):
            continue
        cells = line.split("|")
        if len(cells) != 4:
            sys.exit(f"site_langs.txt:{number}: 4 texts expected, {len(cells)} found")
        table.append(cells)
    # The longest first, so a short text never cuts a longer one.
    return sorted(table, key=lambda cells: -len(cells[0]))


def address(lang, page):
    return SITE + ("" if lang == "en" else lang + "/") + ("" if page == "index.html" else page)


def fill(html, name, inside):
    return re.sub(rf"<!-- {name} -->.*?<!-- /{name} -->", lambda _: f"<!-- {name} -->{inside}<!-- /{name} -->", html, flags=re.S)


def dress(html, lang, page):
    """The links between languages: for search engines in the head, for visitors in the bar."""
    up = "" if lang == "en" else "../"
    target = "" if page == "index.html" else page
    head = f'<link rel="canonical" href="{address(lang, page)}">'
    head += "".join(f'<link rel="alternate" hreflang="{code}" href="{address(code, page)}">' for code, _ in LANGS)
    head += f'<link rel="alternate" hreflang="x-default" href="{address("en", page)}">'
    if lang == "en":
        head += FOLLOW.format(page=target)
    links = ""
    for code, name in LANGS:
        href = (up + ("" if code == "en" else code + "/") + target) or "./"
        here = ' aria-current="true"' if code == lang else ""
        links += f'<a href="{href}" lang="{code}" hreflang="{code}"{here} onclick="try {{ localStorage.setItem(\'nook-lang\', \'{code}\') }} catch {{}}">{name}</a>'
    menu = f'<details class="lang"><summary class="nav-icon" aria-label="Language" title="Language">{GLOBE}</summary><div>{links}</div></details>' + CLOSE
    return fill(fill(html, "languages", head), "language menu", menu)


def main():
    table, used = read_table(), set()
    english = {page: dress((DOCS / page).read_text(), "en", page) for page in PAGES}
    for page, html in english.items():
        (DOCS / page).write_text(html)
    for column, (lang, _) in enumerate(LANGS[1:], 1):
        (DOCS / lang).mkdir(exist_ok=True)
        for page in PAGES:
            html = dress((DOCS / page).read_text(), lang, page)
            parts = []

            def keep(text):
                parts.append(text)
                return f"\x00{len(parts) - 1}\x00"

            for cells in table:
                source, text = cells[0], cells[column]
                if source.startswith("="):
                    pattern = re.escape(source[1:])
                    html, count = re.subn(pattern, lambda _: keep(text), html)
                else:
                    html, count = re.subn(r'(?<=[>"`])(\s*)' + re.escape(source) + r'(?=\s*[<"`])', lambda m: m[1] + keep(text), html)
                if count:
                    used.add(source)
            html = re.sub("\x00(\\d+)\x00", lambda m: parts[int(m[1])], html)
            html = html.replace('<html lang="en">', f'<html lang="{lang}">')
            html = re.sub(r'(href|src)="(assets/|site\.css)', r'\1="../\2', html)
            html = html.replace("<head>", "<head>\n  <!-- Made by scripts/site_langs.py: edit the English page instead. -->", 1)
            (DOCS / lang / page).write_text(html)
    unused = [cells[0] for cells in table if cells[0] not in used]
    if unused:
        sys.exit("Not found in the pages any more: " + " / ".join(unused))
    print(f"{len(PAGES)} pages × {len(LANGS)} languages, {len(table)} texts")


main()
