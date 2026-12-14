# Sourced by listing-only build modes after ASBASE and OUT are set.
# Reassemble into a temporary directory and refuse to publish a listing
# unless the generated binary matches the already-built module.
fm11_list_module() (
    src=$1
    module=$2
    [ -f "$OUT/$module" ] || {
        echo "Missing $OUT/$module; build the target image first." >&2
        exit 1
    }
    tmp=$(mktemp -d "$OUT/.listing.XXXXXX")
    trap 'rm -rf "$tmp"' EXIT
    trap 'exit 1' HUP INT TERM
    # Use exactly the assembler flags of the corresponding normal build.
    # shellcheck disable=SC2086
    $ASBASE --format=os9 --output="$tmp/$module" --list="$tmp/$module.lst" "$src"
    if ! cmp -s "$tmp/$module" "$OUT/$module"; then
        echo "Binary mismatch: $OUT/$module; check CPU, build profile, source revision and NOS9 version options." >&2
        exit 1
    fi
    [ -s "$tmp/$module.lst" ] || exit 1
    mv -f "$tmp/$module.lst" "$OUT/$module.lst"
    echo "  $OUT/$module.lst (binary verified)"
)
