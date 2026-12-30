"""Submit one sealed release, resume by artifact hash, then staple its ticket."""
import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import plistlib
import subprocess as sp
import time
import tempfile
import uuid


def sha256(file):
    h = hashlib.sha256()
    with file.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024*1024), b''):
            h.update(chunk)
    return h.hexdigest()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('app', type=Path)
    parser.add_argument('work', type=Path)
    args = parser.parse_args()
    os.umask(0o077)
    profile = os.environ.get('ODDOT_NOTARY_PROFILE')
    if not profile:
        raise SystemExit('Set ODDOT_NOTARY_PROFILE to a notarytool Keychain profile')
    app = args.app.resolve(strict=True)
    args.work.mkdir(mode=0o700, parents=True, exist_ok=True)
    work = args.work.resolve()
    if app.name != 'Oddot.app' or work == app or app in work.parents:
        raise SystemExit('Unexpected release path')
    info = plistlib.loads((app/'Contents/Info.plist').read_bytes())
    editions = {'local.oddot.desktop':'codex', 'local.oddot.desktop.deepseek':'deepseek'}
    ed = editions[info['CFBundleIdentifier']]
    name = 'Oddot-{}-{}-{}-macOS-arm64'.format(info['CFBundleShortVersionString'], info['CFBundleVersion'], ed)
    sp.run(['/usr/bin/python3','-B',Path(__file__).with_name('release-signing.py'),'verify',app],check=True)
    def call(cmd, arg):
        options = ['--no-s3-acceleration'] if cmd == 'submit' and os.environ.get('ODDOT_NOTARY_DIRECT_S3') == '1' else []
        return json.loads(sp.check_output(['xcrun', 'notarytool', cmd, arg, *options, '--no-progress',
                                           '--keychain-profile', profile, '--output-format','json']))
    with (work/(ed+'.lock')).open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if not (app/'Contents/CodeResources').exists():
            package = work/(name+'.zip')
            pending = work/(name+'.tmp.zip')
            if pending.exists():
                pending.unlink()
            sp.run(['ditto','-c','-k','--keepParent','--norsrc','--noextattr','--noacl',app,pending],check=True)
            # ditto's ZIP timestamps can change even for the same signed app.
            # Resume a prior submission only if its original package still has
            # its recorded digest and all program files match this candidate.
            if package.is_file() and not package.is_symlink():
                previous = work/(ed+'-'+sha256(package)+'.id')
                if previous.is_file():
                    with tempfile.TemporaryDirectory(dir=work) as tmp:
                        sp.run(['ditto','-x','-k','--noextattr','--norsrc','--noacl',package,tmp],check=True)
                        if sp.run(['diff','-qr',app,Path(tmp)/'Oddot.app'],stdout=sp.DEVNULL).returncode == 0:
                            pending.unlink()
            if pending.exists():
                pending.replace(package)
            digest = sha256(package)
            receipt = work/(ed+'-'+digest+'.id')
            if not receipt.exists():
                # Recover an interrupted CLI session only with an explicit submission ID.
                # Apple's final log must match both the ID and the archive hash.
                resume = os.environ.get('ODDOT_NOTARY_RESUME_ID')
                job = str(uuid.UUID(resume or call('submit',package)['id']))
                receipt.write_text(job+'\n')
            job = str(uuid.UUID(receipt.read_text().strip()))
            print(ed, 'Apple submission', job, flush=True)
            while True:
                result = call('info',job)
                if str(uuid.UUID(result['id'])) != job:
                    raise SystemExit('Notary submission ID mismatch')
                print(ed, result['status'], flush=True)
                if result['status'] != 'In Progress':
                    break
                time.sleep(20)
            review = work/(ed+'-'+job+'.json')
            sp.run(['xcrun','notarytool','log',job,review,'-p',profile],check=True)
            report = json.loads(review.read_bytes())
            if (result['status'] != 'Accepted' or report['status'] != 'Accepted'
                    or report['sha256'] != digest or str(uuid.UUID(report['jobId'])) != job):
                raise SystemExit('Notarization unsuccessful. Inspect '+str(review))
            sp.run(['xcrun','stapler','staple',app],check=True)
        sp.run(['xcrun','stapler','validate',app],check=True)
        sp.run(['spctl','--assess','--type','execute','-v',app],check=True)


if __name__ == '__main__':
    main()
