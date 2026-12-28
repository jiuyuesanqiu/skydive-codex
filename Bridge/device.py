"""Start the installed iOS companion using a trusted Apple development pairing."""
import asyncio
import hashlib
import os
import ssl
import time


async def launch(state,host,bundle,udid=None):
    from pymobiledevice3.remote.userspace_tunnel import UserspaceRsdTunnel
    from pymobiledevice3.remote.core_device.app_service import AppServiceService
    from pymobiledevice3.usbmux import list_devices
    if not udid:
        devices = await list_devices()
        serials = {d.serial for d in devices if d.is_usb} or {d.serial for d in devices}
        if len(serials)!=1:
            raise RuntimeError('Connect one unlocked iPhone via USB, trust this PC in Apple Devices, then retry.')
        udid = serials.pop()
    cert = ssl.PEM_cert_to_DER_cert((state/'mac.pem').read_text())
    async with UserspaceRsdTunnel(serial=udid) as rsd:
        async with AppServiceService(rsd) as service:
            # Never put credentials on the command line. Only relaunch Skydive.
            await service.launch_application(bundle,kill_existing=True,environment={
                'SKYDIVE_HOST':host, 'SKYDIVE_PIN':hashlib.sha256(cert).hexdigest(),
                'SKYDIVE_SESSION':(state/'phone.key').read_text().strip(),
                'SKYDIVE_AT':str(int(time.time()))})


def start(state,host,bundle,udid=None):
    asyncio.run(asyncio.wait_for(launch(state,host,bundle,udid or os.getenv('SKYDIVE_UDID')),25))
