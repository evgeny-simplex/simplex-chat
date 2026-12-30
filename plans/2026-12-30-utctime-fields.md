# UTCTime fields with less allocation

sqlcipher-simple: https://github.com/evgeny-simplex/sqlcipher-simple/tree/ep/utctime-fields

## Problem

sqlcipher-simple writes each UTCTime field through a Builder, `toByteString` and `decodeUtf8`,
and reads it with an attoparsec parser on Text with `Integer` and `Pico` arithmetic
(ToField.hs:130-132, FromField.hs:182-186, Time/Implementation.hs:41-106).
Most rows of messages, deliveries and items have several timestamps.

## Decisions

- sqlcipher-simple writes the same text with less allocation, and reads the text it writes without attoparsec;
  other text is read by the attoparsec parser, as before.
- `cabal.project`: sqlcipher-simple pinned to commit `51450c93` of the sqlcipher-simple fork during review.
- `scripts/nix/sha256map.nix`: the hash of that commit.
- After the sqlcipher-simple pull request is merged:
  - the pin is replaced by the merged simplex-chat/sqlcipher-simple commit;
  - `scripts/nix/sha256map.nix` is updated.

## Tests

- Reduced build with the direct, group, local chats and chat list pagination tests,
  as item and chat list paging compares timestamps as text.
