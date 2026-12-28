"""Create a private Mac identity and provision the local Xcode build."""
import hashlib, json, os, plistlib, secrets, ssl, subprocess
from pathlib import Path
os.umask(0o077)
root = Path(__file__).resolve().parents[1]
state = Path.home()/".codex"/"skydive-local"
state.mkdir(mode=0o700, parents=True,exist_ok=True)
state.chmod(0o700)
cert = state/'mac.pem'
if not cert.exists():
    subprocess.run(['openssl','req','-x509','-newkey','rsa:3072','-nodes','-days','365',
                    '-keyout',state/'mac.key','-out',cert,'-subj','/CN=Skydive Local'],check=True,stderr=subprocess.PIPE)
token = state/'phone.key'
if not token.exists():
    token.write_text(secrets.token_hex(32))
host = os.environ.get('SKYDIVE_IP') or subprocess.check_output(['ipconfig','getifaddr','en0'],text=True).strip()
(root/'Config'/'CodexLocal.plist').write_bytes(plistlib.dumps(dict(host=host,token=token.read_text(),
    pin=hashlib.sha256(ssl.PEM_cert_to_DER_cert(cert.read_text())).hexdigest())))
print('Configured',host)

if os.environ.get('SKYDIVE_DEVICE') and os.environ.get('SKYDIVE_BUNDLE'):
    (state/'device.json').write_text(json.dumps(dict(device=os.environ['SKYDIVE_DEVICE'],bundle=os.environ['SKYDIVE_BUNDLE'])))
