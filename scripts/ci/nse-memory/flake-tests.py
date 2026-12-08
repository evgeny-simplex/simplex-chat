import sys

path, system = sys.argv[1], sys.argv[2]
anchor = f'            "{system}" = {{\n'
output = f'              "{system}:test:simplex-chat-test" = (drv pkgs).simplex-chat.components.tests.simplex-chat-test;\n'
text = open(path).read()
if text.count(anchor) != 1:
    sys.exit(f"{path}: expected one {system} output set")
open(path, "w").write(text.replace(anchor, anchor + output))
print(f"{path}: output {system}:test:simplex-chat-test added")
