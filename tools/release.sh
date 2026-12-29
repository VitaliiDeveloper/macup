#!/bin/bash
# Builds a macup release: the universal binary, stripped and signed, packed as macup-VERSION-macos-universal.tar.gz
# next to its SHA-256, then unpacked again and checked as a user gets it. It uploads nothing.
#   tools/release.sh OUTDIR [VERSION]
# VERSION (the release workflow passes the tag without its v) must be the binary's own. CI runs this on every pull request
# without one, so the release path is tested long before a tag exists.
set -eo pipefail
cd "$(dirname "$0")/.."
out=${1:?usage: tools/release.sh OUTDIR [VERSION]}
want=${2:-}
die(){ echo "release: $*" >&2; exit 1; }
sum256(){ shasum -a 256 "$1" | awk '{print $1}'; }

verifyNotarization(){
  codesign --verify --strict --all-architectures --check-notarization -R='notarized and anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = "7AKVKJERBW"' "$1"
}

if [ -n "${MACUP_SIGNED_BINARY:-}" ]; then
  built=$MACUP_SIGNED_BINARY
  verifyNotarization "$built"
else
  ./build.sh >/dev/null
  swift build -c release --arch arm64 --arch x86_64
  built="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/macup"
fi
version=$("$built" version | sed -n 's/^macup //p')
[ -n "$version" ] || die "$built does not say its version"
[ -z "$want" ] || [ "$want" = "$version" ] || die "the tag says $want, the binary says $version"

# 2.9 copies update themselves from the root macup, the bootstrap: what is checked must be what was committed, name this
# version and match its macup.sha256.
git ls-files --error-unmatch macup macup.sha256 >/dev/null 2>&1 || die "the root macup and macup.sha256 must be committed"
git diff --quiet HEAD -- macup macup.sha256 || die "the root macup differs from the commit"
[ "$(sed -n 's/^MACUP_VERSION="\(.*\)"$/\1/p' macup)" = "$version" ] || die "the root macup does not say MACUP_VERSION=\"$version\""
[ "$(cat macup.sha256)" = "$(sum256 macup)  macup" ] || die "macup.sha256 does not match macup"
/bin/bash -n macup || die "the root macup does not pass bash -n"

work=$(mktemp -d "${TMPDIR:-/tmp}/macup-release.XXXXXX"); trap 'rm -rf "$work"' EXIT
mkdir "$work/stage" "$work/unpacked"
cp "$built" "$work/stage/macup"
if [ -z "${MACUP_SIGNED_BINARY:-}" ]; then
  strip "$work/stage/macup"
fi
if [ -n "${MACUP_SIGNING_IDENTITY:-}${MACUP_NOTARY_PROFILE:-}" ]; then
  : "${MACUP_SIGNING_IDENTITY:?Set the Developer ID Application identity}"
  : "${MACUP_NOTARY_PROFILE:?Set the notarytool keychain profile}"
  codesign --force --options runtime --timestamp --sign "$MACUP_SIGNING_IDENTITY" "$work/stage/macup"
  ditto -c -k --keepParent "$work/stage/macup" "$work/macup.zip"
  xcrun notarytool submit "$work/macup.zip" --keychain-profile "$MACUP_NOTARY_PROFILE" --wait --output-format plist >"$work/notary.plist"
  [ "$(plutil -extract status raw "$work/notary.plist")" = Accepted ] || die "Apple rejected the submission"
  verifyNotarization "$work/stage/macup"
elif [ -z "${MACUP_SIGNED_BINARY:-}" ]; then
  codesign --force --sign - "$work/stage/macup"
fi
cp LICENSE "$work/stage/"
name="macup-$version-macos-universal.tar.gz"
mkdir -p "$out"
COPYFILE_DISABLE=1 tar -czf "$out/$name" -C "$work/stage" macup LICENSE
echo "$(sum256 "$out/$name")  $name" >"$out/$name.sha256"

(cd "$out" && shasum -a 256 -c "$name.sha256" >/dev/null) || die "$name does not match its SHA-256"
tar -xzf "$out/$name" -C "$work/unpacked"
binary="$work/unpacked/macup"
for arch in arm64 x86_64; do
  lipo "$binary" -thin "$arch" -output "$work/$arch" || die "no $arch slice"
  codesign -v "$work/$arch" || die "the $arch slice is not signed"
  # install.sh and uninstall recognise macup by these two lines (Env.marker): a literal the compiler must not drop
  LC_ALL=C grep -a -A1 -x '# macup' "$work/$arch" | grep -x "MACUP_VERSION=\"$version\"" >/dev/null || die "the $arch slice has no marker"
done
[ "$("$work/arm64" version)" = "macup $version" ] || die "the arm64 slice does not run"
[ "$("$binary" version)" = "macup $version" ] || die "the packed binary does not run"
mkdir "$work/guide"
cat >"$work/guide/open" <<'LAUNCHER'
#!/bin/sh
if [ "$1" = -a ]; then shift 2; fi
[ "$#" = 1 ] && [ -s "$1" ] && [ -s "${1%/*}/search.js" ] && [ -s "${1%/*}/interactions.js" ] || exit 1
: >"$HOME/opened"
LAUNCHER
chmod +x "$work/guide/open"
env -i HOME="$work/guide" PATH="$work/guide" MACUP_PATH=keep MACUP_LANG=en "$binary" docs >/dev/null && [ -f "$work/guide/opened" ] \
  || die "the packed binary cannot open the bundled guide offline"
echo "$out/$name"
echo "$out/$name.sha256"
