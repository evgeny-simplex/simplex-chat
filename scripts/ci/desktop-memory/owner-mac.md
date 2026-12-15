# SimpleX's memory on your Mac

The script starts your installed SimpleX with two logs of its memory and later splits the running app's memory into the
report's rows. It changes nothing in SimpleX's data or settings: the app runs on its own data as always, and the script
writes only into `~/simplex-memory`. It needs `python3` (macOS offers the Command Line Tools when it is missing).

Optional, for the JVM's rows (a JDK 17 or newer; without it they stay in the system's rows):

```sh
brew install --cask corretto@17
```

1. Quit SimpleX (⌘Q), then in Terminal, a few seconds:

```sh
mkdir -p ~/simplex-memory/tools
cd ~/simplex-memory/tools
for f in app-memory.sh breakdown.py breakdown-mac.py eventlog.py; do curl -fsSLO "https://raw.githubusercontent.com/evgeny-simplex/simplex-chat/448f884d206303767ce7df74f885c295fc2a70b1/scripts/ci/desktop-memory/$f"; done
chmod +x app-memory.sh
./app-memory.sh launch ~/simplex-memory
```

2. Use SimpleX as usual for 30 minutes or longer, then, with SimpleX open, about a minute:

```sh
~/simplex-memory/tools/app-memory.sh snapshot ~/simplex-memory
```

It asks for your password (vmmap and footprint read the app's memory as root) and prints the table. Each snapshot is a
folder `~/simplex-memory/snapshot-<date>-<time>`: `table.md` and the raw outputs of vmmap, footprint and the JVM, without
message content. `~/simplex-memory/app.log` is the app's own output; the table does not need it. Quit SimpleX and start
it as usual to run it without the logs.
