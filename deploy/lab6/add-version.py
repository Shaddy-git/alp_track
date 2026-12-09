#!/usr/bin/env python3
"""Apply /version endpoint to the current backend/app.py without replacing the file."""
from pathlib import Path

path = Path('backend/app.py')
source = path.read_text(encoding='utf-8')
if '@app.route("/version")' in source or "@app.route('/version')" in source:
    print('/version already exists; skipped')
    raise SystemExit(0)
anchor = '    # Глобальные обработчики ошибок (защита от утечки стек-трейсов)'
if anchor not in source:
    raise SystemExit('Could not locate insertion point: check backend/app.py manually')
if 'import os\n' not in source:
    source = 'import os\n' + source
route = '''    # ЛР6: версия именно запущенного образа
    @app.route('/version')
    def version():
        return jsonify({"app": "AlpTrack", "version": os.getenv("ALPTRACK_RELEASE", "dev")}), 200

'''
source = source.replace(anchor, route + anchor, 1)
path.write_text(source, encoding='utf-8')
print('Added GET /version to backend/app.py')
