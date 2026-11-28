#!/bin/sh
# Installs the print filter, a print queue (made the default) and, for devices
# with a scanner, the scan service. Existing queues stay.
# usage: sudo ./install.sh        (run "make" first)
#        sudo ./install.sh remove
set -eu
cd "$(dirname "$0")"
DIR=/Library/Printers/printScanBro
LABEL=io.github.raxakk.printscanbro.scand
AGENT=/Library/LaunchAgents/$LABEL.plist
# Name used by versions before 2026-11-28; removed when found.
OLD_LABEL=org.example.printscanbro.scand

[ "$(id -u)" = 0 ] || { echo "Please run with sudo." >&2; exit 1; }
# The scan service starts in the session of the user who called sudo, and at
# login for every other user (one of them serves the scanner to all).
USER_ID=${SUDO_UID:-0}

# Stops the scan service in every logged-in user's session, also under its old
# name, and removes the old agent file.
stop_service() {
    for uid in $(ps -axo uid=,comm= | awk '$2 ~ /\/loginwindow$/ { print $1 }' | sort -u); do
        for label in $LABEL $OLD_LABEL; do
            launchctl bootout "gui/$uid/$label" 2>/dev/null || continue
            # bootout returns before the service is gone; bootstrap would fail then.
            for _ in 1 2 3 4 5 6 7 8 9 10; do
                launchctl print "gui/$uid/$label" >/dev/null 2>&1 || break
                sleep 1
            done
        done
    done
    rm -f "/Library/LaunchAgents/$OLD_LABEL.plist"
}

if [ "${1:-}" = remove ]; then
    stop_service
    for ppd in /etc/cups/ppd/*.ppd; do
        if grep -q "$DIR/" "$ppd" 2>/dev/null; then
            lpadmin -x "$(basename "$ppd" .ppd)"
        fi
    done
    rm -f $AGENT $DIR/rastertopsb $DIR/commandtopsb $DIR/psbscand
    rmdir $DIR 2>/dev/null || true
    echo "Removed."
    exit 0
fi

for file in build/rastertopsb build/commandtopsb .build/release/psbscand; do
    [ -x $file ] || { echo "$file is missing, run make first." >&2; exit 1; }
done

# First connected Brother printer that has a PPD, from URIs like
# usb://Brother/HL-2140%20series?serial=...
URI= MODEL=
for uri in $(lpinfo --include-schemes usb -v | awk '$2 ~ /^usb:\/\/Brother\// { print $2 }'); do
    name=${uri#usb://Brother/}
    name=$(printf '%s' "${name%%\?*}" | sed 's/%20/ /g')
    if [ -f "build/ppd/$name.ppd" ]; then
        URI=$uri MODEL=$name
        break
    fi
done
[ -n "$URI" ] || { echo "No supported Brother printer found on USB (see ppd/models.txt). Is it switched on?" >&2; exit 1; }
QUEUE=$(printf '%s' "$MODEL" | tr -c 'A-Za-z0-9' '_')_printScanBro
[ "$MODEL" = DCP-7030 ] || echo "Note: $MODEL is untested."

stop_service
install -d -o root -g wheel -m 755 $DIR
install -o root -g wheel -m 755 build/rastertopsb $DIR/rastertopsb
install -o root -g wheel -m 755 build/commandtopsb $DIR/commandtopsb
install -o root -g wheel -m 755 .build/release/psbscand $DIR/psbscand
codesign --force --sign - $DIR/rastertopsb
codesign --force --sign - $DIR/commandtopsb
codesign --force --sign - $DIR/psbscand

lpadmin -p "$QUEUE" -D "Brother $MODEL (printScanBro)" -v "$URI" -P "build/ppd/$MODEL.ppd" -E -o printer-is-shared=false
lpadmin -d "$QUEUE"
echo "Installed print queue $QUEUE."

# A per-user default would override the system default.
[ "$USER_ID" = 0 ] || sudo -u "#$USER_ID" -H lpoptions -d "$QUEUE" >/dev/null
echo "$QUEUE is now the default printer."

case $MODEL in
DCP-*|MFC-*)
    install -o root -g wheel -m 644 launchd/$LABEL.plist $AGENT
    /usr/libexec/PlistBuddy -c "Add :ProgramArguments: string $MODEL" $AGENT
    if [ "$USER_ID" != 0 ]; then
        launchctl bootstrap "gui/$USER_ID" $AGENT
        echo "Started the scan service."
    else
        echo "The scan service starts at the next login."
    fi
    if [ -e "/Library/Image Capture/Devices/Brother Scanner.app" ]; then
        echo "Warning: Brother's old scanner module is installed. It keeps the scanner busy"
        echo "while Image Capture is open, so scanning fails. To take it out of service:"
        echo "  sudo ./tools/remove-brother-driver.sh"
    fi
    ;;
*)
    rm -f $AGENT
    ;;
esac
