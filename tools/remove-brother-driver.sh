#!/bin/sh
# Takes Brother's own DCP-7030 driver packages (monochrome laser printer driver
# and scanner module) out of service. Nothing is deleted: files are moved to a
# backup folder and can be put back.
#
# Brother's driver folder and scanner module also serve other Brother devices.
# If a print queue for a device that printScanBro does not support (another
# model, or a network connection) uses them, nothing is changed unless "force"
# is given; that queue is then removed and backed up too.
#
# usage: ./tools/remove-brother-driver.sh list     (shows what would happen)
#        sudo ./tools/remove-brother-driver.sh [force]
#        sudo ./tools/remove-brother-driver.sh restore
set -eu
BACKUP=/Library/Printers/printScanBro-brother-backup
NEW_DIR=/Library/Printers/printScanBro/
MODELS="$(dirname "$0")/../ppd/models.txt"

# Paths relative to /, one per line: two folders and the packaged PPD files.
brother_paths() {
    echo "Library/Printers/Brother"
    echo "Library/Image Capture/Devices/Brother Scanner.app"
    pkgutil --files com.Brother.Brotherdriver.Brother_PrinterDrivers_MonochromeLaser 2>/dev/null |
        grep '^Library/Printers/PPDs/Contents/Resources/.*\.gz$'
}

queue_uri() { LC_ALL=C lpstat -v "$1" | sed 's/^[^:]*: //'; }

# Queues that use one of Brother's filters.
brother_queues() {
    for ppd in /etc/cups/ppd/*.ppd; do
        if grep -q '/Library/Printers/Brother/' "$ppd" 2>/dev/null; then
            basename "$ppd" .ppd
        fi
    done
}

# Whether the queue prints over USB to a model listed in ppd/models.txt.
supported() {
    uri=$(queue_uri "$1")
    case $uri in usb://Brother/*) ;; *) return 1 ;; esac
    name=${uri#usb://Brother/}
    name=$(printf '%s' "${name%%\?*}" | sed 's/%20/ /g')
    grep -qxF "$name" "$MODELS"
}

# Brother queues for devices printScanBro does not support.
other_queues() {
    for queue in $(brother_queues); do
        supported "$queue" || echo "$queue"
    done
}

move() { # from-root to-root
    brother_paths | while IFS= read -r path; do
        [ -e "$1/$path" ] || continue
        if [ -e "$2/$path" ]; then
            echo "Skipped $2/$path: it exists already." >&2
            continue
        fi
        mkdir -p "$2/$(dirname "$path")"
        mv "$1/$path" "$2/$path"
    done
}

case "${1:-}" in
list)
    echo "Print queues to remove:"
    for queue in $(brother_queues); do
        if supported "$queue"; then echo "$queue"; else echo "$queue (other device: only with force)"; fi
    done
    echo "Files and folders to move to $BACKUP:"
    brother_paths | while IFS= read -r path; do
        [ -e "/$path" ] && echo "/$path"
    done
    exit 0
    ;;
restore)
    [ "$(id -u)" = 0 ] || { echo "Please run with sudo." >&2; exit 1; }
    [ -d $BACKUP ] || { echo "No backup in $BACKUP." >&2; exit 1; }
    move $BACKUP ""
    for ppd in $BACKUP/queues/*.ppd; do
        [ -e "$ppd" ] || continue
        queue=$(basename "$ppd" .ppd)
        lpadmin -p "$queue" -v "$(cat "$BACKUP/queues/$queue.uri")" -P "$ppd" -E
    done
    echo "Restored. The backup folder $BACKUP can now be deleted."
    exit 0
    ;;
""|force) ;;
*)
    echo "usage: $0 [list|force|restore]" >&2
    exit 1
    ;;
esac

[ "$(id -u)" = 0 ] || { echo "Please run with sudo." >&2; exit 1; }
grep -qs "$NEW_DIR" /etc/cups/ppd/*.ppd ||
    { echo "Install printScanBro first: sudo ./install.sh" >&2; exit 1; }

others=$(other_queues)
if [ -n "$others" ] && [ "${1:-}" != force ]; then
    echo "These print queues use Brother's driver for a device printScanBro does not support:" >&2
    echo "$others" >&2
    echo "They would stop working. Nothing was changed. To remove them as well" >&2
    echo "(backed up, can be restored): sudo $0 force" >&2
    exit 1
fi

mkdir -p $BACKUP/queues
for queue in $(brother_queues); do
    cp "/etc/cups/ppd/$queue.ppd" "$BACKUP/queues/$queue.ppd"
    queue_uri "$queue" > "$BACKUP/queues/$queue.uri"
    lpadmin -x "$queue"
    echo "Removed print queue $queue."
done
move "" $BACKUP
echo "Brother driver moved to $BACKUP."
