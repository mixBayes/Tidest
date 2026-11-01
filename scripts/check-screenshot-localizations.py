#!/usr/bin/env python3
"""Check screenshot translations, duplicate keys, and format placeholders."""
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LANGUAGES = ("en", "zh-Hans", "zh-Hant", "ja", "ko")
PAIR = re.compile(r'^("(?:[^"\\]|\\.)*")\s*=\s*("(?:[^"\\]|\\.)*");\s*$', re.M)
REQUIRED = {
    "截图", "截图快捷键", "用于截图和显示窗口预览",
    "框选屏幕内容，标注后复制或保存", "拖动框选，单击选择窗口；按 Esc 取消。",
    "未开启时无法截图，窗口预览显示应用图标，仍可照常切换窗口。",
    "这个快捷键用于截图，请选择其他快捷键。", "截图需要屏幕录制权限",
    "请在系统设置中允许 Tidest 录制屏幕，然后重新截图。", "前往设置",
}
for source in ROOT.glob("tidest/Screenshot*.swift"):
    for literal in re.findall(r'"([^"\n\\]*)"', source.read_text()):
        if re.search(r"[\u4e00-\u9fff]", literal):
            REQUIRED.add(literal)

errors = []
for language in LANGUAGES:
    table = {}
    path = ROOT / "tidest" / f"{language}.lproj" / "Localizable.strings"
    for key, value in PAIR.findall(path.read_text()):
        key, value = json.loads(key), json.loads(value)
        if key in table:
            errors.append(f"{language}: duplicate key: {key}")
        table[key] = value
        if sorted(re.findall(r"%(?:\d+\$)?[@diuf]", key)) != sorted(re.findall(r"%(?:\d+\$)?[@diuf]", value)):
            errors.append(f"{language}: placeholder mismatch: {key}")
    for missing in sorted(REQUIRED - table.keys()):
        errors.append(f"{language}: missing key: {missing}")
    print(f"{language}: {len(REQUIRED)} required screenshot keys checked")
if errors:
    raise SystemExit("\n".join(errors))
print("Screenshot localization checks passed.")
