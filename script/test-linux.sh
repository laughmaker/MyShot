#!/bin/bash
# Only on a disposable GitHub runner, inside the workflow's dedicated Xvfb session.
set -euo pipefail
[[ ${GITHUB_ACTIONS:-} == true && ${RUNNER_ENVIRONMENT:-} == github-hosted && -n ${DISPLAY:-} ]]
export GDK_BACKEND=x11 GSK_RENDERER=cairo XDG_SESSION_TYPE=x11 LIBGL_ALWAYS_SOFTWARE=1
app=/usr/lib/io.github.laughmaker.myshot
worker="$app/nsh/assets/worker/ShotEngine"
test -x "$worker"
test -s "$app/nsh/assets/licenses/NSH-LICENSE-APACHE.txt"
timeout 35 "$worker" --self-test
printf 'Installed editor passed drawing, stitching, export and text drag checks.\n'
/usr/bin/MyShot &
parent=$!
trap 'kill "$parent" 2>/dev/null || true' EXIT
id=$(timeout 35 xdotool search --sync --onlyvisible --limit 1 --name '^MyShot$')
xdotool getwindowgeometry "$id"
sleep 2
xdotool mousemove --window "$id" 420 130 click 1
editor=$(timeout 25 xdotool search --sync --onlyvisible --limit 1 --name 'MyShot.*标注')
xdotool getwindowgeometry "$editor"
xdotool windowfocus "$editor"
xdotool key Return
sleep 1
/usr/bin/python3 - <<'PY'
from io import BytesIO
from PIL import Image
import subprocess
pic = Image.open(BytesIO(subprocess.check_output(['xclip','-selection','clipboard','-t','image/png','-out'],timeout=5)))
pic.load()
assert pic.size == (1440, 960) and any(a < b for a,b in pic.convert('RGB').getextrema())
print('Installed NSH host → capture → editor → clipboard', pic.size)
PY
kill -0 "$parent"
