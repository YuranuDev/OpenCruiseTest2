#!/usr/bin/env python3
"""設定の名前に使っている漢字の読みが、SettingsReadings.js の表にあるかを調べる(無いと、ローマ字で探せない)。

使い方: python3 scripts/check-readings.py
"""
import glob
import os
import re
import sys

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "app", "qml", "settings")
table = open(os.path.join(root, "SettingsReadings.js"), encoding="utf-8").read()
words = sorted(re.findall(r'"([^"]*[\u4e00-\u9fff][^"]*)": "', table), key=len, reverse=True)
missing = {}
for path in sorted(glob.glob(os.path.join(root, "**", "*.qml"), recursive=True)):
    text = open(path, encoding="utf-8").read()
    for line in re.findall(r"\b(?:label|title|soundLabel): *(.*)", text):
        for label in re.findall(r'"([^"]+)"', line):
            rest = label
            for w in words:
                rest = rest.replace(w, " ")
            for kanji in re.findall(r"[\u4e00-\u9fff]+", rest):
                missing.setdefault(kanji, set()).add(f"{label} ({os.path.basename(path)})")
for kanji, where in sorted(missing.items()):
    print(f"{kanji}: {', '.join(sorted(where)[:3])}")
print(f"{len(missing)} missing" if missing else "ok")
sys.exit(1 if missing else 0)
