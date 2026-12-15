"""Write the browser's public configuration during deploy; never accept a privileged key."""
import base64
import json
import os
import pathlib
import sys
key = os.environ.get('SUPABASE_PUBLISHABLE_KEY', '').strip()
valid = key.startswith('sb_publishable_')
if not valid and key.startswith('eyJ'):
    try:
        payload = key.split('.')[1]
        claims = json.loads(base64.urlsafe_b64decode(payload + '=' * (-len(payload) % 4)))
        valid = claims.get('role') == 'anon' and claims.get('ref') == 'bgimwyrnzujnnumdgpvf'
    except (IndexError, ValueError, TypeError, AttributeError):
        valid = False
if not valid:
    sys.exit('A project public/anon key is required; never use a privileged key.')
pathlib.Path(sys.argv[1]).write_text('window.TAM_CARD_PUBLIC = Object.freeze(' +
    json.dumps({'publishableKey':key}, ensure_ascii=True) + ');\n', encoding='utf-8')
