import os
import subprocess
import time

import gdb

OUT = os.environ.get('LOCKWATCH_OUT', 'locks.txt')
TRACE = os.environ.get('LOCKWATCH_TRACE') == '1'
LOG = open(OUT, 'a', buffering=1)
HSEGSIZE = 1024
CONFLICT_OFFSET = 152
CONFLICT_WORD = 0x12800013
PROBE_AFTER = 2000


def rd(addr, n):
    return bytes(gdb.selected_inferior().read_memory(addr, n))


def u64(addr):
    return int.from_bytes(rd(addr, 8), 'little')


def i32(addr):
    return int.from_bytes(rd(addr, 4), 'little', signed=True)


def sym_addr(name):
    return int(gdb.parse_and_eval('(unsigned long) &%s' % name))


def entries(name):
    table = u64(sym_addr(name))
    if table == 0:
        return 0, []
    split, top, kcount = i32(table), i32(table + 4), i32(table + 16)
    buckets = top + split
    out = []
    for seg_index in range((buckets + HSEGSIZE - 1) // HSEGSIZE):
        seg = u64(table + 24 + 8 * seg_index)
        if seg == 0:
            continue
        raw = rd(seg, 8 * HSEGSIZE)
        for slot in range(min(HSEGSIZE, buckets - seg_index * HSEGSIZE)):
            cell = int.from_bytes(raw[8 * slot:8 * slot + 8], 'little')
            while cell:
                c = rd(cell, 24)
                out.append((int.from_bytes(c[0:8], 'little'), int.from_bytes(c[8:16], 'little')))
                cell = int.from_bytes(c[16:24], 'little')
    return kcount, out


def open_fds(pid):
    fds = {}
    d = '/proc/%d/fd' % pid
    for name in os.listdir(d):
        p = os.path.join(d, name)
        try:
            st = os.stat(p)
            target = os.readlink(p)
        except OSError:
            continue
        fds[int(name)] = (st.st_dev, st.st_ino, target)
    return fds


def snapshot():
    pid = gdb.selected_inferior().pid
    okc, objs = entries('obj_hash')
    kkc, keys = entries('key_hash')
    fds = open_fds(pid)
    locks = {}
    for _, lp in objs:
        c = rd(lp, 20)
        locks[lp] = (int.from_bytes(c[0:8], 'little'), int.from_bytes(c[8:16], 'little'), int.from_bytes(c[16:20], 'little', signed=True))
    ids = {}
    for fd, lp in keys:
        ids.setdefault(lp, []).append(fd)
    by_inode = {}
    for fd, (dev, ino, _) in fds.items():
        by_inode.setdefault((dev, ino), []).append(fd)
    return pid, okc, kkc, locks, ids, fds, by_inode


def describe(lp, locks, ids, fds, by_inode):
    dev, ino, readers = locks[lp]
    registered = []
    live = False
    for i in sorted(ids.get(lp, [])):
        f = fds.get(i)
        if f is None:
            registered.append('%d closed' % i)
        elif (f[0], f[1]) == (dev, ino):
            registered.append('%d open %s' % (i, f[2]))
            live = True
        else:
            registered.append('%d reused %s' % (i, f[2]))
    unregistered = ['%d %s' % (i, fds[i][2]) for i in sorted(by_inode.get((dev, ino), [])) if i not in ids.get(lp, [])]
    state = 'live' if live else 'stale'
    return state, 'dev %d ino %d readers %d %s; registered fds: %s; open, not registered: %s' % (
        dev, ino, readers, state, ', '.join(registered) or '-', ', '.join(unregistered) or '-')


def find_inode(ino):
    try:
        r = subprocess.run(['find', '.', '/tmp', '-xdev', '-inum', str(ino)], capture_output=True, text=True, timeout=60)
        return ', '.join(r.stdout.split()) or 'not found'
    except Exception as e:
        return 'find failed: %r' % (e,)


def table(prefix):
    pid, okc, kkc, locks, ids, fds, by_inode = snapshot()
    LOG.write('%stable: obj_hash %d entries (kcount %d), key_hash %d entries (kcount %d)\n' % (
        prefix, len(locks), okc, sum(len(v) for v in ids.values()), kkc))
    for lp in locks:
        LOG.write('%s  %s\n' % (prefix, describe(lp, locks, ids, fds, by_inode)[1]))


def reg(name):
    return int(gdb.parse_and_eval('$' + name)) & 0xffffffffffffffff


def fd_path(fd):
    try:
        return os.readlink('/proc/%d/fd/%d' % (gdb.selected_inferior().pid, fd))
    except OSError:
        return 'not open'


class Trace(gdb.Breakpoint):
    def __init__(self, spec, name):
        super().__init__(spec, internal=True)
        self.name = name

    def stop(self):
        try:
            fd = reg('x0') & 0xffffffff
            if self.name == 'lockFile':
                LOG.write('-- lockFile fd %d dev %d ino %d for_writing %d: %s\n' % (fd, reg('x1'), reg('x2'), reg('x3') & 0xffffffff, fd_path(fd)))
            else:
                LOG.write('-- unlockFile fd %d: %s\n' % (fd, fd_path(fd)))
            table('   before the call, ')
        except Exception as e:
            LOG.write('-- %s: trace failed: %r\n' % (self.name, e))
        return False


def dump(reason, full):
    pid, okc, kkc, locks, ids, fds, by_inode = snapshot()
    stale = []
    lines = []
    for lp in locks:
        state, text = describe(lp, locks, ids, fds, by_inode)
        if state == 'stale':
            stale.append(text)
        if not full and text.endswith('open, not registered: -'):
            continue
        if not full and state == 'live':
            lines.append('  colliding? ' + text)
        elif not full:
            lines.append('  colliding ' + text)
    LOG.write('== %s pid %d at %.3f: obj_hash %d entries (kcount %d), key_hash %d entries (kcount %d), %d open fds, %d live, %d stale\n' % (
        reason, pid, time.time(), len(locks), okc, sum(len(v) for v in ids.values()), kkc, len(fds), len(locks) - len(stale), len(stale)))
    for line in lines:
        LOG.write(line + '\n')
    for text in (stale if full else stale[:50]):
        LOG.write('  stale ' + text + '\n')
    if full:
        for lp in locks:
            state, text = describe(lp, locks, ids, fds, by_inode)
            if state == 'stale':
                LOG.write('  inode %d: %s\n' % (locks[lp][1], find_inode(locks[lp][1])))


class Conflict(gdb.Breakpoint):
    hits = 0

    def stop(self):
        Conflict.hits += 1
        try:
            dump('conflict %d' % Conflict.hits, False)
        except Exception as e:
            LOG.write('== conflict %d: dump failed: %r\n' % (Conflict.hits, e))
        return False


class Probe(gdb.Breakpoint):
    calls = 0

    def stop(self):
        Probe.calls += 1
        if Probe.calls == PROBE_AFTER:
            try:
                dump('probe at lockFile call %d' % PROBE_AFTER, True)
            except Exception as e:
                LOG.write('== probe: dump failed: %r\n' % (e,))
            gdb.post_event(self.disable)
        return False

    def disable(self):
        self.enabled = False


class Exit(gdb.Breakpoint):
    def stop(self):
        try:
            dump('exit, %d conflicts' % Conflict.hits, True)
            if TRACE:
                table('   at exit, ')
        except Exception as e:
            LOG.write('== exit: dump failed: %r\n' % (e,))
        return False


lock_file = sym_addr('lockFile')
word = int.from_bytes(rd(lock_file + CONFLICT_OFFSET, 4), 'little')
LOG.write('lockFile at %#x, word at +%d: %#010x (expected %#010x)\n' % (lock_file, CONFLICT_OFFSET, word, CONFLICT_WORD))
if word == CONFLICT_WORD:
    Conflict('*%#x' % (lock_file + CONFLICT_OFFSET), internal=True)
    Exit('*%#x' % sym_addr('freeFileLocking'), internal=True)
    if TRACE:
        Trace('*%#x' % lock_file, 'lockFile')
        Trace('*%#x' % sym_addr('unlockFile'), 'unlockFile')
    else:
        Probe('*%#x' % lock_file, internal=True)
else:
    LOG.write('conflict path not found: counts only\n')
