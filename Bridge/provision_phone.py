"""Install only when needed. Read signing material only from a user-selected folder."""
import argparse
import asyncio
from datetime import datetime,timezone
import hashlib
from pathlib import Path
import plistlib
import re
import secrets
import shutil
import subprocess
from tempfile import TemporaryDirectory
import urllib.request
import zipfile
from bridge import STATE
from discovery import choose,options

REPO='jiuyuesanqiu/skydive-codex'
IPA='Skydive-83-unsigned.ipa'
IPA_SHA='3e24dcf7a2620278d1168e331803566199daf658f49ccf6db5b55bb952e6cecc'
ZSIGN_SHA='6fb5e12a5b7179cfe7e729aa471b35ccf86474eba33d8203df119bf62bad77f7'

def verify(path,digest):
    if hashlib.sha256(path.read_bytes()).hexdigest()!=digest:
        raise ValueError('Unexpected file checksum: '+path.name)
    return path

def unsigned(folder):
    cache=STATE/'downloads'
    cache.mkdir(exist_ok=True)
    for p in (folder/IPA, cache/IPA):
        if p.is_file(): return verify(p,IPA_SHA)
    if not shutil.which('gh'):
        raise ValueError('Download '+IPA+' from the private build-83 release into '+str(cache)+' or log in with GitHub CLI.')
    subprocess.run(['gh','release','download','build-83','--repo',REPO,'--pattern',IPA,'--dir',str(cache)],check=True)
    return verify(cache/IPA,IPA_SHA)

def signer(temp):
    archive=temp/'zsign.zip'
    urllib.request.urlretrieve('https://github.com/zhlynn/zsign/releases/download/v1.1.3/zsign-windows-x64.zip',archive)
    with zipfile.ZipFile(verify(archive,ZSIGN_SHA)) as z:
        z.extractall(temp/'signer')
    return choose(list((temp/'signer').rglob('zsign.exe')),'zsign.exe')

def profile(data):
    # Metadata preflight only. iOS verifies Apple's signature at installation.
    i=data.index(b'<?xml')
    return plistlib.loads(data[i:data.index(b'</plist>',i)+8])

def profiles(folder,udid):
    found={}
    for path in folder.glob('*.mobileprovision'):
        p=profile(path.read_bytes())
        e=p['Entitlements']
        bundle=e['application-identifier'].split('.',1)[1]
        if bundle in found: raise ValueError('Duplicate provisioning profile. Use one per bundle.')
        if p['ExpirationDate'].replace(tzinfo=timezone.utc)<=datetime.now(timezone.utc):
            raise ValueError('Expired provisioning profile: '+path.name)
        if udid.lower() not in [d.lower() for d in p.get('ProvisionedDevices',[])]:
            raise ValueError('Target device missing from '+path.name)
        found[bundle]=(path,p)
    base=choose([b for b in found if b+'.tunnel' in found and b+'.activity' in found],'three matching profiles: B, B.tunnel, B.activity')
    group=[found[base+suffix] for suffix in ('','.tunnel','.activity')]
    if len({p['TeamIdentifier'][0] for _,p in group})!=1:
        raise ValueError('All profiles must belong to one Apple team')
    for path,p in group[:2]:
        if 'packet-tunnel-provider' not in p['Entitlements'].get('com.apple.developer.networking.networkextension',[]):
            raise ValueError('Missing packet-tunnel-provider: '+path.name)
    return base,group

def sign(folder,udid,temp):
    from cryptography.hazmat.primitives.serialization import pkcs12,Encoding,BestAvailableEncryption
    from prepare_ipa import prepare
    base,group=profiles(folder,udid)
    p12=choose([*folder.glob('*.p12'),*folder.glob('*.pfx')],'one P12/PFX')
    package=unsigned(folder)
    exe=signer(temp)
    raw=p12.read_bytes()
    try:
        key,cert,chain=pkcs12.load_key_and_certificates(raw,None)
    except ValueError:
        import getpass,sys
        if not sys.stdin.isatty():
            raise ValueError('Run the installer in a local interactive terminal for the P12 password. Never send it in chat.')
        pw=getpass.getpass('Local P12 password: ').encode()
        key,cert,chain=pkcs12.load_key_and_certificates(raw,pw)
    if not key or not cert or not all(cert.public_bytes(Encoding.DER) in p['DeveloperCertificates'] for _,p in group):
        raise ValueError('The signing certificate must match all three provisioning profiles')
    # Never pass the original password to a child process.
    password=secrets.token_hex(24)
    ephemeral=temp/'session.p12'
    ephemeral.write_bytes(pkcs12.serialize_key_and_certificates(None,key,cert,chain,BestAvailableEncryption(password.encode())))
    prepared=temp/'prepared.ipa'
    prepare(package,prepared,base)
    output=temp/'signed.ipa'
    args=[str(exe),'-k',str(ephemeral),'-p',password]
    for path,_ in group: args.extend(['-m',str(path)])
    try:
        result=subprocess.run([*args,'-o',str(output),str(prepared)],cwd=temp,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    finally:
        ephemeral.unlink(missing_ok=True)
    if result.returncode or not output.exists(): raise ValueError('Signing failed. Verify the Apple signing identity and extension profiles.')
    return output

def inspect(path):
    with zipfile.ZipFile(path) as z:
        paths=z.namelist()
        [main]=[n for n in paths if re.fullmatch('Payload/[^/]+[.]app/Info[.]plist',n)]
        app=plistlib.loads(z.read(main))
        base=app['CFBundleIdentifier']
        if app['CFBundleExecutable']!='CellUseDemo' or int(app['CFBundleVersion'])<81:
            raise ValueError('Expected Skydive Codex Build 81+')
        if base+'.probe.*' not in app.get('BGTaskSchedulerPermittedIdentifiers',[]):
            raise ValueError('Background task identifier does not match bundle')
        ids=set()
        for name in [main]+[n for n in paths if n.endswith('.appex/Info.plist')]:
            prefix=name[:-len('Info.plist')]
            if prefix+'embedded.mobileprovision' not in paths or prefix+'_CodeSignature/CodeResources' not in paths:
                raise ValueError('An unsigned component remains. Sign the app and both extensions.')
            ids.add(plistlib.loads(z.read(name))['CFBundleIdentifier'])
        if ids!={base,base+'.tunnel',base+'.activity'}: raise ValueError('Extension identifiers do not match')
        return base,int(app['CFBundleVersion'])

def build_number(app):
    return int(str(app.get('CFBundleVersion','0')).split('.')[0])

async def run(args):
    from pymobiledevice3.usbmux import list_devices
    from pymobiledevice3.lockdown import create_using_usbmux
    from pymobiledevice3.services.installation_proxy import InstallationProxyService
    udid,target=options(STATE)
    if not udid:
        devices=await list_devices()
        udid=choose([d.serial for d in devices if d.is_usb] or [d.serial for d in devices],'SKYDIVE_UDID')
    async with await create_using_usbmux(serial=udid) as lockdown:
        async with InstallationProxyService(lockdown) as proxy:
            apps=await proxy.get_apps(application_type='User')
    matches=[k for k,a in apps.items() if (k==target if target else a.get('CFBundleDisplayName')=='Skydive' or a.get('CFBundleExecutable')=='CellUseDemo')]
    if matches:
        key=choose(matches,'SKYDIVE_BUNDLE')
        if build_number(apps[key])>=81 and not (args.signed or args.signing):
            print('Existing Skydive found. Skipping installation.')
            return
        if not (args.signed or args.signing):
            raise ValueError('Old Skydive detected. Supply -SignedIpa or -SigningDir to upgrade.')
    with TemporaryDirectory() as tmp:
        if args.signed:
            package=args.signed
        elif args.signing:
            package=sign(args.signing.resolve(),udid,Path(tmp))
        else:
            path=unsigned(STATE)
            raise ValueError('Unsigned IPA ready at '+str(path)+'. Provide -SignedIpa or -SigningDir to continue.')
        bundle,build=inspect(package)
        if bundle in apps and build_number(apps[bundle]) >= build:
            print('Same or newer build installed. Skipping installation.')
            return
        if target and target!=bundle: raise ValueError('Signed IPA does not match selected bundle')
        if bundle in apps and bundle not in matches: raise ValueError('Refusing to replace an unrelated app')
        if matches and bundle not in matches: raise ValueError('Select new bundle explicitly with SKYDIVE_BUNDLE for side-by-side installation')
        async with await create_using_usbmux(serial=udid) as lockdown:
            async with InstallationProxyService(lockdown) as proxy:
                await proxy.install_from_local(package.resolve())
                installed=await proxy.get_apps(application_type='User')
                if bundle not in installed or build_number(installed[bundle])!=build:
                    raise ValueError('Installation not confirmed')
        print(f'Installed Build {build}. Keep the current pairing. For Build 83, connect Clash Mi with local loopback or select embedded VPN in Skydive settings.')

if __name__=='__main__':
    parser=argparse.ArgumentParser()
    group=parser.add_mutually_exclusive_group()
    group.add_argument('--signed',type=Path)
    group.add_argument('--signing',type=Path)
    try: asyncio.run(run(parser.parse_args()))
    except Exception as exc: raise SystemExit(str(exc) or type(exc).__name__)
