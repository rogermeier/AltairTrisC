#!/bin/sh
# Run tetrisc.bin in the SIMH altairz80 simulator.
#   ./run.sh           88-2SIO configuration (run.ini)
#   ./run.sh --88sio   88-SIO configuration (run_88sio.ini)
# If altairz80 is not on your PATH, point ALTAIRZ80 at it:
#   ALTAIRZ80=~/local/bin/altairz80 ./run.sh
cd "$(dirname "$0")" || exit 1
INI=run.ini
[ "$1" = "--88sio" ] && INI=run_88sio.ini
"${ALTAIRZ80:-altairz80}" "$INI" tetrisc.bin
