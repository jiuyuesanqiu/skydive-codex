"""Start the installed iOS companion using a trusted Apple development pairing."""
import asyncio
import hashlib
from discovery import portable_target
import ssl
import time


async def launch(state,host):
    from pymobiledevice3.remote.userspace_tunnel import UserspaceRsdTunnel
    from pymobiledevice3.remote.core_device.app_service import AppServiceService
    udid,bundle=await portable_target(state)
    cert = ssl.PEM_cert_to_DER_cert((state/'mac.pem').read_text())
    async with UserspaceRsdTunnel(serial=udid) as rsd:
        async with AppServiceService(rsd) as service:
            # Never put credentials on the command line. Only relaunch Skydive.
            await service.launch_application(bundle,kill_existing=True,environment={
                'SKYDIVE_HOST':host, 'SKYDIVE_PIN':hashlib.sha256(cert).hexdigest(),
                'SKYDIVE_SESSION':(state/'phone.key').read_text().strip(),
                'SKYDIVE_AT':str(int(time.time()))})


def start(state,host):
    asyncio.run(asyncio.wait_for(launch(state,host),25))
