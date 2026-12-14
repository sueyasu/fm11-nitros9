#!/bin/sh
set -eu
DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
usage() {
    echo "usage: $0 6809|6309|all [floppy|hdd]" >&2
    exit 2
}
CPU=${1:-}
PROFILE=${2:-floppy}
case "$CPU" in 6809|6309|all) ;; *) usage ;; esac
case "$PROFILE" in floppy|hdd) ;; *) usage ;; esac
[ "$#" -le 2 ] || usage
command -v lwasm >/dev/null 2>&1 || { echo "lwasm is required" >&2; exit 1; }
"$DIR/helper/l2-build-core.sh" "$CPU" listings
case "$PROFILE" in
    floppy) "$DIR/helper/l2-build-runtime.sh" "$CPU" listings ;;
    hdd) "$DIR/helper/l2-build-hdd-image.sh" "$CPU" listings ;;
esac
