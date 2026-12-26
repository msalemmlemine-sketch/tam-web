#!/usr/bin/env python3
"""Assert the actual report PDF has closing debt table and approval on its last page."""
import subprocess
import sys
import unicodedata

def normalized(s):
    return " ".join("".join(c for c in unicodedata.normalize("NFKC", s) if unicodedata.category(c) != "Cf").split())

for path in sys.argv[1:]:
    extracted = subprocess.check_output(["pdftotext", "-layout", path, "-"], text=True)
    pages = [normalized(page) for page in extracted.split("\f") if page.strip()]
    assert pages, path
    last = pages[-1]
    assert "الديون حسب سنة الاستحقاق" in last, f"{path}: closing table missing"
    assert "الاعتماد الإداري" in last, f"{path}: approval missing"
    assert "الديون المتبقية" in last, f"{path}: final debt table header missing"
    assert all("الاعتماد الإداري" not in page for page in pages[:-1]), f"{path}: approval not unique"
    assert "تشفيرياً مستقلاً" not in last, f"{path}: technical note in report"
    print(f"{path}: closing debt table and approval share last page ({len(pages)} total)")
