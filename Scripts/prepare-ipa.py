"""Prepare unsigned iOS identifiers for a new signer. No certificate input."""
import argparse
import plistlib
import re
import zipfile
from pathlib import Path

def prepare(source,output,bundle):
    if not re.fullmatch(r'[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+',bundle):
        raise ValueError('Use the explicit app identifier without team prefix or wildcard')
    if output.exists():
        raise FileExistsError(output)
    with zipfile.ZipFile(source) as z:
        names=z.namelist()
        if any('_CodeSignature/' in n or n.endswith(('embedded.mobileprovision','CodexLocal.plist')) for n in names):
            raise ValueError('Use a clean unsigned IPA without local credentials')
        [main]=[n for n in names if re.fullmatch('Payload/[^/]+[.]app/Info[.]plist',n)]
        app=plistlib.loads(z.read(main))
        app['CFBundleIdentifier']=bundle
        app['BGTaskSchedulerPermittedIdentifiers']=[bundle+'.probe.*']
        changes={main:app}
        found=set()
        for name in names:
            if not name.endswith('.appex/Info.plist'): continue
            info=plistlib.loads(z.read(name))
            kind=info['NSExtension']['NSExtensionPointIdentifier']
            suffix={'com.apple.networkextension.packet-tunnel':'.tunnel','com.apple.widgetkit-extension':'.activity'}[kind]
            info['CFBundleIdentifier']=bundle+suffix
            changes[name]=info
            found.add(suffix)
        if found!={'.tunnel','.activity'}: raise ValueError('Missing Skydive extensions')
        with zipfile.ZipFile(output,'x') as out:
            for entry in z.infolist():
                data=plistlib.dumps(changes[entry.filename]) if entry.filename in changes else z.read(entry)
                out.writestr(entry,data)
    print('Prepared unsigned archive:',output)

if __name__=='__main__':
    args=argparse.ArgumentParser(description=__doc__)
    args.add_argument('source',type=Path)
    args.add_argument('output',type=Path)
    args.add_argument('bundle')
    opts=args.parse_args()
    prepare(opts.source,opts.output,opts.bundle)
