#!/bin/sh
# What windows/test.sh runs inside the container.
Xvfb :7 -screen 0 1280x900x24 >/dev/null 2>&1 &
sleep 2
timeout 180 wineboot -i >/dev/null 2>&1
bad=0
cd /win
timeout 60 wine native-test.exe || bad=1
data=$(ls -d "$HOME"/.wine/drive_c/users/*/AppData/Roaming | grep -v Public | head -1)
mkdir -p "$data/Eave"
cp /src/settings.json "$data/Eave/settings.json"
wine eave-test.exe >/tmp/eave.log 2>&1 &
sleep 12
import -window root shots/wine-window.png
timeout 60 wine touch.exe || bad=1
(timeout 30 wine touch.exe launcher 5 &) ; sleep 5
import -window root shots/wine-launcher.png
sleep 4
# A second copy hands over to the first and ends.
timeout 20 wine eave-test.exe; echo "a second copy ended with $?"
n=$(ps ax | grep -c '[e]ave-test.exe'); echo "copies running: $n"
sort /tmp/eave.log | uniq -c | sort -rn | head -8
wineserver -k
exit $bad
