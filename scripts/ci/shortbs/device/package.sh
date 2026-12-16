#!/bin/bash

# Makes the test package of run.sh for AWS Device Farm (the APPIUM_PYTHON layout: tests/, requirements.txt, wheelhouse/)
# and the extra data zip with the chat database, which Device Farm extracts to the phone's external storage as
# devicefarm-data/files_chat.db: prepare.sh's databases, renamed as the Android app names them, and the display names of
# the chats, which run.sh finds on the chat list to open them.
# Usage: scripts/ci/shortbs/device/package.sh <prepare.sh data dir> <out dir>

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
data=$(cd "$1" && pwd)
mkdir -p "$2"
out=$(cd "$2" && pwd)
pkg=$(mktemp -d)
mkdir -p "$pkg/tests/data" "$pkg/wheelhouse"
cp "$here/run.sh" "$here/test_run.py" "$here/ui" "$here/screen-tree.py" "$here/prefs.py" "$here/prefs-edit.py" "$pkg/tests/"
cp "$data/simplex_v1_agent.db" "$pkg/tests/data/files_agent.db"
sha256sum "$data/simplex_v1_chat.db" | cut -c 1-64 > "$pkg/tests/data/files_chat.db.sha256"
sqlite3 "$data/simplex_v1_chat.db" "SELECT display_name FROM group_profiles UNION SELECT display_name FROM contact_profiles UNION SELECT local_display_name FROM groups UNION SELECT local_display_name FROM contacts" > "$pkg/tests/data/names.txt"
echo "names: $(wc -l < "$pkg/tests/data/names.txt")"
echo "six==1.16.0" > "$pkg/requirements.txt"
pip download --quiet --no-deps --only-binary :all: -d "$pkg/wheelhouse" six==1.16.0
rm -f "$out/devicefarm-tests.zip" "$out/devicefarm-extra.zip"
(cd "$pkg" && zip -q -r -X "$out/devicefarm-tests.zip" tests requirements.txt wheelhouse)
extra=$(mktemp -d)
mkdir -p "$extra/devicefarm-data"
ln "$data/simplex_v1_chat.db" "$extra/devicefarm-data/files_chat.db" 2> /dev/null || cp "$data/simplex_v1_chat.db" "$extra/devicefarm-data/files_chat.db"
(cd "$extra" && zip -q -r -X "$out/devicefarm-extra.zip" devicefarm-data)
rm -rf "$pkg" "$extra"
ls -la "$out"
unzip -l "$out/devicefarm-tests.zip"
