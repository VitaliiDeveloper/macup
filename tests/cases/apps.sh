# shellcheck shell=bash
# shellcheck disable=SC2154  # work and the helpers come from tests/run.sh
# Sourced by tests/run.sh: macup apps, the apps that update themselves. curl, brew and the apps folder are fakes.
AB="$work/appsbin"; fakes "$AB" brew df
# serves the files in ~/.fake/urls, named by the URL without https:// and with "/" as "_"; anything else is offline
cat >"$AB/curl" <<'FAKE'
#!/bin/bash
echo "curl $*" >>"$HOME/calls.log"
while [ $# -gt 0 ]; do case "$1" in -o) target=$2; shift ;; https://*) url=${1#https://} ;; esac; shift; done
case "$url" in slow.example.com/*) exit 28 ;; esac
served="$HOME/.fake/urls/${url//\//_}"; [ -f "$served" ] || exit 6
if [ -n "$target" ]; then cp "$served" "$target"; else cat "$served"; fi
FAKE
chmod +x "$AB/curl"
home="$work/ownapps"; mkdir -p "$home/.config/macup" "$home/.fake/urls"; printf 'language = en\nskip = update.apps\n' >"$home/.config/macup/config"
apps_env=(HOME="$home" MACUP_PATH=keep MACUP_APPS="$home/Applications" PATH="$AB:$work/bin:/usr/bin:/bin:/usr/sbin:/sbin")
fake_first "$AB" curl "${apps_env[@]}" || return 1
fake_first "$AB" brew "${apps_env[@]}" || return 1
apps_run(){ env "${apps_env[@]}" macup_run "$@" </dev/null 2>&1; }
own_app(){ # NAME VERSION [bundle id] [feed, for build 100]
  mkdir -p "$home/Applications/$1.app/Contents"
  printf '<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleShortVersionString</key><string>%s</string><key>CFBundleIdentifier</key><string>%s</string>%s</dict></plist>' \
    "$2" "${3:-com.example.$1}" "${4:+<key>CFBundleVersion</key><string>100</string><key>SUFeedURL</key><string>$4</string>}" >"$home/Applications/$1.app/Contents/Info.plist"
}
own_app Old 1.0; own_app New 2.0; own_app Gone 1.0; own_app Brewed 1.0; own_app Store 1.0; own_app Safari 27.0 com.apple.Safari
mkdir -p "$home/Applications/Store.app/Contents/_MASReceipt"; echo brewed >"$home/.fake/brew-list"
apps_run apps --no-color | grep -q 'Apps outside Homebrew and the App Store: could not check' && pass "apps: without a catalog it says so" || fail "apps: no catalog"
apps_run apps --json >"$work/offline-apps.json"
jq "$work/offline-apps.json" '
u = data["updates"]
assert u["not_compared"] == [a["name"] for a in u["apps"] if a.get("state") == "unknown"] != []
assert {"source": "app", "state": "offline"} in u["sources"]' \
  && pass "apps: unknown apps are listed even offline" || fail "apps: offline not_compared"
printf '[%s,%s,%s]' '{"token":"old","version":"2.0","artifacts":[{"app":["Old.app"]}]}' '{"token":"new","version":"2.0","artifacts":[{"app":["New.app"]}]}' \
  '{"token":"brewed","version":"9.0","artifacts":[{"app":["Brewed.app"]}]}' >"$home/.fake/urls/formulae.brew.sh_api_cask.json"

# --- three groups, and nothing else of a check; "update" on the same line changes nothing
(cd "$home" && find Applications -type f -exec shasum {} + | sort) >"$work/apps.before"; rm -f "$home/brew.log"
out=$(apps_run apps update --no-color)
if echo "$out" | grep -q 'Old 1.0 → 2.0 (Homebrew catalog)' && echo "$out" | grep -q 'Apps up to date: 1$' && echo "$out" | grep -A1 'Apps macup cannot compare: 1$' | grep -q 'Gone — not in the Homebrew catalog' \
  && echo "$out" | grep -q 'App Store apps: 1, Homebrew: 1, Apple: 1' && ! echo "$out" | grep -qE 'Brewed|Safari|New 2.0'; then pass "apps: outdated, up to date and unknown"; else fail "apps: groups"; echo "$out"; fi
grep -v '^brew list --cask ' "$home/brew.log" | grep -q . && { fail "apps: brew was asked for more than its list"; cat "$home/brew.log"; } || pass "apps: brew is only asked for its list"
(cd "$home" && find Applications -type f -exec shasum {} + | sort) | cmp -s - "$work/apps.before" && pass "apps: the apps are untouched" || fail "apps: changed an app"
grep -q 'New 2.0' "$home/Library/Logs/macup/"*.md && pass "apps: the report names the apps that are up to date" || fail "apps: report"

# --- hints are text: how to let Homebrew take over an app, only where it would not install a second copy
own_app Suite/Deep 1.0
printf '[%s,%s,%s]' '{"token":"old","version":"2.0","artifacts":[{"app":["Old.app"]}]}' '{"token":"deep","version":"2.0","artifacts":[{"app":["Deep.app"]}]}' \
  '{"token":"brewed","version":"9.0","artifacts":[{"app":["Brewed.app"]}]}' >"$home/.fake/urls/formulae.brew.sh_api_cask.json"
out=$(apps_run apps --no-color)
if echo "$out" | grep -q 'Old 1.0 → 2.0 (Homebrew catalog) · brew install --cask --adopt old$' && echo "$out" | grep -q 'Deep 1.0 → 2.0 (Homebrew catalog)$' \
  && echo "$out" | grep -q 'To let Homebrew update an app from now on' && ! grep -q 'install' "$home/brew.log"; then pass "apps: the Homebrew hint is only printed"; else fail "apps: hint"; echo "$out"; fi

# --- a plain check says the same without the hints, its report has the names, and it still honours skip = update.apps
printf 'language = en\n' >"$home/.config/macup/config"; rm -f "$home/Library/Logs/macup/"*.md
out=$(apps_run check --only update.apps --no-color); report=$(sed -n '1,$p' "$home/Library/Logs/macup/"*.md)
if echo "$out" | grep -q 'Old 1.0 → 2.0 (Homebrew catalog)$' && echo "$out" | grep -q 'Apps macup cannot compare: 2$' && ! echo "$out" | grep -qE 'Gone|adopt|macup check looks at these' \
  && echo "$report" | grep -q 'Gone — not in the Homebrew catalog' && echo "$report" | grep -q 'New — not in'; then pass "apps: check shows the same, the names in the report"; else fail "apps: check"; echo "$out"; echo "$report"; fi
printf 'language = en\nskip = update.apps\n' >"$home/.config/macup/config"
rm -rf "$home/Applications/Suite"; printf '[%s,%s,%s]' '{"token":"old","version":"2.0","artifacts":[{"app":["Old.app"]}]}' '{"token":"new","version":"2.0","artifacts":[{"app":["New.app"]}]}' \
  '{"token":"brewed","version":"9.0","artifacts":[{"app":["Brewed.app"]}]}' >"$home/.fake/urls/formulae.brew.sh_api_cask.json"
apps_run check --only update.apps --no-color | grep -q 'Old' && fail "apps: check ignores skip = update.apps" || pass "apps: check honours skip = update.apps"

# --- --json
env "${apps_env[@]}" macup_run apps --json </dev/null >"$work/apps.json" 2>/dev/null
jq "$work/apps.json" '
updates = data["updates"]; apps = {app["name"]: app for app in updates["apps"]}
assert data["schema"] == 1 and data["mode"] == "check" and data["cleanable"] == []
assert [(item["name"], item["via"]) for item in updates["items"]] == [("Old", "cask")], updates["items"]
assert updates["not_compared"] == ["Gone"], updates["not_compared"]
assert {"source": "app", "state": "ok"} in updates["sources"], updates["sources"]
assert {name: app.get("state") for name, app in apps.items()} == {"Old": "outdated", "New": "current", "Gone": "unknown", "Brewed": None, "Store": None, "Safari": None}, apps
assert apps["Old"]["to"] == "2.0" and apps["Old"]["via"] == "cask" and apps["Gone"]["reason"] == "not_in_catalog"
assert [apps[name]["origin"] for name in ("Old", "Brewed", "Store", "Safari")] == ["own", "homebrew", "app_store", "apple"]' \
  && pass "apps --json: every app with its state" || { fail "apps --json"; cat "$work/apps.json"; }

# --- Sparkle feeds: before the catalog, and without it; each is asked for once in three hours
feeds="$PWD/tests/MacupCoreTests/Fixtures/AppsTests-appcast"
for name in normal beta newer-macos broken; do cp "$feeds-$name.xml" "$home/.fake/urls/example.com_$name.xml"; done
own_app Normal 1.0 "" https://example.com/normal.xml; own_app Beta 1.0 "" https://example.com/beta.xml; own_app Newer 1.0 "" https://example.com/newer-macos.xml
own_app Broken 1.0 "" https://example.com/broken.xml; own_app Offline 1.0 "" https://example.com/none.xml; own_app Plain 1.0 "" http://example.com/plain.xml
own_app Fallback 1.0 "" https://example.com/broken.xml
printf '[%s,%s]' '{"token":"normal","version":"1.0","artifacts":[{"app":["Normal.app"]}]}' '{"token":"fallback","version":"5.0","artifacts":[{"app":["Fallback.app"]}]}' \
  >"$home/.fake/urls/formulae.brew.sh_api_cask.json"
: >"$home/calls.log"; out=$(apps_run apps --no-color)
if echo "$out" | grep -q 'Normal 1.0 → 2.0 (its own update feed)' && echo "$out" | grep -q 'Beta 1.0 → 2.0 (its' && echo "$out" | grep -qE 'Newer 1.0 → [23].0 \(its' \
  && echo "$out" | grep -q 'Fallback 1.0 → 5.0 (Homebrew catalog)'; then pass "apps: the feed answers first, the catalog when it cannot"; else fail "apps: feeds"; echo "$out"; fi
if echo "$out" | grep -q 'Broken — its update feed could not be read' && echo "$out" | grep -q 'Offline — its update feed could not be read' \
  && echo "$out" | grep -q 'Plain — its update feed is not https' && echo "$out" | grep -q 'Update feeds skipped, not https: Plain$'; then pass "apps: a feed that cannot be used is said"; else fail "apps: bad feeds"; echo "$out"; fi
grep -q 'http://' "$home/calls.log" && fail "apps: an http feed was fetched" || pass "apps: an http feed is never fetched"
: >"$home/calls.log"; apps_run apps --no-color >/dev/null
if ! grep -q 'normal.xml' "$home/calls.log" && grep -q 'broken.xml' "$home/calls.log"; then pass "apps: a good feed is cached, a broken one is not"; else fail "apps: feed cache"; cat "$home/calls.log"; fi
touch -t 202001010000 "$home/Library/Caches/macup/feeds/"*; : >"$home/calls.log"; apps_run apps --no-color >/dev/null
grep -q 'normal.xml' "$home/calls.log" && pass "apps: an old feed is fetched again" || fail "apps: old feed"

# --- app-update.yml of Electron apps: the file in the latest GitHub release, or the developer's server
electron_app(){ own_app "$1" 1.0; mkdir -p "$home/Applications/$1.app/Contents/Resources"; printf '%b' "$2" >"$home/Applications/$1.app/Contents/Resources/app-update.yml"; }
electron_app Hub 'owner: example\nrepo: hub\nprovider: github\n'; electron_app Server 'provider: generic\nurl: https://example.com/server/\n'
electron_app Bucket 'provider: s3\nbucket: example\n'; electron_app Unsafe 'provider: generic\nurl: http://example.com/unsafe\n'
for name in github.com_example_hub_releases_latest_download example.com_server; do cp "$PWD/tests/MacupCoreTests/Fixtures/AppsTests-latest-mac.yml" "$home/.fake/urls/${name}_latest-mac.yml"; done
: >"$home/calls.log"; out=$(apps_run apps --no-color)
if echo "$out" | grep -q 'Hub 1.0 → 2.0.0 (GitHub releases)' && echo "$out" | grep -q 'Server 1.0 → 2.0.0 (its own update feed)' \
  && echo "$out" | grep -q "Bucket — macup can't read its kind of update source" && echo "$out" | grep -q 'Unsafe — its update feed is not https' \
  && echo "$out" | grep -q 'not https: Plain, Unsafe$' && ! grep -q 'http://' "$home/calls.log"; then pass "apps: Electron apps by their app-update.yml"; else fail "apps: Electron"; echo "$out"; fi

# --- what comes from the network: an escape sequence never reaches the terminal, and dead servers do not hold up the run
electron_app Escape 'provider: generic\nurl: https://example.com/escape\n'; printf 'version: 2.0\033[2J\n' >"$home/.fake/urls/example.com_escape_latest-mac.yml"
for number in 1 2 3 4 5; do own_app "Slow$number" 1.0 "" "https://slow.example.com/$number.xml"; done
: >"$home/calls.log"; out=$(apps_run apps --no-color)
if echo "$out" | grep -q 'Escape — its update feed could not be read' && ! printf '%s' "$out" | grep -q "$(printf '\033')"; then pass "apps: no escape sequence from a feed"; else fail "apps: escape"; echo "$out"; fi
if [ "$(grep -c 'slow.example.com' "$home/calls.log")" = 3 ] && echo "$out" | grep -q 'Slow5 — its update feed could not be read'; then pass "apps: after three servers that do not answer, no more are asked"; else fail "apps: slow servers"; grep slow "$home/calls.log"; fi
rm -rf "$home/Applications/Escape.app" "$home/Applications/"Slow*.app
rm -f "$home/.fake/urls/formulae.brew.sh_api_cask.json" "$home/Library/Caches/macup/cask.json"
out=$(apps_run apps --no-color)
if echo "$out" | grep -q 'Normal 1.0 → 2.0' && echo "$out" | grep -q 'Gone — the Homebrew catalog could not be read' && echo "$out" | grep -q "Homebrew's catalog could not be read"; then
  pass "apps: without the catalog the feeds still answer"; else fail "apps: no catalog, feeds"; echo "$out"; fi

# --- a pkg installed by brew, and a release that the appcast rules out for this Mac
own_app Installer 1.0 com.example.installer
echo installer >>"$home/.fake/brew-list"
own_app Future 1.0 "" https://example.com/future.xml
cat >"$home/.fake/urls/example.com_future.xml" <<'XML'
<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>
<item><sparkle:version>200</sparkle:version><sparkle:shortVersionString>2.0</sparkle:shortVersionString><sparkle:minimumSystemVersion>99.0</sparkle:minimumSystemVersion></item>
</channel></rss>
XML
printf '[%s,%s]' '{"token":"installer","name":["Installer"],"version":"2.0","artifacts":[{"pkg":["Installer.pkg"]},{"uninstall":[{"quit":"com.example.installer"}]}]}' \
  '{"token":"future","version":"2.0.0","artifacts":[{"app":["Future.app"]}]}' >"$home/.fake/urls/formulae.brew.sh_api_cask.json"
apps_run apps --json >"$work/installed-apps.json"
jq "$work/installed-apps.json" '
app = next(a for a in data["updates"]["apps"] if a["name"] == "Installer")
assert app["origin"] == "homebrew" and "state" not in app, app' \
  && pass "apps: brew owns its installed pkg" || fail "apps: installed pkg"
jq "$work/installed-apps.json" '
app = next(a for a in data["updates"]["apps"] if a["name"] == "Future")
assert app.get("reason") == "no_feed_version", app' \
  && pass "apps: the catalog cannot offer an incompatible release" || fail "apps: incompatible release"

# --- different hosts, same long suffix
suffix=$(printf '%0201d' 1)
for number in 2 3; do
  electron_app "Long$number" "provider: generic\nurl: https://$number.example.com/$suffix/\n"
  echo "version: $number.0.0" >"$home/.fake/urls/$number.example.com_${suffix}_latest-mac.yml"
done
out=$(apps_run apps --no-color)
if echo "$out" | grep -q 'Long2 1.0 → 2.0.0' && echo "$out" | grep -q 'Long3 1.0 → 3.0.0'; then
  pass "apps: the cache distinguishes long feed URLs"; else fail "apps: long feed URLs"; fi
