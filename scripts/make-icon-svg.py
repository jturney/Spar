#!/usr/bin/env python3
# Draws a Linux app icon: an Adwaita symbolic icon in white on a rounded square of the accent
# color, as scripts/make-icon.swift draws an SF Symbol for macOS and scripts/make-icon.ps1 a Segoe
# Fluent Icons glyph for Windows. Used by scripts/package-linux.sh, inside the GNOME SDK, which
# has the Adwaita icons.
#
#   python3 scripts/make-icon-svg.py <symbolic icon name> <output.svg>
#
# The icon is a scalable SVG, which the desktop draws at every size it needs.

import os
import re
import sys
import xml.etree.ElementTree as ElementTree

SVG = "http://www.w3.org/2000/svg"
ElementTree.register_namespace("", SVG)

# The accent color token's light value, --spar-color-accent, and the deeper blue it fades to.
ACCENT = "#2563EB"
DEEPER = "#1E40AF"
SIZE = 256
INSET = SIZE / 32
RADIUS = SIZE * 0.22
GLYPH = SIZE * 0.5


def fail(message):
    sys.stderr.write(f"make-icon-svg: {message}\n")
    sys.exit(1)


def find(name):
    """The icon's file in an Adwaita theme on the data path."""
    folders = (os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share").split(":")
    for folder in folders:
        theme = os.path.join(folder, "icons", "Adwaita")
        for root, _, files in os.walk(theme):
            if name + ".svg" in files:
                return os.path.join(root, name + ".svg")
    return None


def whiten(element):
    """Paints every filled or stroked shape white, leaving its opacity as it is."""
    for attribute in ("fill", "stroke"):
        value = element.get(attribute)
        if value and value != "none":
            element.set(attribute, "#ffffff")
    style = element.get("style")
    if style:
        style = re.sub(r"(^|;)\s*(fill|stroke)\s*:\s*(?!none)[^;]+", r"\1\2:#ffffff", style)
        element.set("style", style)
    for child in element:
        whiten(child)


def main():
    if len(sys.argv) != 3:
        fail("usage: make-icon-svg.py <symbolic icon name> <output.svg>")
    name, output = sys.argv[1], sys.argv[2]
    source = find(name)
    if source is None:
        fail(f"there's no Adwaita icon named {name}")
    glyph = ElementTree.parse(source).getroot()
    view_box = glyph.get("viewBox") or f"0 0 {glyph.get('width', '16')} {glyph.get('height', '16')}"

    icon = ElementTree.Element(
        f"{{{SVG}}}svg",
        {"width": str(SIZE), "height": str(SIZE), "viewBox": f"0 0 {SIZE} {SIZE}"})
    gradient = ElementTree.SubElement(
        ElementTree.SubElement(icon, f"{{{SVG}}}defs"), f"{{{SVG}}}linearGradient",
        {"id": "spar-accent", "gradientUnits": "userSpaceOnUse",
         "x1": "0", "y1": f"{INSET:g}", "x2": "0", "y2": f"{SIZE - INSET:g}"})
    ElementTree.SubElement(gradient, f"{{{SVG}}}stop", {"offset": "0", "stop-color": ACCENT})
    ElementTree.SubElement(gradient, f"{{{SVG}}}stop", {"offset": "1", "stop-color": DEEPER})
    ElementTree.SubElement(
        icon, f"{{{SVG}}}rect",
        {"x": f"{INSET:g}", "y": f"{INSET:g}", "width": f"{SIZE - 2 * INSET:g}",
         "height": f"{SIZE - 2 * INSET:g}", "rx": f"{RADIUS:g}", "fill": "url(#spar-accent)"})
    # The symbolic icon in the middle, at half the size; symbolic icons are drawn centered on
    # their grid, so its own frame centers it.
    offset = (SIZE - GLYPH) / 2
    frame = ElementTree.SubElement(
        icon, f"{{{SVG}}}svg",
        {"x": f"{offset:g}", "y": f"{offset:g}", "width": f"{GLYPH:g}", "height": f"{GLYPH:g}",
         "viewBox": view_box})
    for child in glyph:
        if child.tag in (f"{{{SVG}}}title", f"{{{SVG}}}metadata"):
            continue
        whiten(child)
        frame.append(child)
    ElementTree.ElementTree(icon).write(output, encoding="utf-8", xml_declaration=True)


main()
