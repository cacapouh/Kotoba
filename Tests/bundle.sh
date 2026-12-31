#!/bin/bash
# Check a staged app before archiving it. Never re-sign or launch the bundle.
set -euo pipefail
cd "$(dirname "$0")/.."
app=$1
arch=$2
res="$app/Contents/Resources"
codesign --verify --strict --deep "$app"
cmp Info.plist "$app/Contents/Info.plist"
cmp LICENSE "$res/Kotoba-LICENSE.txt"
cmp Vendor/LICENSE "$res/LICENSE"
cmp NOTICE.txt "$res/NOTICE.txt"
cmp Examples/engineering.csv "$res/engineering.csv"
plutil -lint "$res/PrivacyInfo.xcprivacy"
for exe in Kotoba kotoba-mcp; do
    file="$app/Contents/MacOS/$exe"
    test "$(lipo -archs "$file")" = "$arch"
    codesign -dv "$file" 2>&1 | grep '^Signature=adhoc$' >/dev/null
done
python3 - "$app" <<'PY'
import hashlib, pathlib, sys
app=pathlib.Path(sys.argv[1])
root=app/'Contents'
expected={'Info.plist','MacOS/Kotoba','MacOS/kotoba-mcp','_CodeSignature/CodeResources'}
expected.update('Resources/'+name for name in [
    'Kotoba.icns','NOTICE.txt','LICENSE','Kotoba-LICENSE.txt',
    'PrivacyInfo.xcprivacy','engineering.csv'])
for row in pathlib.Path('Model.list').read_text().splitlines():
    size,digest,path=row.split()
    name='Resources/Model/'+path
    expected.add(name)
    f=root/name
    if f.stat().st_size!=int(size):
        sys.exit('Unexpected model size: '+name)
    h=hashlib.sha256()
    with f.open('rb') as src:
        for data in iter(lambda: src.read(1024*1024),b''):
            h.update(data)
    if h.hexdigest()!=digest:
        sys.exit('Unexpected model checksum: '+name)
actual=set()
for f in app.rglob('*'):
    if f.is_symlink():
        sys.exit('Unexpected symlink: '+str(f))
    if f.is_file():
        actual.add(str(f.relative_to(root)))
if actual!=expected:
    sys.exit('Bundle contents differ: '+str(sorted(actual^expected)))
print('OK: signature, architecture, licenses, model checksums and file list:',app)
PY
