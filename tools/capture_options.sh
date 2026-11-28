#!/bin/sh
# Runs the installed legacy Brother filter (needs Rosetta) over a text page with
# one option changed at a time. Output goes to captures/ (not committed).
set -eu
cd "$(dirname "$0")/.."
mkdir -p captures
PPD=/etc/cups/ppd/Brother_DCP_7030.ppd
F=/Library/Printers/Brother/Filter/rastertobrother2140.bundle/Contents/MacOS/rastertobrother2140
printf 'printScanBro test page\n' > captures/text.txt
run() {
    name=$1; opts=$2; copies=${3:-1}
    cupsfilter -p $PPD -m application/vnd.cups-raster -o "$opts" captures/text.txt > captures/opt-$name.ras 2>/dev/null
    PPD=$PPD $F 1 user title "$copies" "$opts" captures/opt-$name.ras > captures/opt-$name.prn 2>/dev/null
}
run a4 "PageSize=A4"
run letter "PageSize=Letter"
run legal "PageSize=Legal"
run a5 "PageSize=A5"
run a6 "PageSize=A6"
run b5 "PageSize=ISOB5"
run jisb5 "PageSize=B5"
run exec "PageSize=Executive"
run dl "PageSize=EnvDL"
run c5 "PageSize=EnvC5"
run com10 "PageSize=Env10"
run monarch "PageSize=EnvMonarch"
run 300 "PageSize=A4 Resolution=300dpi"
run hq1200 "PageSize=A4 Resolution=1200dpi"
run eco "PageSize=A4 TonerSaveMode=ON"
run curl "PageSize=A4 BRLessPaperCurl=ON"
run fix "PageSize=A4 BRFixIntensity=ON"
run thick "PageSize=A4 BRMediaType=Thick"
run thin "PageSize=A4 BRMediaType=Thin"
run thicker "PageSize=A4 BRMediaType=ThickPaper2"
run bond "PageSize=A4 BRMediaType=BOND"
run trans "PageSize=A4 BRMediaType=Transparencies"
run env "PageSize=EnvDL BRMediaType=Env"
run manual "PageSize=A4 InputSlot=Manual"
run copies3 "PageSize=A4" 3
run recycled "PageSize=A4 BRMediaType=Recycled"
run transp "PageSize=A4 BRMediaType=Transparency"
run envthick "PageSize=EnvDL BRMediaType=EnvThick"
run envthin "PageSize=EnvDL BRMediaType=EnvThin"
run a5rot "PageSize=A5Rotated"
run dlrot "PageSize=EnvPRC5Rotated"
run a4long "PageSize=210x405mm"
run 3x5 "PageSize=3x5"
run postcard "PageSize=Postcard"
run b6 "PageSize=ISOB6"
run you4 "PageSize=EnvYou4"
run chou3 "PageSize=EnvChou3"
run custom "PageSize=Custom.400x500"
