#!/usr/bin/env python3
"""Run as alptrack-deploy once. Files live ONLY on the staging Ubuntu server."""
from pathlib import Path
import secrets

root = Path('/home/alptrack-deploy/alptrack-staging')
root.mkdir(mode=0o700, parents=True, exist_ok=True)
root.chmod(0o700)
files = [root / 'db.env', root / 'app.env']
if any(f.exists() for f in files):
    raise SystemExit('Configuration already exists; refusing to overwrite it')
password = secrets.token_hex(24)
app_secret = secrets.token_hex(32)
jwt_secret = secrets.token_hex(32)
values = {
    root / 'db.env': f'POSTGRES_USER=appuser\nPOSTGRES_PASSWORD={password}\nPOSTGRES_DB=appdb\n',
    root / 'app.env': (
        f'DATABASE_URL=postgresql+psycopg://appuser:{password}@db:5432/appdb\n'
        f'SECRET_KEY={app_secret}\nJWT_SECRET_KEY={jwt_secret}\nFLASK_DEBUG=False\n'
    ),
}
for path, data in values.items():
    with path.open('x') as out:
        out.write(data)
    path.chmod(0o600)
print('Staging DB and app configuration created; passwords are not displayed')
