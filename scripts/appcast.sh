#!/bin/bash
# [INPUT]: 已验证 Universal DMG、应用元数据与登录钥匙串中的项目更新密钥。
# [OUTPUT]: 与 GitHub Release 资产对应的 feed / 安装包双重 Ed25519 签名 appcast.xml；不上传。
# [POS]: 本地发布的最后一步，更新清单单独推送固定 updates 分支，不作为 Release 附件。
# [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_ROOT"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' dist/Vorsmate.app/Contents/Info.plist)"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { printf 'Invalid version\n' >&2; exit 1; }
DMG="dist/release/Volair-$VERSION.dmg"
PUBLIC_KEY="$(.build/artifacts/sparkle/Sparkle/bin/generate_keys --account app.vorsmate.mac -p)"
EXPECTED_KEY="$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' dist/Vorsmate.app/Contents/Info.plist)"
[[ "$PUBLIC_KEY" == "$EXPECTED_KEY" ]] || { printf 'Update key does not match application\n' >&2; exit 1; }
SIGNATURE="$(.build/artifacts/sparkle/Sparkle/bin/sign_update --account app.vorsmate.mac "$DMG")"
mkdir -p dist/updates
python3 - "$VERSION" "$SIGNATURE" <<'PY'
import datetime, email.utils, pathlib, plistlib, sys, xml.etree.ElementTree as ET
version, signature = sys.argv[1:]
namespace = 'http://www.andymatuschak.org/xml-namespaces/sparkle'
ET.register_namespace('sparkle', namespace)
info = plistlib.loads(pathlib.Path('dist/Vorsmate.app/Contents/Info.plist').read_bytes())
enclosure = ET.fromstring(f'<enclosure xmlns:sparkle="{namespace}" {signature}/>')
assert enclosure.attrib[f'{{{namespace}}}edSignature']
filename = f'Volair-{version}.dmg'
assert int(enclosure.attrib['length']) == pathlib.Path('dist/release', filename).stat().st_size
rss = ET.Element('rss', version='2.0')
channel = ET.SubElement(rss, 'channel')
ET.SubElement(channel, 'title').text = 'Volair'
item = ET.SubElement(channel, 'item')
ET.SubElement(item, 'title').text = f'Volair {version}'
ET.SubElement(item, 'link').text = f'https://github.com/0xTotoroX/volair/releases/tag/v{version}'
ET.SubElement(item, f'{{{namespace}}}version').text = info['CFBundleVersion']
ET.SubElement(item, f'{{{namespace}}}shortVersionString').text = version
ET.SubElement(item, f'{{{namespace}}}minimumSystemVersion').text = info['LSMinimumSystemVersion']
ET.SubElement(item, 'pubDate').text = email.utils.format_datetime(datetime.datetime.now(datetime.timezone.utc))
enclosure.set('url', f'https://github.com/0xTotoroX/volair/releases/download/v{version}/{filename}')
enclosure.set('type', 'application/octet-stream')
item.append(enclosure)
ET.indent(rss)
def write_feed(name):
    pathlib.Path('dist/updates', name).write_bytes(ET.tostring(rss, encoding='utf-8', xml_declaration=True))

write_feed('volair.xml')
if version == '1.0.0':
    # v0.8.0 pins both the previous repository and the previous asset name.
    enclosure.set('url', f'https://github.com/0xTotoroX/vorsmate/releases/download/v{version}/Vorsmate-{version}.dmg')
    write_feed('appcast.xml')
PY
.build/artifacts/sparkle/Sparkle/bin/sign_update --account app.vorsmate.mac dist/updates/volair.xml
printf '%s\n' 'dist/updates/volair.xml'
if [[ "$VERSION" == 1.0.0 ]]; then
    .build/artifacts/sparkle/Sparkle/bin/sign_update --account app.vorsmate.mac dist/updates/appcast.xml
    cp "$DMG" "dist/release/Vorsmate-$VERSION.dmg"
fi
