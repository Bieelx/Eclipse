#!/bin/bash
# Gera dist/Eclipse-<versão>.dmg.
#
#   ./dmg.sh          usa a versão atual
#   ./dmg.sh 4.1      muda a versão para 4.1 (build +1) e gera o DMG
set -euo pipefail
exec "$(dirname "$0")/scripts/build.sh" dmg "$@"
