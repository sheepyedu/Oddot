"""Regenerate the native Xcode project from Swift files and bundled resources."""
from pathlib import Path
import argparse
import hashlib
import json
import os
import re
import sys

root=Path(__file__).resolve().parents[1]
os.chdir(root)
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--isolated', action='store_true', help='Generate in the per-build staging directory')
parser.add_argument('--check-styles', type=Path, metavar="BUNDLE_STYLES",
                    help="Compare a built Styles directory with the reviewed source")
args = parser.parse_args()
edition = os.environ.get('ODDOT_EDITION', 'codex')
if edition not in ('codex', 'deepseek'):
    raise SystemExit(f"Unknown ODDOT_EDITION {edition!r}. Expected codex or deepseek.")
manifest_dir = root.parent / 'editions'
# The repository's ./check build runner stages only macOS and connectors under .build.
if not manifest_dir.is_dir() and root.parents[1].name == '.build':
    manifest_dir = root.parents[2] / 'editions'
manifest = manifest_dir / f'{edition}.json'
metadata = json.loads(manifest.read_text(encoding='utf-8'))
condition = metadata.get('swiftCondition')
bundle_id = metadata.get('bundleID')
if (metadata.get('id') != edition or condition != 'ODDOT_EDITION_' + edition.upper()
        or bundle_id != ('local.oddot.desktop.deepseek' if edition == 'deepseek' else 'local.oddot.desktop')
        or not isinstance(metadata.get('supportsWeChatImport'), bool)):
    raise SystemExit(f'Invalid build metadata in {manifest}')
for field in ('builtInConnectorIDs', 'extraSourceIDs'):
    ids = metadata.get(field)
    if (not isinstance(ids, list) or not ids
            or any(not isinstance(key, str) or not re.fullmatch(r'[a-z][a-z0-9-]*', key) for key in ids)
            or len(set(ids)) != len(ids)):
        raise SystemExit(f'Invalid or duplicate {field} in {manifest}')

# ./check stages a partial source tree. Use the original repository for
# both the distribution rules and the byte-for-byte comparison.
sys.dont_write_bytecode = True
sys.path.insert(0, str(manifest_dir.parent / "connectors/tools"))
from check_distribution import audit_styles

try:
    audit_styles(args.check_styles or root / "Resources/Styles")
except ValueError as exc:
    raise SystemExit(str(exc)) from exc
if args.check_styles:
    raise SystemExit(0)

stage = Path('.build') / edition if args.isolated else Path('.')
target = stage / 'Oddot.xcodeproj'
target.mkdir(parents=True, exist_ok=True)
# Existing desktop tooling expects the default runtime at .build/Connector.
# pack.py requires that suffix for every staging directory.
runtime = Path('.build/Connector')
if edition != 'codex':
    runtime = Path('.build') / edition / runtime
objects={}
def ident(name):
    return hashlib.sha1(name.encode()).hexdigest()[:24].upper()
def obj(label,isa,**props):
    key=ident(label)
    objects[key]={"isa":isa,**props}
    return key
def group(name,refs):
    return obj(name,'PBXGroup',name=name,children=refs,sourceTree='<group>')
def files(folder,content,phase):
    refs=[]
    build=[]
    for path,kind in content:
        key=str(path)
        ref=obj(key,'PBXFileReference',lastKnownFileType=kind,path=key,sourceTree='<group>')
        refs.append(ref)
        build.append(obj(key+' ref','PBXBuildFile',fileRef=ref))
    return group(folder,refs),obj(phase,phase,buildActionMask=2147483647,files=build,runOnlyForDeploymentPostprocessing=0)
sources,compilePhase=files('Oddot',[(p,'sourcecode.swift') for p in sorted(Path('Oddot').glob('*.swift'))],'PBXSourcesBuildPhase')
# OddotRelay is copied as a folder. Reject extra files (including hidden credentials)
# before Xcode stages the SSH installer, and require its complete runtime.
relay = Path('Resources/OddotRelay')
installer = {
    'deploy-ssh.sh', 'install-linux.sh', 'Dockerfile', 'docker-compose.yml', 'Caddyfile',
    '.dockerignore', 'oddot-relay.service', 'oddot-relay-https.service',
    'apns.mjs', 'apple.mjs', 'memory.mjs', 'protocol.mjs', 'push.mjs', 'routing.mjs',
    'server.mjs', 'websocket.mjs',
}
if (relay.is_symlink() or not relay.is_dir() or {p.name for p in relay.iterdir()} != installer
        or any(p.is_symlink() or not p.is_file() for p in relay.iterdir())):
    raise SystemExit('Unexpected or missing files in Resources/OddotRelay')
upstream = Path('../relay/server')
if upstream.is_dir():
    stale = [name for name in sorted(installer) if not (upstream / name).is_file()
             or (upstream / name).is_symlink()
             or (upstream / name).read_bytes() != (relay / name).read_bytes()]
    if stale:
        raise SystemExit('Bundled relay differs from relay/server: ' + ', '.join(stale))
# Preserve Styles/<style>/... as a folder reference. Its icons must not replace
# the top-level application icon or collide with another style's resources.
resource_files = [(p, 'folder' if p.is_dir() else 'image.icns' if p.suffix == '.icns' else 'text')
                  for p in sorted(Path('Resources').iterdir()) if not p.name.startswith('.') and p.name != 'OddotID']
resource_files += [(Path('../connectors/oddot_connectors/wechat_local.py'), 'text.script.python'),
                   (runtime, 'folder'), (Path(os.path.relpath(manifest, root)), 'text.json')]
resources,bundlePhase=files('Resources',resource_files,'PBXResourcesBuildPhase')
# Local Python tools can leave builder paths in OddotID/__pycache__. Copy just the scripts.
identity,identityPhase=files('OddotID',[(p,'text.script.python') for p in sorted(Path('Resources/OddotID').glob('*.py'))],'PBXCopyFilesBuildPhase')
objects[identityPhase].update(dstPath='OddotID',dstSubfolderSpec=7)
objects[resources]['children'].append(identity)
if os.environ.get('ODDOT_ZSTD_LIBRARY'):
    zstd = Path(os.environ['ODDOT_ZSTD_LIBRARY']).resolve(strict=True)
    if not zstd.is_file() or zstd.name != 'libzstd.a':
        raise SystemExit("Expected ODDOT_ZSTD_LIBRARY to point to libzstd.a")
else:
    zstd = next((p for p in [Path('/opt/homebrew/opt/zstd/lib/libzstd.a'), Path('/usr/local/opt/zstd/lib/libzstd.a')] if p.is_file()),None)
if zstd is None:
    raise SystemExit("Install the zstd static library (brew install zstd) before building Oddot.")
release = json.loads((root / 'Tools/release.json').read_text())
build = os.environ.get('ODDOT_BUILD_NUMBER', str(release['build']))
if not re.fullmatch(r'[1-9][0-9]{0,7}', build) or int(build) < release['build']:
    raise SystemExit('Invalid or obsolete ODDOT_BUILD_NUMBER')
configs=[]
targets=[]
for mode in ['Debug','Release']:
    configs.append(obj(mode,'XCBuildConfiguration',buildSettings=dict(SDKROOT='macosx',GCC_GENERATE_DEBUGGING_SYMBOLS='YES' if mode=='Debug' else 'NO',SWIFT_SERIALIZE_DEBUGGING_OPTIONS='NO',SUPPORTED_PLATFORMS='macosx',MACOSX_DEPLOYMENT_TARGET='26.0',SWIFT_VERSION='5.0',ALWAYS_SEARCH_USER_PATHS='NO',CLANG_ENABLE_MODULES='YES',SWIFT_OPTIMIZATION_LEVEL='-Onone' if mode=='Debug' else '-O',SWIFT_ACTIVE_COMPILATION_CONDITIONS='DEBUG' if mode=='Debug' else '',ONLY_ACTIVE_ARCH='YES' if mode=='Debug' else 'NO'),name=mode))
    targets.append(obj('Oddot '+mode,'XCBuildConfiguration',buildSettings=dict(PRODUCT_NAME='Oddot',PRODUCT_BUNDLE_IDENTIFIER=bundle_id,INFOPLIST_FILE='Info.plist',GENERATE_INFOPLIST_FILE='YES',INFOPLIST_KEY_CFBundleIconFile='Oddot.icns',INFOPLIST_KEY_CFBundleDisplayName='Oddot',INFOPLIST_KEY_LSApplicationCategoryType='public.app-category.productivity',INFOPLIST_KEY_NSHumanReadableCopyright='Oddot',CODE_SIGN_IDENTITY='-',CODE_SIGN_ENTITLEMENTS='Oddot.entitlements',CODE_SIGN_INJECT_BASE_ENTITLEMENTS='NO',ENABLE_HARDENED_RUNTIME='YES',MARKETING_VERSION=release['version'],CURRENT_PROJECT_VERSION=build,OTHER_LDFLAGS=[str(zstd),'-Wl,-needed_framework,AVKit'],SWIFT_ACTIVE_COMPILATION_CONDITIONS='$(inherited) ODDOT_ZSTD ' + condition,ENABLE_APP_SANDBOX='NO'),name=mode))
    if mode == 'Release':
        objects[targets[-1]]['buildSettings'].update(
            CODE_SIGN_STYLE='Manual', CODE_SIGN_IDENTITY='Developer ID Application',
            DEVELOPMENT_TEAM=release['team'])
    if mode == 'Debug':
        # Keep native AVKit linked to the executable inspected by build.sh.
        objects[targets[-1]]['buildSettings']['ENABLE_DEBUG_DYLIB'] = 'NO'
def config(name,rows):
    return obj('config '+name,'XCConfigurationList',buildConfigurations=rows,defaultConfigurationIsVisible=0,defaultConfigurationName="Release")
product=obj('app','PBXFileReference',explicitFileType='wrapper.application',path='Oddot.app',sourceTree='BUILT_PRODUCTS_DIR')
productGroup=group("Products",[product])
app=obj('OddotApp','PBXNativeTarget',name='Oddot',productName='Oddot',productType='com.apple.product-type.application',buildConfigurationList=config('Oddot',targets),productReference=product,buildPhases=[compilePhase,bundlePhase,identityPhase],dependencies=[],buildRules=[])
project=obj('project','PBXProject',compatibilityVersion='Xcode 14.0',developmentRegion='zh-Hans',knownRegions=['zh-Hans','en','Base'],mainGroup=group('Project',[sources,resources,productGroup]),productRefGroup=productGroup,targets=[app],buildConfigurationList=config('Project',configs))
if args.isolated:
    objects[project]['projectDirPath'] = os.path.relpath(root, stage)
def encode(o):
    if isinstance(o,dict):
        return '{\n'+'\n'.join(k+' = '+encode(v)+';' for k,v in o.items())+'\n}'
    if isinstance(o,list):
        return '('+', '.join(map(encode,o))+')'
    return json.dumps(o)
(target/'project.pbxproj').write_text("// !$*UTF8*$!\n"+encode(dict(archiveVersion=1,objectVersion=56,classes={},objects=objects,rootObject=project))+"\n")
if args.isolated:
    print(root / runtime)
