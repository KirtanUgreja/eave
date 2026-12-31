#!/bin/sh
# Installs Edgeglide, or updates it:
#   curl -fsSL https://raw.githubusercontent.com/KirtanUgreja/edgeglide/main/install.sh | sh
# Removes it:
#   curl -fsSL https://raw.githubusercontent.com/KirtanUgreja/edgeglide/main/install.sh | sh -s -- --remove
#
# It never asks for your password. It downloads the app from this project's GitHub releases,
# checks that it arrived whole and carries this project's signature, and puts it in Applications.
set -eu

main() {
    from=${EDGEGLIDE_FROM:-https://github.com/KirtanUgreja/edgeglide/releases/latest/download}
    signer='identifier "local.edgeglide" and certificate leaf = H"9e5e5278e3bb525d8df7adde44db96e3adb0c33b"'

    [ "$(uname -s)" = Darwin ] || stop "Edgeglide is a Mac app."
    [ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" = 1 ] || stop "Edgeglide needs a Mac with Apple silicon (M1 or later)."
    [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 15 ] || stop "Edgeglide needs macOS 15 or later."

    folder=${EDGEGLIDE_TO:-/Applications}
    [ -w "$folder" ] || { folder="$HOME/Applications"; mkdir -p "$folder"; }
    app="$folder/Edgeglide.app"

    if [ "${1:-}" = --remove ]; then
        [ -d "$app" ] || stop "Edgeglide is not in $folder."
        quit
        rm -rf "$app"
        echo "Edgeglide is removed. Your settings are still in ~/Library/Application Support/Edgeglide."
        return
    fi

    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    echo "Downloading Edgeglide..."
    curl -fsSL "$from/Edgeglide.zip" -o "$work/Edgeglide.zip" || stop "The download failed. Check your connection and try again."
    curl -fsSL "$from/Edgeglide.zip.sha256" -o "$work/Edgeglide.zip.sha256" || stop "The checksum could not be downloaded."
    (cd "$work" && shasum -a 256 -c Edgeglide.zip.sha256 >/dev/null 2>&1) || stop "The download is damaged. Nothing was installed."
    ditto -x -k "$work/Edgeglide.zip" "$work/new"
    codesign --verify --strict -R="$signer" "$work/new/Edgeglide.app" 2>/dev/null || stop "The app is not signed by this project. Nothing was installed."

    quit
    rm -rf "$app"
    ditto "$work/new/Edgeglide.app" "$app"
    echo "Edgeglide is in $folder. Its guided tour starts the first time you open it."
    [ -n "${EDGEGLIDE_TO:-}" ] || open "$app"
}

# Only the copy being replaced is asked to quit.
quit() {
    pkill -f "^$app/Contents/MacOS/edgeglide" 2>/dev/null || return 0
    sleep 1
}

stop() { echo "$1" >&2; exit 1; }

main "$@"
