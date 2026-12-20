#!/bin/bash
# Follow the official Signal Desktop .deb in Signal's signed apt repository.
#
#   update.sh latest
#       Print the newest signal-desktop version in the repo.
#   update.sh fetch [--version V] --sourcedir DIR
#       Download the .deb for V (default: the spec's Version) into DIR,
#       verifying it, and check it against the spec's deb_sha256 when V is
#       the spec's version.
#   update.sh bump --version V
#       Verify V and point the spec at it: Version, deb_sha256, Release 1,
#       and a new %changelog entry.
#   update.sh copr-check
#       Fail unless Copr has built the spec's Version-Release, or is still
#       building it. Only warns when Copr itself is unreachable.
#
# Chain of trust:
#   pinned key fingerprint -> InRelease signature (gpgv)
#   -> SHA256 of main/binary-amd64/Packages.gz -> SHA256 of the .deb
#
# Needs only bash, curl, gpg/gpgv, coreutils, gawk/sed, zcat (and jq for
# copr-check): no rpm tools, so it runs on non-Fedora CI runners too.
set -euo pipefail

REPO=https://updates.signal.org/desktop/apt
SUITE=xenial
PKG=signal-desktop
# Signal's apt signing key ("Open Whisper Systems <support@whispersystems.org>")
FPR=DBA36B5181D0C816F630E889D980A17457F6FB06
COPR_OWNER=ykner
COPR_PROJECT=signal-desktop
COPR_URL=${COPR_URL:-https://copr.fedorainfracloud.org}
COPR_STUCK_HOURS=3
PACKAGER='ykne <6250736+ykne@users.noreply.github.com>'

here=$(cd "$(dirname "$0")" && pwd)
SPEC=${SPEC:-$here/$PKG.spec}

die() { echo "update.sh: $*" >&2; exit 1; }

usage() {
    sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'
    exit 2
}

spec_get() {   # spec_get Version | Release | deb_sha256
    case $1 in
        Version) sed -n 's/^Version:[[:space:]]*//p' "$SPEC" | head -1 ;;
        Release) sed -n 's/^Release:[[:space:]]*\([0-9.]*\).*/\1/p' "$SPEC" | head -1 ;;
        deb_sha256) sed -n 's/^%global deb_sha256[[:space:]]*//p' "$SPEC" | head -1 ;;
    esac
}

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Verify the repo metadata and write "version filename sha256" lines,
# one per signal-desktop stanza, sorted by version, to $work/stanzas.
load_index() {
    curl -fsSL "$REPO/keys.asc" -o "$work/keys.asc"
    local got
    got=$(gpg --show-keys --with-colons "$work/keys.asc" 2>/dev/null |
          awk -F: '$1=="fpr"{print $10; exit}')
    [ "$got" = "$FPR" ] || die "signing key fingerprint mismatch: got '$got', expected $FPR"
    gpg --dearmor < "$work/keys.asc" > "$work/keyring.gpg"

    curl -fsSL "$REPO/dists/$SUITE/InRelease" -o "$work/InRelease"
    gpgv --keyring "$work/keyring.gpg" --output "$work/Release" "$work/InRelease" \
        2>"$work/gpgv.log" || { cat "$work/gpgv.log" >&2; die "InRelease signature verification failed"; }

    local idx=main/binary-amd64/Packages.gz idx_sha
    idx_sha=$(awk -v f="$idx" '/^SHA256:/{s=1;next} /^[^ ]/{s=0} s && $3==f {print $1}' "$work/Release")
    [ -n "$idx_sha" ] || die "$idx not listed in InRelease"
    curl -fsSL "$REPO/dists/$SUITE/$idx" -o "$work/Packages.gz"
    echo "$idx_sha  $work/Packages.gz" | sha256sum -c --quiet - || die "Packages.gz checksum mismatch"

    zcat "$work/Packages.gz" | awk -v pkg="$PKG" '
        /^Package:/  {p=$2}
        /^Version:/  {v=$2}
        /^Filename:/ {f=$2}
        /^SHA256:/   {s=$2}
        /^$/ { if (p==pkg) print v, f, s; p=v=f=s="" }
        END  { if (p==pkg) print v, f, s }' | sort -V -k1,1 > "$work/stanzas"
    [ -s "$work/stanzas" ] || die "no $PKG entries in Packages.gz"
}

# lookup V -> sets ver file sha
lookup() {
    read -r ver file sha < <(awk -v w="$1" '$1==w' "$work/stanzas") || true
    [ -n "${ver:-}" ] || die "version $1 of $PKG not found in repo"
}

download() {   # download DIR -> sets deb
    mkdir -p "$1"
    deb=$1/$(basename "$file")
    if [ -f "$deb" ] && echo "$sha  $deb" | sha256sum -c --quiet - 2>/dev/null; then
        echo "Already have verified $deb"
        return
    fi
    curl -fsSL "$REPO/$file" -o "$deb.part"
    echo "$sha  $deb.part" | sha256sum -c --quiet - || { rm -f "$deb.part"; die "$file checksum mismatch"; }
    mv "$deb.part" "$deb"
    echo "Downloaded and verified $deb"
}

copr_check() {
    local want http built id state submitted age url rebuild
    want=$(spec_get Version)-$(spec_get Release)
    rebuild="copr-cli build-package $COPR_OWNER/$COPR_PROJECT --name $PKG"

    http=$(curl -sS --retry 4 --max-time 60 -o "$work/copr.json" -w '%{http_code}' \
        "$COPR_URL/api_3/package?ownername=$COPR_OWNER&projectname=$COPR_PROJECT&packagename=$PKG&with_latest_build=True&with_latest_succeeded_build=True") || http=000
    case $http in
        200) ;;
        4??) die "Copr API returned HTTP $http for $COPR_OWNER/$COPR_PROJECT/$PKG" ;;
        *)  # an outage on Copr's side is not a packaging problem
            echo "${GITHUB_ACTIONS:+::warning::}Copr API unreachable (HTTP $http), $want not checked"
            return ;;
    esac
    jq -e '.builds | has("latest") and has("latest_succeeded")' "$work/copr.json" >/dev/null 2>&1 ||
        die "unexpected Copr API response"

    built=$(jq -r '.builds.latest_succeeded.source_package.version // "none"' "$work/copr.json")
    if [ "$built" = "$want" ]; then
        echo "Copr has built $want"
        return
    fi

    read -r id state submitted < <(jq -r '.builds.latest // {} |
        "\(.id // "-") \(.state // "none") \(.submitted_on // 0)"' "$work/copr.json")
    url=$COPR_URL/coprs/build/$id
    case $state in
        pending|starting|importing|waiting|running)
            age=$(( ($(date +%s) - submitted) / 3600 ))
            [ "$age" -lt "$COPR_STUCK_HOURS" ] ||
                die "Copr build of $want stuck: $state for ${age}h, see $url"
            echo "Copr build in progress ($state), will check $want next time: $url" ;;
        failed|canceled|skipped)
            die "Copr has not built $want (latest success: $built); last build $state: $url -- rebuild: $rebuild" ;;
        *)
            die "Copr has no build of $want (latest success: $built) -- build it: $rebuild" ;;
    esac
}

cmd=${1:-}; shift || true
version=""; sourcedir=""
while [ $# -gt 0 ]; do
    case $1 in
        --version) version=${2:?}; shift 2 ;;
        --sourcedir) sourcedir=${2:?}; shift 2 ;;
        *) usage ;;
    esac
done

case $cmd in
latest)
    load_index
    tail -1 "$work/stanzas" | cut -d' ' -f1
    ;;
fetch)
    [ -n "$sourcedir" ] || usage
    [ -n "$version" ] || version=$(spec_get Version)
    load_index
    lookup "$version"
    if [ "$version" = "$(spec_get Version)" ] && [ "$sha" != "$(spec_get deb_sha256)" ]; then
        die "repo sha256 $sha differs from spec deb_sha256 $(spec_get deb_sha256)"
    fi
    download "$sourcedir"
    ;;
bump)
    [ -n "$version" ] || usage
    load_index
    lookup "$version"
    old=$(spec_get Version)
    [ "$old" != "$version" ] || die "spec is already at $version"
    sed -i -e "s/^\(Version:[[:space:]]*\).*/\1$version/" \
           -e "s/^\(Release:[[:space:]]*\)[0-9]*/\11/" \
           -e "s/^%global deb_sha256 .*/%global deb_sha256 $sha/" "$SPEC"
    entry="* $(LC_ALL=C date -u '+%a %b %d %Y') $PACKAGER - $version-1\n- Update to $version\n"
    sed -i "s/^%changelog$/%changelog\n$entry/" "$SPEC"
    echo "$SPEC: $old -> $version, sha256 $sha"
    ;;
copr-check)
    copr_check
    ;;
*)
    usage
    ;;
esac
