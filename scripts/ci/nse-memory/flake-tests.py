import sys

ANCHOR = '            "aarch64-darwin" = {\n'
OUTPUT = '              "aarch64-darwin:test:simplex-chat-test" = (drv pkgs).simplex-chat.components.tests.simplex-chat-test;\n'

path = sys.argv[1]
text = open(path).read()
if text.count(ANCHOR) != 1:
    sys.exit(f"{path}: expected one aarch64-darwin output set")
open(path, "w").write(text.replace(ANCHOR, ANCHOR + OUTPUT))
print(f"{path}: output aarch64-darwin:test:simplex-chat-test added")
