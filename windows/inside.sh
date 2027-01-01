#!/bin/sh
# What windows/test.sh runs inside the container.
Xvfb :7 -screen 0 1280x900x24 >/dev/null 2>&1 &
sleep 2
timeout 180 wineboot -i >/dev/null 2>&1
bad=0
cd /win
data=$(ls -d "$HOME"/.wine/drive_c/users/*/AppData/Roaming | grep -v Public | head -1)
mkdir -p "$data/Eave"
cp /src/settings.json "$data/Eave/settings.json"
timeout 60 wine native-test.exe & native=$!
wine eave-test.exe >/tmp/eave.log 2>&1 & eave=$!
sleep 12
wait $native || bad=1
import -window root shots/wine-window.png
timeout 60 wine touch.exe >/tmp/touch.log || slid=no
cat /tmp/touch.log
if [ "${slid:-yes}" = no ]; then
    # Where nothing can be drawn, Blood's window loop tries again for ever and never comes to the touches.
    if grep -q 'CreateGraphicsPipelineState failed' /tmp/eave.log && ! grep -q 'did not start' /tmp/touch.log; then
        echo "slides: NOT TESTED after all, because this Wine cannot draw Eave. GitHub's Windows tests them."
    else bad=1; fi
fi
(timeout 30 wine touch.exe launcher 5 &) ; sleep 5
import -window root shots/wine-launcher.png
sleep 4
# A second copy hands over to the first and ends.
timeout 20 wine eave-test.exe >/dev/null 2>&1
[ $? != 124 ] && echo "a second copy ended" || { echo "FAILED: a second copy keeps running"; bad=1; }
kill -0 $eave 2>/dev/null && echo "the first still runs" || { echo "FAILED: Eave ended by itself"; bad=1; }
sort /tmp/eave.log | uniq -c | sort -rn | head -8
wineserver -k
exit $bad
