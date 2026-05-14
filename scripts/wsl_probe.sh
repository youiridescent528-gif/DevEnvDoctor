#!/usr/bin/env bash
# DevEnvDoctor - WSL Probe Script
# Detects development tools inside WSL and outputs JSON to stdout.
# Called by devenv.ps1 via wsl.exe -d <Distro> -- bash wsl_probe.sh
set -euo pipefail

JSON_ESCAPE() {
    printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'
}

JSON_NULL="null"

# Distro info
DISTRO="$(lsb_release -is 2>/dev/null || echo 'unknown')"
DISTRO_VER="$(lsb_release -rs 2>/dev/null || echo 'unknown')"
DISTRO_ESC="$(JSON_ESCAPE "$DISTRO")"
DISTRO_VER_ESC="$(JSON_ESCAPE "$DISTRO_VER")"

CHECK_TOOL() {
    local TOOL="$1"
    if command -v "$TOOL" &>/dev/null; then
        local VER
        VER="$("$TOOL" --version 2>&1 | head -1)"
        VER="$(JSON_ESCAPE "$VER")"
        printf '"%s":{"exists":true,"version":"%s"}' "$TOOL" "$VER"
    else
        printf '"%s":{"exists":false,"version":null}' "$TOOL"
    fi
}

printf '{"distro":"%s","distroVersion":"%s","tools":{' "$DISTRO_ESC" "$DISTRO_VER_ESC"

TOOLS=(g++ clang++ cmake make ninja java javac python3)
FIRST=true
for T in "${TOOLS[@]}"; do
    if [ "$FIRST" = true ]; then
        FIRST=false
    else
        printf ','
    fi
    CHECK_TOOL "$T"
done

printf '}}\n'
