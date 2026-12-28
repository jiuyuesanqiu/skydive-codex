"""Select only an unambiguous phone and application. No developer IDs in source."""
import json, os, subprocess, tempfile
from pathlib import Path

def choose(values, setting):
    values=sorted(set(v for v in values if v))
    if len(values)!=1:
        raise ValueError(f'Found {len(values)} candidates. Set {setting} for the intended target.')
    return values[0]

def options(state):
    path=state/'device.json'
    config=json.loads(path.read_text(encoding='utf-8-sig')) if path.exists() else {}
    return (os.getenv('SKYDIVE_UDID') or config.get('device'),
            os.getenv('SKYDIVE_BUNDLE') or config.get('bundle'))

def devicectl(*args):
    with tempfile.TemporaryDirectory() as folder:
        result=Path(folder)/'result.json'
        subprocess.run(['xcrun','devicectl',*args,'--timeout','12','--json-output',str(result)],
                       check=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        return json.loads(result.read_text())['result']

def mac_target(state):
    udid,bundle=options(state)
    if not udid:
        candidates=[]
        for d in devicectl('list','devices')['devices']:
            hw=d['hardwareProperties']
            if hw.get('reality')=='physical' and hw.get('productType','').startswith('iPhone') and d['connectionProperties'].get('pairingState')=='paired':
                candidates.append(hw['udid'])
        udid=choose(candidates,'SKYDIVE_UDID')
    if not bundle:
        apps=devicectl('device','info','apps','--device',udid)['apps']
        bundle=choose([a['bundleIdentifier'] for a in apps if a.get('name')=='Skydive' and not a.get('defaultApp')],'SKYDIVE_BUNDLE')
    return udid,bundle

async def portable_target(state):
    from pymobiledevice3.usbmux import list_devices
    from pymobiledevice3.lockdown import create_using_usbmux
    from pymobiledevice3.services.installation_proxy import InstallationProxyService
    udid,bundle=options(state)
    if not udid:
        devices=await list_devices()
        udid=choose([d.serial for d in devices if d.is_usb] or [d.serial for d in devices],'SKYDIVE_UDID')
    if not bundle:
        async with await create_using_usbmux(serial=udid) as lockdown:
            async with InstallationProxyService(lockdown) as proxy:
                apps=await proxy.get_apps(application_type='User')
                bundle=choose([key for key,a in apps.items() if a.get('CFBundleDisplayName')=='Skydive' or a.get('CFBundleExecutable')=='CellUseDemo'],'SKYDIVE_BUNDLE')
    return udid,bundle
