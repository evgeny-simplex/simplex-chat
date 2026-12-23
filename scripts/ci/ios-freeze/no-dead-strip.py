#!/usr/bin/env python3

# Sets DEAD_CODE_STRIPPING = NO in both build configurations of the SimpleXChat target.
# Usage: python3 -I scripts/ci/ios-freeze/no-dead-strip.py apps/ios/SimpleX.xcodeproj/project.pbxproj

import sys

path = sys.argv[1]
with open(path) as f:
    text = f.read()
for config in ("5CE2BA732845308900EC33A6 /* Debug */", "5CE2BA742845308900EC33A6 /* Release */"):
    head = config + " = {\n\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = {\n"
    if text.count(head) != 1:
        sys.exit(f"error: {config} is not in {path} once")
    start = text.index(head)
    if "PRODUCT_BUNDLE_IDENTIFIER = chat.simplex.SimpleXChat;" not in text[start:text.index("\n\t\t};", start)]:
        sys.exit(f"error: {config} is not a configuration of SimpleXChat")
    text = text.replace(head, head + "\t\t\t\tDEAD_CODE_STRIPPING = NO;\n")
with open(path, "w") as f:
    f.write(text)
print("DEAD_CODE_STRIPPING = NO for SimpleXChat, Debug and Release")
