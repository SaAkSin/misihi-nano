"""Checks both processors: results, faults that must end the machine, idle time."""
import os, statistics, sys, time
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'host'))
import run
cpu = sys.argv[1]; png = open(sys.argv[2], 'rb').read(); jpg = open(sys.argv[3], 'rb').read()
SIDE = b'\x40\x01'
def stat(pid):
    f = open('/proc/%d/stat' % pid).read().rsplit(')', 1)[1].split()
    return (int(f[11]) + int(f[12])) / os.sysconf('SC_CLK_TCK')
def rss(pid):
    return [int(l.split()[1]) // 1024 for l in open('/proc/%d/status' % pid) if l.startswith('VmRSS')][0]
start = []
for i in range(10):
    t = time.time(); p, m = run.machine(cpu); assert m.call('echo', b'a') == (0, b'a')
    start.append((time.time() - t) * 1000); p.kill(); p.wait()
print(cpu, 'start to first answer ms: median %.0f min %.0f max %.0f' % (statistics.median(start), min(start), max(start)))
q, h = run.process()
p, m = run.machine(cpu)
for name, data in (('png', png), ('jpeg', jpg)):
    t = time.time(); a = m.call('thumbnail', SIDE + data); vm = time.time() - t
    t = time.time(); b = h.call('thumbnail', SIDE + data); pr = time.time() - t
    print(cpu, name, 'status', a[0], b[0], 'bytes', len(a[1]), 'same as process:', a == b, 'vm %.2fs process %.2fs' % (vm, pr))
    if a[0]: print(a[1][:200])
    open('/tmp/out-%s-%s.jpg' % (cpu, name), 'wb').write(a[1])
print(cpu, 'broken file:', m.call('thumbnail', SIDE + jpg[:5000]) [0:1], m.call('thumbnail', SIDE + png[:3000])[1][:80])
print(cpu, 'still answers:', m.call('echo', b'yes'))
used = m.call('about')[1]
for i in range(2000): m.call('about')
print(cpu, 'heap before and after 2000 calls:', used[60:120], m.call('about')[1][60:120])
c = stat(p.pid); time.sleep(3); print(cpu, 'idle cpu %.1f%%' % ((stat(p.pid) - c) / 3 * 100), 'QEMU RSS MB', rss(p.pid), 'process RSS MB', rss(q.pid))
p.kill(); print(p.log())
for name in ('nil', 'code', 'overflow', 'hang'):
    p, m = run.machine(cpu); t = time.time()
    try: print(cpu, name, 'ANSWERED', m.call(name, timeout=3))
    except Exception as e: print(cpu, name, type(e).__name__, '%.0fms' % ((time.time() - t) * 1000), p.log().strip()[-110:])
    if name == 'hang': p.kill()
    p.wait(5)
q.kill()
