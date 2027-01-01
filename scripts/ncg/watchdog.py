import os, signal, sys, time

limit, period, prefix = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3]
hz = os.sysconf('SC_CLK_TCK')


def info(pid):
    try:
        cwd = os.readlink(f'/proc/{pid}/cwd')
        stat = open(f'/proc/{pid}/stat').read()
        cmd = open(f'/proc/{pid}/cmdline', 'rb').read().replace(b'\0', b' ').decode(errors='replace').strip()
    except OSError:
        return None
    fields = stat[stat.rindex(')') + 2:].split()
    return cwd, fields[0], int(fields[1]), int(fields[2]), int(fields[19]), cmd


while True:
    time.sleep(period)
    uptime = float(open('/proc/uptime').read().split()[0])
    for name in os.listdir('/proc'):
        if not name.isdigit():
            continue
        pid = int(name)
        i = info(pid)
        if not i or not i[0].startswith(prefix):
            continue
        cwd, state, ppid, pgid, start, cmd = i
        elapsed = uptime - start / hz
        if elapsed < limit:
            continue
        print(f'watchdog {time.strftime("%H:%M:%S")} kill pid {pid} ppid {ppid} pgid {pgid} state {state} elapsed {elapsed:.0f} s cwd {cwd} cmd {cmd}', flush=True)
        try:
            os.kill(pid, signal.SIGKILL)
        except OSError as e:
            print(f'watchdog kill {pid} failed: {e}', flush=True)
