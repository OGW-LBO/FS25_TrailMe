"""Prueft FS25_TrailMe und packt die ZIP.

Die ZIP bleibt in diesem Ordner und wird nicht in den Mods-Ordner kopiert.
"""

import os
import re
import xml.dom.minidom
import zipfile

os.chdir(os.path.dirname(os.path.abspath(__file__)))

MOD_NAME = "FS25_TrailMe"
ICON = "icon_TrailMe.dds"
DESC_VERSION = "117"
MAX_LINES = 450
LANGUAGES = {"de", "en", "fr"}
FORBIDDEN = ("pcall", "xpcall", "load", "loadstring", "collectgarbage")


def languages(node):
    return {k.tagName for k in node.childNodes if k.nodeType == k.ELEMENT_NODE}


dom = xml.dom.minidom.parse("modDesc.xml")
assert dom.documentElement.getAttribute("descVersion") == DESC_VERSION

scripts = [k.getAttribute("filename") for tag in ("specialization", "sourceFile")
           for k in dom.getElementsByTagName(tag)]
on_disk = [os.path.join(folder, name).replace(os.sep, "/")
           for folder, _, names in os.walk("scripts") for name in names]
assert sorted(scripts) == sorted(on_disk), "modDesc und scripts/ passen nicht zusammen"

texts = {}
for node in dom.getElementsByTagName("text"):
    name = node.getAttribute("name")
    if name:
        assert name not in texts, "l10n doppelt: %s" % name
        assert languages(node) == LANGUAGES, "Sprache fehlt bei %s" % name
        texts[name] = node
for tag in ("title", "description"):
    assert languages(dom.getElementsByTagName(tag)[0]) == LANGUAGES, "Sprache fehlt bei %s" % tag

for node in dom.getElementsByTagName("helpLines")[0].getElementsByTagName("*"):
    for attribute in ("title", "text"):
        value = node.getAttribute(attribute)
        assert not value.startswith("$l10n_") or value[6:] in texts, "Hilfe-Text fehlt: %s" % value

for name in scripts:
    with open(name, encoding="utf-8") as file:
        code = file.read()
    assert code.count("\n") <= MAX_LINES, "%s ist zu lang" % name
    for call in FORBIDDEN:
        assert not re.search(r"\b%s\s*\(" % call, code), "%s nutzt %s()" % (name, call)

assert os.path.getsize(ICON) == 131200

zip_name = MOD_NAME + ".zip"
with zipfile.ZipFile(zip_name, "w", zipfile.ZIP_DEFLATED) as archive:
    for name in ["modDesc.xml", ICON] + scripts:
        archive.write(name, name)
print("%s: %d Bytes, %d Skripte, %d Texte" % (zip_name, os.path.getsize(zip_name), len(scripts), len(texts)))
