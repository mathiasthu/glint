#!/bin/zsh
# Installs build/Glint.app to /Applications. The old copy goes to the Bin.
set -euo pipefail
cd "${0:A:h}/.."
codesign --verify --strict build/Glint.app
/usr/bin/osascript -e 'tell application id "net.mathias.nab" to quit' 2>/dev/null || true
sleep 1
[ -d /Applications/Nab.app ] && /usr/bin/trash /Applications/Nab.app   # The old name.
[ -d /Applications/Glint.app ] && /usr/bin/trash /Applications/Glint.app
/usr/bin/ditto build/Glint.app /Applications/Glint.app
codesign --verify --strict /Applications/Glint.app && echo "installed /Applications/Glint.app"
