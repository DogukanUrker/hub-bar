#!/usr/bin/env python3
"""A made-up server, to work on the app or take screenshots without a real one.

    python3 tests/demo.py            serve it on http://127.0.0.1:1131
    python3 tests/demo.py --print    print one answer (the Swift test reads it)
"""
import json, math, random, sys, time
from http.server import BaseHTTPRequestHandler, HTTPServer

GB = 2 ** 30


def wave(seed, low, high, rough=0.12):
    """120 points that wander between low and high."""
    r = random.Random(seed); a, b = r.uniform(9, 16), r.uniform(28, 45); shift = r.uniform(0, 6); out = []
    for i in range(120):
        x = 0.5 + 0.28 * math.sin(i / a + shift) + 0.2 * math.sin(i / b + shift * 2) + r.uniform(-rough, rough)
        out.append(round(low + (high - low) * min(max(x, 0), 1), 1))
    return out


def status():
    now = time.time()
    h = {'cpu': wave(1, 8, 62), 'gpu': wave(2, 55, 99), 'vram': [38.0] * 34 + [82.5] * 86, 'ram': wave(4, 44, 53, 0.03),
         'io': wave(5, 0, 180e6, 0.3), 'net': wave(6, 1e6, 42e6, 0.2)}
    box = lambda name, mb, cpu: {'name': name, 'memory': mb * 2 ** 20, 'cpu': cpu, 'ok': True}
    return {
        'name': 'homelab', 'time': now, 'uptime': 41 * 86400,
        'cpu': {'percent': h['cpu'][-1], 'temp': 54, 'load': 2.6, 'cores': [31, 12, 44, 8, 27, 19, 35, 5]},
        'gpu': {'name': 'NVIDIA GeForce RTX 3060', 'percent': h['gpu'][-1], 'temp': 63, 'watts': 148, 'wattLimit': 170, 'fan': 44,
                'used': 0.825 * 12 * GB, 'total': 12 * GB, 'holder': 'llama-server', 'model': 'qwen4-35b'},
        'memory': {'used': h['ram'][-1] / 100 * 32 * GB, 'total': 32 * GB, 'swapUsed': 0.4 * GB, 'swapTotal': 8 * GB},
        'disks': [{'name': 'System', 'used': 212 * GB, 'free': 254 * GB, 'percent': 45.5, 'read': 3.1e6, 'write': 1.4e6},
                  {'name': 'Media', 'used': 3170 * GB, 'free': 480 * GB, 'percent': 86.8, 'read': 88e6, 'write': 0}],
        'network': {'down': 24.6e6, 'up': 3.2e6, 'vpnDown': 41e3, 'vpnUp': 160e3},
        'containers': [box('jellyfin', 1240, 14), box('immich', 910, 6), box('postgres', 322, 2), box('home-assistant', 296, 1),
                       box('adguard', 118, 0), box('caddy', 41, 0)],
        'problems': [], 'history': h,
    }


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        body = json.dumps(status()).encode()
        self.send_response(200); self.send_header('Content-Length', str(len(body))); self.end_headers(); self.wfile.write(body)

    def log_message(self, *args): pass


if __name__ == '__main__':
    if '--print' in sys.argv: print(json.dumps(status()))
    else: HTTPServer(('127.0.0.1', 1131), Handler).serve_forever()
