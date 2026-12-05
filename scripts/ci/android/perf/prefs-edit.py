#!/usr/bin/env python3

# Prints the app's SharedPreferences file with settings removed or set.
# Usage: prefs-edit.py <prefs .xml> [-<name>] [<type>:<name>=<value>]...   type: string, boolean, int, long

import sys
import xml.etree.ElementTree as ET


def main():
    path, edits = sys.argv[1], sys.argv[2:]
    with open(path, "rb") as f:
        prefs = ET.fromstring(f.read().strip())
    for edit in edits:
        if edit.startswith("-"):
            name, kind, value = edit[1:], None, None
        else:
            kind, _, rest = edit.partition(":")
            name, _, value = rest.partition("=")
            if kind not in ("string", "boolean", "int", "long"):
                sys.exit(f"error: unknown type in {edit}")
        for old in prefs.findall(f"*[@name='{name}']"):
            prefs.remove(old)
        if kind == "string":
            ET.SubElement(prefs, kind, name=name).text = value
        elif kind:
            ET.SubElement(prefs, kind, name=name, value=value)
    print("<?xml version='1.0' encoding='utf-8' standalone='yes' ?>")
    print(ET.tostring(prefs, encoding="unicode"))


main()
