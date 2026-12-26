#!/usr/bin/env python3
"""Checks translations: every L("...") in the code exists in every Resources/<language>.lproj, with the
same placeholders and nothing left over; WhatsNew.json has this version's notes, in every language; and every translated manual has the same structure as the
English one. Run after changing any text: python3 scripts/check-strings.py"""
import glob, json, os, plistlib, re, subprocess, sys
os.chdir(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
problems = []

def load(path):
    return plistlib.loads(subprocess.check_output(["plutil", "-convert", "xml1", "-o", "-", path]))

def placeholders(text):
    """Argument numbers used, e.g. {1, 2}; also flags anything that isn't %@, %1$@ or %%."""
    found, auto = [], 0
    for m in re.finditer(r"%(?:(\d+)\$)?(.)", text):
        if m.group(2) == "%" and not m.group(1): continue
        if m.group(2) != "@": return ["bad placeholder " + m.group(0)]
        auto += 1
        found.append(int(m.group(1) or auto))
    return sorted(set(found))

keys = {}  # key -> has arguments
for path in glob.glob("Sources/*/*.swift"):
    for m in re.finditer(r'\bL\("((?:[^"\\]|\\.)*)"(,)?', open(path, encoding="utf-8").read()):
        if "\\(" in m.group(1): problems.append(f"{path}: interpolation inside L(): {m.group(1)}")
        keys[m.group(1).replace('\\"', '"')] = bool(m.group(2))

info = load("Resources/Info.plist")
usage = {k for k in info if k.endswith("UsageDescription")}
languages = sorted(os.path.basename(p)[:-6] for p in glob.glob("Resources/*.lproj"))
for lang in languages:
    if lang == "en": continue
    strings = load(f"Resources/{lang}.lproj/Localizable.strings")
    for k in keys.keys() - strings.keys(): problems.append(f"{lang}: missing: {k}")
    for k in strings.keys() - keys.keys(): problems.append(f"{lang}: not used in the code: {k}")
    for k in keys.keys() & strings.keys():
        if keys[k] and placeholders(k) != placeholders(strings[k]):
            problems.append(f"{lang}: placeholders differ: {k} -> {strings[k]}")
    if set(load(f"Resources/{lang}.lproj/InfoPlist.strings")) != usage: problems.append(f"{lang}: InfoPlist.strings keys differ")

version = info["CFBundleShortVersionString"]
notes = json.load(open("Resources/WhatsNew.json", encoding="utf-8"))
if version not in notes: problems.append(f"WhatsNew.json: nothing for {version}")
for v, texts in notes.items():
    if sorted(texts) != languages: problems.append(f"WhatsNew.json {v}: languages are {sorted(texts)}, not {languages}")
    if len({len(items) for items in texts.values()}) != 1 or not all(texts.values()) or not all(
            set(i) - {"picture"} == {"title", "text"} and all(i.values()) for items in texts.values() for i in items):
        problems.append(f"WhatsNew.json {v}: every language needs the same number of items, each with a title and a text")
    if len({tuple(i.get("picture") for i in items) for items in texts.values()}) != 1:
        problems.append(f"WhatsNew.json {v}: the pictures differ between languages")

def skeleton(path):
    html = open(path, encoding="utf-8").read()
    body = html[html.index("<body"):]
    body = re.sub(r'<p class="ai-note">.*?</p>', "", body)  # translations only, checked below
    # Inline emphasis may move around in translation; everything structural must match.
    return [t for t in re.findall(r"<(/?[a-z0-9]+)", body) if t.strip("/") not in ("b", "span")]
for lang in languages:
    if lang == "en": continue
    page = f"docs/manual/manual-{lang}.html"
    if not os.path.exists(page): problems.append(f"{lang}: no {page}")
    elif skeleton(page) != skeleton("docs/manual/manual.html"): problems.append(f"{page}: structure differs from manual.html")
    elif 'class="ai-note"' not in open(page, encoding="utf-8").read(): problems.append(f"{page}: no AI translation note")

print("\n".join(problems) if problems else f"{len(keys)} strings OK in {', '.join(languages)}")
sys.exit(bool(problems))
