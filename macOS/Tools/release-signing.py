"""Sign native runtime dependencies before sealing a macOS release."""
import argparse
import filecmp
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
CONFIG = json.loads((ROOT / "Tools/release.json").read_text())
TEAM = CONFIG["team"]
REQUIREMENT = ('anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] '
               'exists and certificate leaf[subject.OU] = "' + TEAM + '"')


def require(ok, detail):
    if not ok:
        raise SystemExit(detail)


def run(*args):
    subprocess.run(args, check=True)


def read(*args):
    return subprocess.check_output(args, stderr=subprocess.STDOUT, text=True)


def identity():
    rows = read('/usr/bin/security', 'find-identity', '-v', '-p', 'codesigning')
    identities = re.findall(r'^\s*\d+\) ([A-F0-9]{40}) "Developer ID Application: .* \(('
                            + re.escape(TEAM) + r')\)"', rows, re.M)
    selected = os.environ.get('ODDOT_SIGNING_IDENTITY')
    matches = [fingerprint for fingerprint, _ in identities if not selected or fingerprint == selected]
    require(len(matches) == 1, 'Select exactly one valid team Developer ID Application with ODDOT_SIGNING_IDENTITY')
    return matches[0]


def verify(path):
    run('/usr/bin/codesign', '--verify', '--strict', '--all-architectures', '-R=' + REQUIREMENT, path)
    info = read('/usr/bin/codesign', '-dvvv', path)
    require('Timestamp=' in info and 'runtime' in info and 'TeamIdentifier=' + TEAM + '\n' in info,
            'Missing secure timestamp, hardened runtime or team identity: ' + str(path))


def native(root):
    return sorted(p for p in root.rglob('*')
                  if p.is_file() and (p.suffix in {'.dylib', '.so'} or p.name in {'python3.12', 'feishu-media'}))


def sign(app):
    edition = os.environ['ODDOT_EDITION']
    require(edition in ('codex', 'deepseek'), 'Invalid release edition')
    require(app.parent.name == 'Release' and app.name == 'Oddot.app' and not app.is_symlink(), 'Invalid build path')
    info = plistlib.loads((app/'Contents/Info.plist').read_bytes())
    meta = json.loads((ROOT.parent/'editions'/(edition+'.json')).read_text())
    require(info['CFBundleIdentifier'] == meta['bundleID'] and
            info['CFBundleVersion'] == os.environ.get('ODDOT_BUILD_NUMBER', str(CONFIG['build'])) and
            info['CFBundleShortVersionString'] == CONFIG['version'], 'Unexpected release identity')
    cert = identity()
    resources = app/'Contents/Resources'
    require(not any(f.is_symlink() for f in app.rglob('*')), 'Refusing linked release files')
    for name in ('theme-aizuri-icons.png', 'theme-flow-icons.png'):
        rel = Path('GuideImages')/name
        if (resources/rel).exists():
            require(filecmp.cmp(resources/rel, ROOT/'Resources'/rel, shallow=False), 'Unexpected design preview')
            (resources/rel).unlink()
    title = '奇异点' if edition == 'deepseek' else 'Oddot'
    for lang, original in [('en','Oddot'), ('zh-Hans','奇异点')]:
        rel = Path(lang+'.lproj')/'InfoPlist.strings'
        (resources/rel).write_text((ROOT/'Resources'/rel).read_text().replace(original, title))
    runtime = resources/'Connector'
    files = native(runtime)
    require(runtime/'python/bin/python3.12' in files, 'Missing runtime')
    # wecom-cli retains its upstream signature. check_distribution pins its digest.
    opts = ['/usr/bin/codesign', '--force', '--options', 'runtime', '--timestamp', '--sign', cert]
    for item in files:
        run(*opts, item)
        verify(item)
    run(*opts, '--entitlements', ROOT/'Oddot.entitlements', app)
    verify(app)
    print('PASS Developer ID', edition, info['CFBundleVersion'], len(files), 'signed runtime files')


def matching_code(left, right):
    # codesign can grow __LINKEDIT even when removing a signature. Normalize
    # signature allocation on disposable copies only, including every slice.
    arches = read('/usr/bin/lipo','-archs',left).split()
    if not arches or arches != read('/usr/bin/lipo','-archs',right).split():
        return False
    with tempfile.TemporaryDirectory() as tmp:
        normalized = []
        for source in (left, right):
            out = Path(tmp)/str(len(normalized))
            unsigned = out.with_suffix('.unsigned')
            shutil.copyfile(source, unsigned)
            run('/usr/bin/codesign','--remove-signature',unsigned)
            cmd = ['/usr/bin/xcrun','codesign_allocate','-i',unsigned]
            for arch in arches:
                cmd.extend(['-a',arch,'2097152'])
            run(*cmd,'-o',out)
            normalized.append(out)
        return filecmp.cmp(*normalized,shallow=False)


def compare(runtime, packaged):
    def inventory(folder):
        require(folder.is_dir() and not folder.is_symlink(), 'Invalid connector directory')
        result = {}
        for f in folder.rglob('*'):
            require(not f.is_symlink() and (f.is_file() or f.is_dir()), 'Unexpected runtime path')
            result[f.relative_to(folder)] = (f.is_dir(), f.stat().st_mode & 0o111)
        return result
    src, dst = inventory(runtime), inventory(packaged)
    require(src.keys() == dst.keys(), 'Unexpected or missing runtime files')
    signed = set(native(runtime))
    for rel, (directory, executable) in src.items():
        require((directory, bool(executable)) == (dst[rel][0], bool(dst[rel][1])),
                'Runtime file type or execute permission mismatch: '+str(rel))
        if directory:
            continue
        left, right = runtime/rel, packaged/rel
        if left in signed:
            verify(right)
            require(matching_code(left,right), 'Signed runtime code differs: '+str(rel))
        else:
            require(filecmp.cmp(left,right,shallow=False), 'Runtime differs: '+str(rel))
    print('PASS runtime inventory, resources and', len(signed), 'signed native files')


def verify_app(app):
    verify(app)
    run('/usr/bin/codesign','--verify','--deep','--strict','--all-architectures',app)
    ent = subprocess.check_output(['/usr/bin/codesign','-d','--entitlements','-','--xml',app],
                                  stderr=subprocess.DEVNULL)
    require(plistlib.loads(ent) == plistlib.loads((ROOT/'Oddot.entitlements').read_bytes()),
            'Release entitlement mismatch')
    info = plistlib.loads((app/'Contents/Info.plist').read_bytes())
    require(info['CFBundleVersion'] == os.environ.get('ODDOT_BUILD_NUMBER', str(CONFIG['build']))
            and info['CFBundleShortVersionString'] == CONFIG['version'], 'Unexpected build or version')


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('action', choices=['sign','verify','compare'])
    parser.add_argument('app', type=Path)
    parser.add_argument('runtime', type=Path, nargs='?')
    args = parser.parse_args()
    if args.action == 'sign':
        sign(args.app)
    verify_app(args.app)
    if args.action == 'compare':
        require(args.runtime is not None, 'Missing runtime')
        compare(args.runtime,args.app/'Contents/Resources/Connector')
