#!/usr/bin/env python3
"""يضبط web/index.html و web/manifest.json (المولَّدين بـ flutter create)
ليناسبا تطبيقًا عربيًا من اليمين لليسار قابلًا للإضافة إلى الشاشة الرئيسية."""
import json
import pathlib
import re
import shutil
import subprocess

TITLE = "تام — سجل المنتسبين"
DESC = "سجل منتسبي نقابة تحالف أساتذة موريتانيا"
THEME = "#0D5344"

idx = pathlib.Path("web/index.html")
s = idx.read_text(encoding="utf-8")
s = re.sub(r"<html[^>]*>", '<html lang="ar" dir="rtl">', s, count=1)
s = re.sub(r"<title>.*?</title>", f"<title>{TITLE}</title>", s, count=1, flags=re.S)
s = re.sub(r'(<meta name="description" content=")[^"]*(")', rf"\g<1>{DESC}\g<2>", s, count=1)
s = re.sub(r'(<meta name="apple-mobile-web-app-title" content=")[^"]*(")', r"\g<1>تام\g<2>", s, count=1)
if 'name="theme-color"' not in s:
    s = s.replace("</head>", f'  <meta name="theme-color" content="{THEME}">\n</head>', 1)
# Give visitors immediate, lightweight feedback before the Flutter engine loads.
splash = """
  <style>
    #tam-startup { position: fixed; inset: 0; display: grid; place-items: center;
      background: #f1f8f6; color: #0d5344; font: 16px system-ui, sans-serif;
      text-align: center; padding: 20px; box-sizing: border-box; z-index: 9999; }
    #tam-startup strong { display: block; font-size: 24px; margin-bottom: 12px; }
    #tam-start-retry { border: 0; border-radius: 10px; padding: 12px 24px;
      color: white; background: #0d5344; font: inherit; margin-top: 12px; }
    #tam-start-retry[hidden], #tam-start-help[hidden] { display: none; }
    #tam-start-help { margin: 14px auto; display: grid; gap: 12px; }
    #tam-start-help a { color: inherit; text-underline-offset: 4px; }
    #tam-startup p { max-width: 30rem; line-height: 1.7; }
    @media (prefers-color-scheme: dark) {
      #tam-startup { background: #12342e; color: #e2f5ed; }
    }
  </style>
  <div id="tam-startup" dir="rtl">
    <div role="status" aria-live="polite">
      <strong>تام — سجل المنتسبين</strong>
      <p id="tam-start-status">جارٍ تحميل التطبيق…</p>
      <button id="tam-start-retry" hidden onclick="location.reload()">إعادة المحاولة</button>
      <div id="tam-start-help" hidden>
        <a href="?compat=1">تشغيل بمحرك العرض المتوافق</a>
        <a href="diagnostic.html">فحص الاتصال وتوافق الهاتف</a>
      </div>
      <noscript>يجب تفعيل JavaScript لتشغيل التطبيق.</noscript>
    </div>
  </div>
"""
s = s.replace("<body>", "<body>" + splash, 1)
s = s.replace("</head>", '  <link rel="preload" href="main.dart.js" as="script">\n</head>', 1)
# Distinguish newly deployed entry points without clearing browser databases or sessions.
revision = subprocess.check_output(["git", "rev-parse", "--short", "HEAD"], text=True).strip()
s = s.replace('src="flutter_bootstrap.js"', f'src="flutter_bootstrap.js?v={revision}"')
# Handle a failed bootstrap download before its own error handlers can run.
s = s.replace('async></script>', """async onerror="document.getElementById('tam-start-status').textContent='تعذّر تنزيل التطبيق. تحقق من الاتصال بالإنترنت.'; document.getElementById('tam-start-retry').hidden=false"></script>""", 1)
shutil.copyfile(pathlib.Path(__file__).with_name("flutter_bootstrap.js"), "web/flutter_bootstrap.js")
shutil.copyfile(pathlib.Path(__file__).with_name("tam_diagnostic.html"), "web/diagnostic.html")
idx.write_text(s, encoding="utf-8")

mf = pathlib.Path("web/manifest.json")
m = json.loads(mf.read_text(encoding="utf-8"))
m.update({
    "name": TITLE,
    "short_name": "تام",
    "description": DESC,
    "lang": "ar",
    "dir": "rtl",
    "display": "standalone",
    "theme_color": THEME,
    "background_color": "#FFFFFF",
})
mf.write_text(json.dumps(m, ensure_ascii=False, indent=2), encoding="utf-8")
print("web/index.html + web/manifest.json configured")
