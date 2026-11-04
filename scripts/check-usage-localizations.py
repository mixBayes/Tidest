#!/usr/bin/env python3
"""Check usage-statistics strings in all five app languages."""
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LANGUAGES = ("en", "zh-Hans", "zh-Hant", "ja", "ko")
PAIR = re.compile(r'^("(?:[^"\\]|\\.)*")\s*=\s*("(?:[^"\\]|\\.)*");\s*$', re.M)
sources = [*ROOT.glob("tidest/*Usage*.swift")]
required = {"操作统计", "Tidest 操作", "全局使用", "全局统计设置"}
for source in sources:
    contents = re.sub(r"// BEGIN INTERNAL STRINGS.*?// END INTERNAL STRINGS", "", source.read_text(), flags=re.S)
    for literal in re.findall(r'"([^"\n\\]*)"', contents):
        if re.search(r"[\u4e00-\u9fff]", literal):
            required.add(literal)
errors = []
for language in LANGUAGES:
    table = {}
    for key, value in PAIR.findall((ROOT / "tidest" / f"{language}.lproj" / "Localizable.strings").read_text()):
        key, value = json.loads(key), json.loads(value)
        if key in table:
            errors.append(f"{language}: duplicate key: {key}")
        table[key] = value
        if sorted(re.findall(r"%(?:\d+\$)?[@diuf]", key)) != sorted(re.findall(r"%(?:\d+\$)?[@diuf]", value)):
            errors.append(f"{language}: placeholder mismatch: {key}")
    for missing in sorted(required - table.keys()):
        errors.append(f"{language}: missing key: {missing}")
    print(f"{language}: {len(required)} required usage keys checked")
if errors:
    raise SystemExit("\n".join(errors))
print("Usage localization checks passed.")
