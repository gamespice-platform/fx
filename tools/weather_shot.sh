#!/usr/bin/env bash
# Rain and snow beside and under a roof, in both renderers, to screenshots/weather_roof/<renderer>/.
# Run it on a GPU box: GPU_XORG=1 gpu.sh shot gs-fx xvfb-run -a bash tools/weather_shot.sh
#
#   bash tools/weather_shot.sh
set -uo pipefail
cd "$(dirname "$0")/.."
rc=0
for renderer in forward_plus gl_compatibility; do
	out="$PWD/screenshots/weather_roof/$renderer"
	mkdir -p "$out"
	for view in outdoor indoor; do
		for kind in rain snow; do
			timeout 120 xvfb-run -a godot --path . --resolution 1280x720 --rendering-method "$renderer" \
				res://examples/weather_demo.tscn -- --roof "$view" "$kind" --shot "$out/${view}_$kind.png" || rc=1
		done
	done
done
exit $rc
