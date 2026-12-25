"""Generate offline tooltip packs from a local unicode-org/cldr release-49-1 tree.

Run python3 scripts/generate-translations.py /path/to/cldr-release-49-1.
The keys travel with the packs so updating emoji-data.json independently
cannot shift translations onto different emoji. Missing keys use English.
"""
import json
import sys
from pathlib import Path
from xml.etree import ElementTree as ET

common = Path(sys.argv[1]) / "common"
src = Path(__file__).resolve().parents[1] / "src"
dest = src / "translations"
dest.mkdir(exist_ok=True)


def write(name, value):
    text = json.dumps(value, ensure_ascii=False, separators=(",", ":"))
    (dest / (name + ".json")).write_text(text + "\n", encoding="utf8")


def read(name):
    return json.loads((src / name).read_text(encoding="utf8"))


def entries(folder, locale, element, key, kind=None):
    path = common / folder / (locale + ".xml")
    if not path.exists():
        return {}
    return {
        item.get(key): item.text for item in ET.parse(path).iter(element)
        if not item.get("alt") and not item.get("menu")
        and item.text and item.text not in ("↑↑↑", "∅∅∅")
        and (kind is None or item.get("type") == kind)
    }


parents = {}
for group in ET.parse(common / "supplemental/supplementalData.xml").find("parentLocales"):
    for child in group.get("locales").split():
        parents[child] = group.get("parent")


def ancestry(locale):
    while locale != "root":
        yield locale
        locale = parents.get(locale, locale.rpartition("_")[0] or "root")


english = {key.replace("\ufe0f", ""): name for key, name in read("emoji-data.json")["emojis"].items()}
flags = read("subdivision-flags.json")["names"]
keys = [*english, *flags]
write("keys", keys)
locales = {"en": len(english)}
flags_only = []
countries = {
    key: "".join(chr(ord(c) - 0x1F1E6 + ord("A")) for c in key)
    for key in english if len(key) == 2 and all("🇦" <= char <= "🇿" for char in key)
}
sources = ("annotations", "annotationsDerived", "subdivisions")
available = {file.stem for folder in sources for file in (common / folder).glob("*.xml")}

for locale in sorted(available - {"en", "root"}):
    names, places = {}, {}
    label, pattern = "flag", "{0}: {1}"
    for parent in reversed(list(ancestry(locale))):
        for folder in sources[:2]:
            names.update(entries(folder, parent, "annotation", "cp", "tts"))
        places.update(entries("subdivisions", parent, "subdivision", "type"))
        places.update(entries("main", parent, "territory", "type"))
        label = entries("main", parent, "characterLabel", "type").get("flag", label)
        pattern = entries("main", parent, "characterLabelPattern", "type").get("category-list", pattern)

    # Where annotations are incomplete, CLDR territory names still identify flags.
    for key, region in countries.items():
        if region in places:
            names.setdefault(key, pattern.format(label, places[region]))

    # Keep only differences. The flag label and punctuation are shared by all subdivisions.
    values = [names.get(k) if names.get(k) != v else None for k, v in english.items()]
    values.extend(places.get(k) if places.get(k) != v else None for k, v in flags.items())
    while values and values[-1] is None:
        values.pop()
    if not values:
        continue
    tag = locale.replace("_", "-").replace("-VALENCIA", "-valencia")
    locales[tag] = sum(k in names for k in english)
    if not any(
        translated and "flag" not in name
        for name, translated in zip(english.values(), values)
    ):
        flags_only.append(tag)
    write(tag, {"flag": pattern.format(label, ""), "names": values})

aliases = {}
for child in parents:
    for parent in ancestry(child):
        tag = parent.replace("_", "-")
        if tag in locales:
            if child != parent:
                aliases[child.replace("_", "-")] = tag
            break
write("index", {"locales": locales, "aliases": aliases, "flagsOnly": flags_only})

# Some browsers ship reduced locale data. Keep readable fallback labels in
# the popup only, independent of the worker's translation index.
languages = entries("main", "en", "language", "type")
qualifiers = {}
for element in ("script", "territory", "variant"):
    qualifiers.update(entries("main", "en", element, "type"))


def display_name(tag):
    if tag == "en-001":
        return "English (International)"
    language, *parts = tag.split("-")
    if not parts:
        return languages[language]
    details = ", ".join(qualifiers[part if len(part) <= 4 else part.upper()] for part in parts)
    return f"{languages[language]} ({details})"


labels = {tag: display_name(tag) for tag in locales}
(src / "popup/language-names.json").write_text(
    json.dumps(labels, ensure_ascii=False, indent=2) + "\n", encoding="utf8"
)

print(f"{len(locales)} locales, {len({tag.split('-')[0] for tag in locales})} languages")
