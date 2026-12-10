"""Refuse to build a production browser bundle with an admin key."""
import base64
import json
import os
import sys
from pathlib import Path
from urllib.parse import urlsplit

source = {k: os.environ.get(k, '').strip() for k in
          ('SUPABASE_URL', 'SUPABASE_PUBLISHABLE_KEY')}
url = urlsplit(source['SUPABASE_URL'])
if (url.scheme != 'https' or not url.hostname or url.username or url.password
        or url.query or url.fragment or url.path not in ('', '/')):
    raise SystemExit('Invalid HTTPS Supabase project URL')
key = source['SUPABASE_PUBLISHABLE_KEY']
if not key.startswith('sb_publishable_'):
    try:
        _, payload, _ = key.split('.')
        claims = json.loads(base64.urlsafe_b64decode(payload + '=' * (-len(payload) % 4)))
        if claims.get('role') != 'anon':
            raise ValueError()
    except (ValueError, TypeError, AttributeError):
        raise SystemExit('Configure a publishable key or legacy anon key, never a server key')
Path(sys.argv[1]).write_text(json.dumps(source))
