"""Local Windows provisioning. All keys stay under the current user's profile."""
from datetime import datetime,timedelta,timezone
import os,secrets
from cryptography import x509
from cryptography.hazmat.primitives import hashes,serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from bridge import STATE

def provision():
    os.umask(0o077)
    STATE.mkdir(mode=0o700,parents=True,exist_ok=True)
    for name in ['phone.key','local.key']:
        path=STATE/name
        if not path.exists(): path.write_text(secrets.token_hex(32))
    if (STATE/'mac.pem').exists() and (STATE/'mac.key').exists(): return
    key=rsa.generate_private_key(public_exponent=65537,key_size=2048)
    now=datetime.now(timezone.utc)
    cn=x509.Name([x509.NameAttribute(x509.NameOID.COMMON_NAME,'Skydive Local')])
    cert=(x509.CertificateBuilder().subject_name(cn).issuer_name(cn)
          .public_key(key.public_key()).serial_number(x509.random_serial_number())
          .not_valid_before(now-timedelta(minutes=5)).not_valid_after(now+timedelta(days=365))
          .add_extension(x509.BasicConstraints(ca=True,path_length=0),critical=True)
          .sign(key,hashes.SHA256()))
    (STATE/'mac.key').write_bytes(key.private_bytes(serialization.Encoding.PEM,serialization.PrivateFormat.PKCS8,serialization.NoEncryption()))
    (STATE/'mac.pem').write_bytes(cert.public_bytes(serialization.Encoding.PEM))

if __name__=='__main__': provision()
