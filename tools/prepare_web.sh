#!/usr/bin/env bash
set -euo pipefail
flutter create --platforms=web --org com.tam.mobile --project-name tam_mobile --no-pub .
if [ -f test/widget_test.dart ] && ! git ls-files --error-unmatch test/widget_test.dart >/dev/null 2>&1; then
  rm test/widget_test.dart
fi
flutter pub get
dart run sqflite_common_ffi_web:setup
test -s web/sqlite3.wasm
dart run flutter_launcher_icons -f web_launcher_icons.yaml
python3 tools/configure_web.py
