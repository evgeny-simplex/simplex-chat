#!/bin/sh

# Creates stub static libraries in apps/ios/Libraries/sim so that the iOS app
# links for the simulator without the Haskell core.
# Run from repo root on macOS.

set -eu

IOS_DIR=apps/ios
PBXPROJ=$IOS_DIR/SimpleX.xcodeproj/project.pbxproj
OUT_DIR=$IOS_DIR/Libraries/sim
ARCH=arm64
MIN_IOS=15.0

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# The linker resolves symbols by name only, so the stub signatures are not checked.
cat > "$tmp/stubs.c" <<'EOF'
#include <stdio.h>
#include <stdlib.h>
static char *logged(const char *f, const char *arg) { fprintf(stderr, "core call: %s %.200s\n", f, arg ? arg : ""); fflush(stderr); return calloc(1, 1); }
void hs_init(int argc, char **argv[]) {}
void hs_init_with_rtsopts(int *argc, char **argv[]) {}
char *chat_migrate_init(char *path, char *key, char *confirm, void **ctrl) { return logged("chat_migrate_init", path); }
char *chat_migrate_init_key(char *path, char *key, int keepKey, char *confirm, int bg, void **ctrl) { *ctrl = (void *)1; return logged("chat_migrate_init_key", path); }
char *chat_close_store(void *ctl) { return logged("chat_close_store", NULL); }
char *chat_reopen_store(void *ctl) { return logged("chat_reopen_store", NULL); }
char *chat_send_cmd_retry(void *ctl, char *cmd, int retryNum) { return logged("chat_send_cmd_retry", cmd); }
char *chat_recv_msg_wait(void *ctl, int wait) { return logged("chat_recv_msg_wait", NULL); }
char *chat_parse_markdown(char *str) { return logged("chat_parse_markdown", str); }
char *chat_parse_server(char *str) { return logged("chat_parse_server", str); }
char *chat_parse_uri(char *str, int safe) { return logged("chat_parse_uri", str); }
char *chat_password_hash(char *pwd, char *salt) { return logged("chat_password_hash", NULL); }
char *chat_valid_name(char *name) { return logged("chat_valid_name", name); }
char *chat_parse_badge_code(char *code) { return logged("chat_parse_badge_code", code); }
int chat_json_length(char *str) { logged("chat_json_length", str); return 0; }
char *chat_encrypt_media(void *ctl, char *key, char *frame, int len) { return logged("chat_encrypt_media", NULL); }
char *chat_decrypt_media(char *key, char *frame, int len) { return logged("chat_decrypt_media", NULL); }
char *chat_resize_image(char *data, int len, int maxSize, int png) { return logged("chat_resize_image", NULL); }
char *chat_resize_image_uri(char *data, int len, int maxSize) { return logged("chat_resize_image_uri", NULL); }
char *chat_resize_image_file(char *path, int maxSize, int png) { return logged("chat_resize_image_file", path); }
char *chat_resize_image_file_uri(char *path, int maxSize) { return logged("chat_resize_image_file_uri", path); }
char *chat_write_file(void *ctl, char *path, char *data, int len) { return logged("chat_write_file", path); }
char *chat_read_file(char *path, char *key, char *nonce) { return logged("chat_read_file", path); }
char *chat_encrypt_file(void *ctl, char *fromPath, char *toPath) { return logged("chat_encrypt_file", fromPath); }
char *chat_decrypt_file(char *fromPath, char *key, char *nonce, char *toPath) { return logged("chat_decrypt_file", fromPath); }
EOF

if [ ! -s "$tmp/stubs.c" ]; then
    echo "Error: no extern functions found in SimpleX.h and hs_init.c" >&2
    exit 1
fi

xcrun --sdk iphonesimulator clang -arch "$ARCH" -mios-simulator-version-min="$MIN_IOS" -c "$tmp/stubs.c" -o "$tmp/stubs.o"
xcrun ar rcs "$tmp/libstubs.a" "$tmp/stubs.o"

libs=$(sed -n 's/.*isa = PBXFileReference; lastKnownFileType = archive\.ar; path = "\{0,1\}\(lib[^";]*\.a\)"\{0,1\};.*/\1/p' "$PBXPROJ")
if [ -z "$libs" ]; then
    echo "Error: no static library references found in $PBXPROJ" >&2
    exit 1
fi

mkdir -p "$OUT_DIR"
echo "$libs" | while IFS= read -r lib; do
    cp "$tmp/libstubs.a" "$OUT_DIR/$lib"
    echo "$OUT_DIR/$lib"
done
