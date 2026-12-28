"""Codex desktop fallback when there is no codex executable in PATH."""
import os
from pathlib import Path
import shutil
import sys
import tempfile
import tomlkit

home=Path(os.environ.get('CODEX_HOME', Path.home()/'.codex'))
home.mkdir(parents=True, exist_ok=True)
config=home/'config.toml'
old=config.read_text(encoding='utf-8-sig') if config.exists() else ''
doc=tomlkit.parse(old)
if 'mcp_servers' not in doc:
    doc['mcp_servers']=tomlkit.table()
entry=tomlkit.table()
entry['command']=sys.executable
entry['args']=[str(Path(__file__).resolve().with_name('bridge.py'))]
doc['mcp_servers']['skydive']=entry
new=tomlkit.dumps(doc)
tomlkit.parse(new)
if old!=new:
    if config.exists():
        shutil.copy2(config,home/'config.toml.before-skydive')
    with tempfile.NamedTemporaryFile(mode='w',encoding='utf-8',dir=home,delete=False) as temp:
        temp.write(new)
    os.replace(temp.name,config)
