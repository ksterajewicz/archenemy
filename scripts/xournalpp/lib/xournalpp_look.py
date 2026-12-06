#!/usr/bin/env python3
"""
archenemy — scala wygląd rice'a z konfiguracją Xournal++ użytkownika (XP1, 2026-12-06).

Woła go scripts/xournalpp/rice-look.sh (po Super+T i w install.sh [9]); sam nic
nie sprawdza o procesie xournalpp — to robi skrypt powłoki.

Zasada (pułapka „cały folder”): ~/.config/xournalpp to STAN programu (ostatnie
pliki, okna, urządzenia, własne paski), który Xournal++ przepisuje przy wyjściu.
Rice go nie linkuje. Ten moduł zmienia w settings.xml WYŁĄCZNIE klucze wyglądu:
  - zawsze (rice je posiada): colorPalette, themeVariant, backgroundColor,
    selectionBorderColor, selectionMarkerColor, activeSelectionColor,
    w pageTemplate tylko backgroundColor i kolory kratki f1/af1
    (backgroundTypeConfig), kolor narzędzi pen i text (atrament palety —
    po przejściu z jasnego rice'a na ciemny czarny pisak byłby niewidoczny);
  - tylko za pierwszym razem (--first): selectedToolbar=archenemy
    i backgroundType=graph (kratka) w pageTemplate — potem wybór użytkownika.
Reszta pliku (inne właściwości, <data> urządzeń, przycisków, narzędzi) zostaje.
toolbar.ini: sekcja [archenemy] z config/xournalpp/toolbar.ini dopisywana tylko,
gdy jej nie ma. Zapis atomowy (plik tymczasowy w tym samym katalogu + rename);
błąd odczytu = kod 1 i nic nie zapisane.

Formaty sprawdzone w źródle Xournal++ 1.3.8 (tag v1.3.8):
  settings.xml — Settings.cpp (parseItem/save: <settings><property name value/>,
    kolory uint32 dziesiętnie z alfą, themeVariant useSystem|forceLight|forceDark),
  pageTemplate — PageTemplateSettings.cpp (xoj/template, klucz=wartość w liniach),
  backgroundTypeConfig — BackgroundConfig.cpp (k=v po przecinku, f1/af1 szesnastkowo),
  narzędzia — ToolHandler.cpp (<data name="tools"><data name="pen"><attribute
    name="color" type="hex"/>), toolbar.ini — ToolbarModel.cpp (GKeyFile).

Użycie:
  xournalpp_look.py --look LOOK.conf --palette PALETTE.gpl --palette-path ŚCIEŻKA
      --settings settings.xml --toolbar toolbar.ini --toolbar-template SZABLON [--first]
"""

import argparse
import os
import re
import sys
import tempfile
import xml.etree.ElementTree as ET

LOOK_KEYS = ("THEME", "PAPER", "GRID", "WORKSPACE", "ACCENT")
HEX_RE = re.compile(r"^#[0-9A-Fa-f]{6}$")
TOOLBAR_ID = "archenemy"
# Domyślny szablon strony Xournal++ 1.3.8 (Settings.cpp:204) — gdy klucza brak.
DEFAULT_TEMPLATE = ("xoj/template\ncopyLastPageSettings=true\nsize=595.275591x841.889764\n"
                    "backgroundType=lined\nbackgroundColor=#ffffff\n")


class LookError(Exception):
    pass


def read_look(path):
    look = {}
    with open(path, encoding="utf-8") as f:
        for n, line in enumerate(f, 1):
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            key, sep, value = line.partition("=")
            if not sep or key not in LOOK_KEYS:
                raise LookError(f"{path}:{n}: unknown line: {line}")
            look[key] = value
    missing = [k for k in LOOK_KEYS if k not in look]
    if missing:
        raise LookError(f"{path}: missing {', '.join(missing)}")
    if look["THEME"] not in ("dark", "light"):
        raise LookError(f"{path}: THEME must be dark or light")
    for k in LOOK_KEYS[1:]:
        if not HEX_RE.match(look[k]):
            raise LookError(f"{path}: {k} must be #RRGGBB")
    return look


def read_ink(path):
    """Pierwszy kolor palety GIMP (atrament) jako RRGGBB."""
    with open(path, encoding="utf-8") as f:
        lines = f.read().splitlines()
    if not lines or lines[0].strip() != "GIMP Palette":
        raise LookError(f"{path}: not a GIMP palette")
    for line in lines[1:]:
        parts = line.split()
        if len(parts) >= 3 and all(p.isdigit() for p in parts[:3]):
            r, g, b = (int(p) for p in parts[:3])
            if max(r, g, b) > 255:
                raise LookError(f"{path}: RGB above 255")
            return f"{r:02x}{g:02x}{b:02x}"
    raise LookError(f"{path}: no colour")


def argb(hex_rgb):
    """#RRGGBB → uint32 dziesiętnie z pełną alfą, jak Settings::savePropertyUnsigned."""
    return str(0xFF000000 | int(hex_rgb.lstrip("#"), 16))


def set_property(root, name, value):
    for el in root.findall("property"):
        if el.get("name") == name:
            el.set("value", value)
            return
    ET.SubElement(root, "property", {"name": name, "value": value})


def get_property(root, name):
    for el in root.findall("property"):
        if el.get("name") == name:
            return el.get("value")
    return None


def child_data(parent, name):
    for el in parent.findall("data"):
        if el.get("name") == name:
            return el
    return ET.SubElement(parent, "data", {"name": name})


def set_tool_color(root, tool, hex_rgb):
    tools = child_data(root, "tools")
    t = child_data(tools, tool)
    value = "ff" + hex_rgb.lower()
    for at in t.findall("attribute"):
        if at.get("name") == "color":
            at.set("type", "hex")
            at.set("value", value)
            return
    ET.SubElement(t, "attribute", {"name": "color", "type": "hex", "value": value})


def merge_template(tpl, look, first):
    lines = (tpl or DEFAULT_TEMPLATE).split("\n")
    if not lines or lines[0] != "xoj/template":
        lines = DEFAULT_TEMPLATE.split("\n")
    body = [ln for ln in lines[1:] if ln]
    entries = []
    for ln in body:
        k, _, v = ln.partition("=")
        entries.append([k, v])

    def put(key, value):
        for e in entries:
            if e[0] == key:
                e[1] = value
                return
        entries.append([key, value])

    def get(key):
        for k, v in entries:
            if k == key:
                return v
        return None

    put("backgroundColor", look["PAPER"].lower())
    if first:
        put("backgroundType", "graph")
    grid = look["GRID"].lstrip("#").lower()
    cfg = [p for p in (get("backgroundTypeConfig") or "").split(",") if p]
    cfg = [p for p in cfg if p.partition("=")[0] not in ("f1", "af1")]
    cfg += [f"f1={grid}", f"af1={grid}"]
    put("backgroundTypeConfig", ",".join(cfg))
    return "xoj/template\n" + "".join(f"{k}={v}\n" for k, v in entries)


def atomic_write(path, data):
    d = os.path.dirname(path) or "."
    fd, tmp = tempfile.mkstemp(prefix=os.path.basename(path) + ".", dir=d)
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(data)
        if os.path.exists(path):
            os.chmod(tmp, os.stat(path).st_mode & 0o777)
        os.replace(tmp, path)
    except BaseException:
        if os.path.exists(tmp):
            os.unlink(tmp)
        raise


def merge_settings(path, look, ink, palette_path, first):
    if os.path.exists(path):
        try:
            parser = ET.XMLParser(target=ET.TreeBuilder(insert_comments=True))
            root = ET.parse(path, parser=parser).getroot()
        except ET.ParseError as e:
            raise LookError(f"{path}: not valid XML ({e}) — left as it is")
        if root.tag != "settings":
            raise LookError(f"{path}: root is <{root.tag}>, not <settings> — left as it is")
    else:
        root = ET.Element("settings")
    set_property(root, "colorPalette", palette_path)
    set_property(root, "themeVariant", "forceDark" if look["THEME"] == "dark" else "forceLight")
    set_property(root, "backgroundColor", argb(look["WORKSPACE"]))
    for key in ("selectionBorderColor", "selectionMarkerColor", "activeSelectionColor"):
        set_property(root, key, argb(look["ACCENT"]))
    set_property(root, "pageTemplate", merge_template(get_property(root, "pageTemplate"), look, first))
    if first:
        set_property(root, "selectedToolbar", TOOLBAR_ID)
    for tool in ("pen", "text"):
        set_tool_color(root, tool, ink)
    ET.indent(root)
    atomic_write(path, ET.tostring(root, encoding="UTF-8", xml_declaration=True) + b"\n")


def merge_toolbar(path, template):
    with open(template, encoding="utf-8") as f:
        tpl = f.read()
    if os.path.exists(path):
        with open(path, encoding="utf-8") as f:
            cur = f.read()
        if re.search(r"^\s*\[" + re.escape(TOOLBAR_ID) + r"\]\s*$", cur, re.M):
            return False
        sep = "" if not cur or cur.endswith("\n\n") else ("\n" if cur.endswith("\n") else "\n\n")
        atomic_write(path, (cur + sep + tpl).encode("utf-8"))
    else:
        atomic_write(path, tpl.encode("utf-8"))
    return True


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[1])
    ap.add_argument("--look", required=True)
    ap.add_argument("--palette", required=True)
    ap.add_argument("--palette-path", required=True)
    ap.add_argument("--settings", required=True)
    ap.add_argument("--toolbar", required=True)
    ap.add_argument("--toolbar-template", required=True)
    ap.add_argument("--first", action="store_true")
    a = ap.parse_args(argv)
    try:
        look = read_look(a.look)
        ink = read_ink(a.palette)
        merge_settings(a.settings, look, ink, a.palette_path, a.first)
        added = merge_toolbar(a.toolbar, a.toolbar_template)
    except (LookError, OSError) as e:
        print(f"xournalpp look: {e}", file=sys.stderr)
        return 1
    print(f"settings.xml: look keys merged ({look['THEME']})"
          + ("; toolbar 'archenemy' added" if added else ""))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
