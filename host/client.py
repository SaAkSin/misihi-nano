"""Calls a module over its Unix socket. Only for tests; the real one is Pascal."""
import socket, struct, time

class Module:
    def __init__(self, path=None, sock=None, wait=20):
        end = time.time() + wait
        if sock is None:
            while True:
                try:
                    sock = socket.socket(socket.AF_UNIX); sock.connect(path); break
                except OSError:
                    sock.close()
                    if time.time() > end: raise
                    time.sleep(0.002)
        self.sock = sock

    def read(self, n):
        parts = []
        while n:
            b = self.sock.recv(min(n, 1 << 20))
            if not b: raise EOFError('the module is gone')
            parts.append(b); n -= len(b)
        return b''.join(parts)

    def call(self, name, data=b'', timeout=60):
        self.sock.settimeout(timeout)
        name = name.encode()
        self.sock.sendall(struct.pack('<IB', 1 + len(name) + len(data), len(name)) + name + data)
        size, = struct.unpack('<I', self.read(4))
        body = self.read(size)
        return body[0], body[1:]
