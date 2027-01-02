#!/bin/sh
# Builds the flight core when needed and starts the simulation.
cd "$(dirname "$0")" || exit 1
PATH="/opt/homebrew/bin:$PATH"
for tool in cmake godot; do
  command -v "$tool" >/dev/null || { echo "$tool fehlt: brew install ${tool}"; exit 1; }
done
cmake -S . -B build >build.log 2>&1 && cmake --build build -j 8 >>build.log 2>&1 || { tail -20 build.log; exit 1; }
# macOS claims EdgeTX transmitters for its game controller service, which then never reports them.
# This makes Godot read USB joysticks directly.
export SDL_JOYSTICK_MFI=0

# Also after an update: Godot has to read new scripts and pictures once.
godot --headless --path game --import >/dev/null 2>&1
exec godot --path game "$@"
