#!/bin/sh
# Runs the focus engine's geometry tests (Browser/FocusEngine/focus-engine.js) in Node.
set -e
cd "$(dirname "$0")"
node --test focus-engine.test.js
