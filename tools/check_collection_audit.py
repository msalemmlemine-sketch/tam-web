#!/usr/bin/env python3
"""Inspect a representative 43-institution synthetic PDF."""
import sys, subprocess, unicodedata
raw = subprocess.check_output(["pdftotext","-layout",sys.argv[1],"-"],text=True)
def norm(s):
    return " ".join("".join(c for c in unicodedata.normalize("NFKC",s) if unicodedata.category(c)!="Cf").split())
pages=[norm(p) for p in raw.split("\f") if p.strip()]
text=" ".join(pages)
for phrase in [
    "مقارنة المستحق والمقبوض حسب المقاطعة",
    "التطور الشهري للمقبوضات",
    "تسوية جزئية",
    "دون تسوية مسجلة",
    "المؤسسات دون استحقاق في السنة المختارة",
    "حالة التواصل",
    "MRU",
    "المؤسسات الأدنى في نسبة التسوية",
    "التوزيع الشهري للاشتراكات",
]:
    assert phrase in text, f"Missing {phrase}"
assert "الديون حسب سنة الاستحقاق" in pages[-1] and "الاعتماد الإداري" in pages[-1]
for i,page in enumerate(pages,1):
    print(f"Page {i}: {len(page)} characters; start {page[:150]}")
assert len(pages) <= 10, f"Layout too long: {len(pages)} pages"
print(f"43 synthetic institutions: {len(pages)} pages; charts, classifications, separate non-due list and closing table verified")
