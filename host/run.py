"""Starts a module as a machine (QEMU) or as a process. Only for tests."""
import os, socket, subprocess, sys, tempfile, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from client import Module
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

def machine(cpu='x86_64', mem=128, extra=()):
    d = tempfile.mkdtemp(prefix='misihi')
    path = d + '/channel'
    args = {'x86_64': ['qemu-system-x86_64', '-M', 'microvm,pic=off,pit=off,rtc=off,acpi=off', '-cpu', 'max',
                       '-kernel', ROOT + '/build/x86_64/Picture'],
            'aarch64': ['qemu-system-aarch64', '-M', 'virt', '-cpu', 'max',
                        '-kernel', ROOT + '/build/aarch64/Picture.img']}[cpu]
    log = open(d + '/log', 'wb+')
    p = subprocess.Popen(args + ['-m', str(mem), '-nodefaults', '-display', 'none', '-no-reboot',
        '-global', 'virtio-mmio.force-legacy=false', '-serial', 'stdio',
        '-append', 'misihi.time=%d' % (time.time() * 1000),
        '-chardev', 'socket,id=c,path=%s,server=on,wait=off' % path,
        '-device', 'virtio-serial-device,max_ports=2', '-device', 'virtserialport,chardev=c,nr=1', *extra],
        stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT)
    p.log = lambda: (log.seek(0), log.read().decode(errors='replace'))[1]
    return p, Module(path)

def process():
    a, b = socket.socketpair()
    def give():
        os.dup2(b.fileno(), 3)
    p = subprocess.Popen([ROOT + '/build/x86_64/Picture'], preexec_fn=give, close_fds=False)
    b.close()
    return p, Module(sock=a)
