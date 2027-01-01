#!/bin/sh
# Installs Eave, or updates it:
#   curl -fsSL https://raw.githubusercontent.com/KirtanUgreja/eave/main/install.sh | sh
# Removes it:
#   curl -fsSL https://raw.githubusercontent.com/KirtanUgreja/eave/main/install.sh | sh -s -- --remove
#
# It never asks for your password. It downloads the app from this project's GitHub releases,
# checks that it arrived whole and carries this project's signature, and puts it in Applications.
set -eu

main() {
    from=${EAVE_FROM:-https://github.com/KirtanUgreja/eave/releases/latest/download}
    signer='identifier "io.github.kirtanugreja.eave" and certificate leaf = H"9e5e5278e3bb525d8df7adde44db96e3adb0c33b"'

    [ "$(uname -s)" = Darwin ] || stop "Eave is a Mac app."
    [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 15 ] || stop "Eave needs macOS 15 or later."

    folder=${EAVE_TO:-/Applications}
    [ -w "$folder" ] || { folder="$HOME/Applications"; mkdir -p "$folder"; }
    app="$folder/Eave.app"

    if [ "${1:-}" = --remove ]; then
        [ -d "$app" ] || stop "Eave is not in $folder."
        quit
        rm -rf "$app"
        echo "Eave is removed. Your settings are still in ~/Library/Application Support/Eave."
        return
    fi

    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    echo "Downloading Eave..."
    curl -fsSL "$from/Eave.zip" -o "$work/Eave.zip" || stop "The download failed. Check your connection and try again."
    curl -fsSL "$from/Eave.zip.sha256" -o "$work/Eave.zip.sha256" || stop "The checksum could not be downloaded."
    (cd "$work" && shasum -a 256 -c Eave.zip.sha256 >/dev/null 2>&1) || stop "The download is damaged. Nothing was installed."
    ditto -x -k "$work/Eave.zip" "$work/new"
    codesign --verify --strict -R="$signer" "$work/new/Eave.app" 2>/dev/null || stop "The app is not signed by this project. Nothing was installed."
    # Releases before 0.5.0 are for Apple silicon only.
    if [ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" != 1 ]; then
        file "$work/new/Eave.app/Contents/MacOS/eave" | grep -q x86_64 || stop "This release does not run on Intel Macs yet. Nothing was installed."
    fi

    quit
    rm -rf "$app"
    ditto "$work/new/Eave.app" "$app"
    echo "Eave is in $folder. Its guided tour starts the first time you open it."
    [ -n "${EAVE_TO:-}" ] || open "$app"
}

# Only the copy being replaced is asked to quit.
quit() {
    pkill -f "^$app/Contents/MacOS/eave" 2>/dev/null || return 0
    sleep 1
}

stop() { echo "$1" >&2; exit 1; }

main "$@"
