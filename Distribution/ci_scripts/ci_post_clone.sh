#!/bin/bash
set -eu
[[ "${CI_XCODE_CLOUD:-}" == TRUE ]] || exit 0
cd "${CI_PRIMARY_REPOSITORY_PATH:?Missing Xcode Cloud checkout}/Distribution"
version="$(<../VERSION)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "${CI_TEAM_ID:-}" =~ ^[A-Z0-9]{10}$ ]] ||
    { echo 'Missing team or invalid release version.' >&2; exit 1; }
[[ ! -e Local.xcconfig && ! -L Local.xcconfig ]] || exit 1
set -C
printf 'DEVELOPMENT_TEAM = %s\nMARKETING_VERSION = %s\n' "$CI_TEAM_ID" "$version" > Local.xcconfig
