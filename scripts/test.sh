#!/bin/bash
# Roda os testes só com as Command Line Tools (sem Xcode).
# Uso: scripts/test.sh [--filter NomeDoTeste]
set -o pipefail
F=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
L=/Library/Developer/CommandLineTools/Library/Developer/usr/lib
cd "$(dirname "$0")/.." || exit 1
# As pastas temporárias que os testes criam (nunca as do app, que são clave-ogg-* e clave-mashup-*).
TMP="${TMPDIR:-/tmp}"
sobras() {
  find "$TMP" -maxdepth 1 \( -name 'clave-tags-*' -o -name 'clave-tests-*' -o -name 'clave-lib-*' \
    -o -name 'clave-app-*' -o -name 'clave-db-*' -o -name 'clave-settings-*' \) "$@" -exec rm -rf {} + 2>/dev/null
}
# Sobras de rodadas antigas, interrompidas no meio (mais de uma hora).
sobras -mmin +60
MARCA=$(mktemp "$TMP/clave-rodada-XXXXXX")
swift test \
  -Xswiftc -F -Xswiftc "$F" \
  -Xlinker -F -Xlinker "$F" \
  -Xlinker -rpath -Xlinker "$F" \
  -Xlinker -rpath -Xlinker "$L" \
  "$@" 2>&1
STATUS=$?
# E as desta rodada: sem isto, cada rodada deixava de 100 MB a 1 GB na pasta temporária do Mac.
sobras -newer "$MARCA"
rm -f "$MARCA"
exit $STATUS
