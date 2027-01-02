#!/bin/bash
# Exercise the release CLI's failure handling without credentials or network access.
set -e

if [[ ${1:-} == scenario ]]; then
    source "$(dirname "$0")/release.sh"
    PROJECT_ROOT="$2"
    RELEASE_DIR="$PROJECT_ROOT/releases"
    APPLE_ID=""
    fail="$3"
    step() {
        echo "$1" >> "$PROJECT_ROOT/steps"
        [[ "$1" != "$fail" ]]
    }

    validate_environment() { :; }
    find_sparkle_tools() { echo "$PROJECT_ROOT"; }
    generate_release_notes() { :; }
    set_version() { :; }
    get_build() { echo 54; }
    set_build() { :; }
    build_archive() { step archive; }
    sign_firefox_extension() { :; }
    export_app() { echo "$PROJECT_ROOT/TextWarden.app"; }
    python3() {
        if [[ "$1" == -c ]]; then command python3 "$@"; fi
    }
    create_github_release() { step publish; }
    git() {
        case "$1" in
            rev-list) echo 0 ;;
            show)
                case "$2" in
                    v0.9.1:appcast.xml) cat "$PROJECT_ROOT/feed" ;;
                    v0.9.1:BrowserExtension/manifest.json) echo '{"version":"0.9.1.55"}' ;;
                    *) exit 1 ;;
                esac ;;
            commit) step commit ;;
            push) exit 1 ;;
        esac
    }
    ditto() { step copy; }
    hdiutil() { step "$1"; }
    codesign() {
        case "$*" in
            *"--sign $DEVELOPER_ID --identifier $BUNDLE_ID.dmg "*) step sign ;;
            *"--verify --strict "*) step check-image ;;
            *"--verify --deep --strict "*) step check-app ;;
            *) exit 1 ;;
        esac
    }
    xcrun() {
        step "$2" || return 1
        if [[ "$2" == submit ]]; then
            if [[ "$fail" == rejected ]]; then echo 'status: Invalid'; else echo 'status: Accepted'; fi
        fi
    }
    spctl() { step "$3"; }
    update_appcast() { step appcast; }

    export fail PROJECT_ROOT
    if [[ "$5" == upload ]]; then
        do_upload "$4"
    else
        do_release "$4" --yes
    fi
    exit 0
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Punctuation and formatting survive the trip from commit text to the update feed.
(
    source "$(dirname "$0")/release.sh"
    PROJECT_ROOT="$tmp/render"
    mkdir -p "$PROJECT_ROOT"
    printf '%s' '<rss><channel><title>Releases</title></channel></rss>' > "$PROJECT_ROOT/appcast.xml"
    dmg="$PROJECT_ROOT/TextWarden.dmg"
    touch "$dmg"
    notes=$(cat <<'NOTES'
## What's Changed
- Render **examples** with `code` and <angle brackets>.
- Preserve three consecutive apostrophes: '''
NOTES
)
    update_appcast "1.2.3" "56" "$dmg" "example" "$notes" false release >/dev/null
    python3 - "$PROJECT_ROOT/appcast.xml" <<'PYTHON'
import sys
import xml.etree.ElementTree as ET

item = ET.parse(sys.argv[1]).find("./channel/item")
assert item.findtext("title") == "1.2.3"
description = item.findtext("description")
assert "<b>examples</b>" in description and "<code>code</code>" in description
assert "&lt;angle brackets&gt;" in description
from html import unescape
assert "three consecutive apostrophes: \'\'\'" in unescape(description)
PYTHON
)

cat > "$tmp/sign_update" <<'SIGN'
#!/bin/bash
action=sparkle
if [[ "$1" == --verify ]]; then
    [[ "$3" == example ]] || exit 1
    action=verify-sparkle
fi
echo "$action" >> "$PROJECT_ROOT/steps"
[[ "$action" != "$fail" ]] || exit 1
echo 'sparkle:edSignature="example" length="10"'
SIGN
chmod +x "$tmp/sign_update"

# An independent shell keeps errexit active even when the caller expects failure.
run_case() {
    local failure="$1" version="${2:-0.9.1}" result=0 steps
    : > "$tmp/steps"
    bash "$0" scenario "$tmp" "$failure" "$version" "$4" > "$tmp/log" 2>&1 || result=$?
    steps=$(paste -sd ' ' "$tmp/steps")
    if [[ -n "$3" ]]; then
        [[ $result == 0 && "$steps" == "$3" ]] && return 0
    elif [[ $result != 0 && "$steps" != *appcast* && "$steps" != *commit* && "$steps" != *publish* ]]; then
        case "$failure" in
            rejected) [[ "$steps" == *submit ]] && return 0 ;;
            check-app|execute) [[ "$steps" == *"$failure detach" ]] && return 0 ;;
            *) [[ "$steps" == *"$failure" ]] && return 0 ;;
        esac
    fi
    cat "$tmp/log" >&2
    echo "Unexpected release result for $failure ($version): $result, $steps" >&2
    exit 1
}

prefix='archive copy create sign check-image history'
suffix='sparkle verify-sparkle appcast commit'
run_case none 0.9.1 "$prefix submit staple validate open attach check-app execute detach $suffix"
run_case history 0.9.1-beta.1 "$prefix $suffix"
for failure in archive copy create sign check-image history submit rejected staple validate open attach check-app execute detach sparkle verify-sparkle; do
    run_case "$failure"
done
cat > "$tmp/feed" <<'XML'
<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item>
<sparkle:shortVersionString>0.9.1</sparkle:shortVersionString>
<enclosure length="10" sparkle:edSignature="example"/>
</item></channel></rss>
XML
printf 0123456789 > "$tmp/releases/TextWarden-0.9.1-Universal.dmg"
run_case none 0.9.1 'verify-sparkle check-image validate open attach check-app execute detach publish' upload
run_case verify-sparkle 0.9.1 '' upload
run_case execute 0.9.1 '' upload

# Archive pins must never replace a developer's package choices after a build.
(
    source "$(dirname "$0")/release.sh"
    PROJECT_ROOT="$tmp/pins"
    resolved="$PROJECT_ROOT/$PROJECT/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
    mkdir -p "$(dirname "$resolved")"
    printf 'archive' > "$PROJECT_ROOT/pins"
    expect_pins() { [[ $(cat "$resolved") == archive ]]; }
    with_release_packages "$PROJECT_ROOT/pins" expect_pins
    [[ ! -e "$resolved" ]]
    printf 'developer' > "$resolved"
    if with_release_packages "$PROJECT_ROOT/pins" false; then exit 1; fi
    [[ $(cat "$resolved") == developer ]]
    with_release_packages "$PROJECT_ROOT/pins" expect_pins
    [[ $(cat "$resolved") == developer ]]
)
echo "Release packaging checks passed"

# A later checkout must not change the notes uploaded for a tag.
(
    source "$(dirname "$0")/release.sh"
    tagged=$(generate_release_notes 0.9.1)
    [[ "$tagged" == "## Highlights"* && "$tagged" == *"Full changelog"* ]]
    PROJECT_ROOT="$tmp/notes"
    mkdir -p "$PROJECT_ROOT/docs/release-notes"
    file="$PROJECT_ROOT/docs/release-notes/0.9.1.md"
    printf '%s\n' '## Highlights' '- Draft' > "$file"
    if generate_release_notes 0.9.1 2>/dev/null; then exit 1; fi
    git() {
        [[ "$*" == "-C $PROJECT_ROOT show v0.9.1:docs/release-notes/0.9.1.md" ]] || return 1
        printf '%s\n' "$tagged"
    }
    [[ $(generate_release_notes 0.9.1 v0.9.1) == "$tagged" ]]
)
