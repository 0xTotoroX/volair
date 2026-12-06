#!/bin/bash
# [INPUT]: Reminders Connector 发布锁、独立发行 ZIP 或已内置的应用。
# [OUTPUT]: 已核验的签名、最低构建号、两种架构和发行来源摘要。
# [POS]: build.sh、package.sh 和 prepare-release.sh 共用的内置连接器契约。
# [PROTOCOL]: 变更时更新此头部，然后检查 AGENTS.md
connector_name='Reminders Connector.app'
connector_bundle_id='local.reminders-connector.app'
connector_minimum_build=13
connector_pin="$(dirname "${BASH_SOURCE[0]}")/reminders-connector.json"
connector_sha_key=VorsmateRemindersConnectorArchiveSHA256

connector_error() {
    printf 'Reminders Connector: %s\n' "$1" >&2
    return 1
}

connector_archive_path() {
    local archive="${REMINDERS_CONNECTOR_ARCHIVE:-${VORSMATE_REMINDERS_CONNECTOR_ARCHIVE:-$1/../reminders-connector/dist/RemindersConnector.zip}}"
    if [[ -f "$archive" ]]; then
        printf '%s/%s\n' "$(cd "$(dirname "$archive")" && pwd -P)" "$(basename "$archive")"
    elif [[ -n "${REMINDERS_CONNECTOR_ARCHIVE:-${VORSMATE_REMINDERS_CONNECTOR_ARCHIVE:-}}" || -e "$archive" || -L "$archive" ]]; then
        connector_error "archive missing at $archive. Set REMINDERS_CONNECTOR_ARCHIVE to the shared ZIP."
    fi
}

connector_expected_version() {
    local version
    version="$(/usr/bin/plutil -extract version raw -o - "$connector_pin")" || return 1
    if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        connector_error 'invalid version in reminders-connector.json.'
        return 1
    fi
    printf '%s\n' "$version"
}

connector_download_archive() {
    local destination="$1" version url
    version="$(connector_expected_version)" || return 1
    url="https://github.com/0xTotoroX/reminders-connector/releases/download/v$version/RemindersConnector-$version-macos-universal.zip"
    printf 'Downloading pinned Reminders Connector %s.\n' "$version" >&2
    /usr/bin/curl --fail --silent --show-error --location --retry 2 --connect-timeout 15 --max-time 180 \
        --proto '=https' --proto-redir '=https' --output "$destination" "$url"
}

connector_expected_sha() {
    local sha
    sha="$(/usr/bin/plutil -extract sha256 raw -o - "$connector_pin")" || return 1
    if [[ ! "$sha" =~ ^[0-9a-f]{64}$ ]]; then
        connector_error 'invalid SHA-256 in reminders-connector.json.'
        return 1
    fi
    printf '%s\n' "$sha"
}

connector_archive_sha() {
    local sha expected
    expected="$(connector_expected_sha)" || return 1
    sha="$(/usr/bin/shasum -a 256 < "$1")" || return 1
    sha="${sha%% *}"
    if [[ "$sha" != "$expected" ]]; then
        connector_error "ZIP SHA-256 mismatch (found $sha, expected $expected)."
        return 1
    fi
    printf '%s\n' "$sha"
}

connector_info() {
    /usr/libexec/PlistBuddy -c "Print :$2" "$1/Contents/Info.plist"
}

connector_verify_architectures() {
    local binary="$1" architectures architecture
    shift
    architectures="$(/usr/bin/lipo -archs "$binary")" || return 1
    for architecture in "$@"; do
        if [[ " $architectures " != *" $architecture "* ]]; then
            connector_error "missing $architecture slice in $binary."
            return 1
        fi
    done
}

connector_verify_signed_app() {
    local app="$1" requirement="$2" executable
    [[ -d "$app" && ! -L "$app" ]] || { connector_error "missing application at $app."; return 1; }
    executable="$(connector_info "$app" CFBundleExecutable)" || return 1
    if [[ -z "$executable" || "$executable" == */* || ! -x "$app/Contents/MacOS/$executable" ]]; then
        connector_error "invalid bundle executable in $app."
        return 1
    fi
    /usr/bin/codesign --verify --deep --strict --all-architectures -R "=$requirement" "$app" || return 1
    connector_verify_architectures "$app/Contents/MacOS/$executable" arm64 x86_64
}

connector_verify_app() {
    local app="$1" engine version pinned_version build pinned_build engine_build architecture
    connector_verify_signed_app "$app" "anchor apple generic and identifier \"$connector_bundle_id\"" || return 1
    if [[ "$(connector_info "$app" CFBundleIdentifier)" != "$connector_bundle_id" ]]; then
        connector_error "unexpected bundle identifier in $app."
        return 1
    fi
    pinned_version="$(connector_expected_version)" || return 1
    version="$(connector_info "$app" CFBundleShortVersionString)" || return 1
    if [[ "$version" != "$pinned_version" ]]; then
        connector_error "bundle version $version does not match pinned version $pinned_version."
        return 1
    fi
    build="$(connector_info "$app" CFBundleVersion)" || return 1
    if [[ ! "$build" =~ ^[0-9]{1,9}$ ]] || (( 10#$build < connector_minimum_build )); then
        connector_error "build $connector_minimum_build or newer is required (found $build)."
        return 1
    fi
    pinned_build="$(/usr/bin/plutil -extract build raw -o - "$connector_pin")" || return 1
    if [[ "$build" != "$pinned_build" ]]; then
        connector_error "bundle build $build does not match pinned build $pinned_build."
        return 1
    fi
    engine="$app/Contents/Resources/engine"
    engine_build="$(/usr/bin/plutil -extract build raw -o - "$engine/connector-build.json")" || return 1
    if [[ "$build" != "$engine_build" || ! -x "$engine/runtime/bin/python3" ]]; then
        connector_error 'engine build does not match the app, or the runtime launcher is missing.'
        return 1
    fi
    for architecture in arm64 x86_64; do
        connector_verify_architectures "$engine/runtime-$architecture/bin/python3" "$architecture" || return 1
    done
    connector_verify_signed_app "$engine/connector/hierarchy/Reminders Editor.app" 'anchor apple generic' || return 1
    connector_verify_signed_app "$engine/connector/hierarchy/Reminders Section Reader.app" \
        'anchor apple generic and identifier "app.volair.reminders-section-reader"'
}

connector_verify_distribution() {
    local app="$1" expected recorded
    expected="$(connector_expected_sha)" || return 1
    recorded="$(connector_info "$app" "$connector_sha_key" 2>/dev/null)" || {
        connector_error 'the Volair app has no recorded connector ZIP. Rebuild it with the shared ZIP.'
        return 1
    }
    if [[ "$recorded" != "$expected" ]]; then
        connector_error 'the Volair app was built from a different connector ZIP. Rebuild it with the shared ZIP.'
        return 1
    fi
    connector_verify_app "$app/Contents/Helpers/$connector_name"
}
