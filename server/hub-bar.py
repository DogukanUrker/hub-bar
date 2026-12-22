#!/usr/bin/env python3
"""Hub Bar server: tells the Mac app how this Linux machine is doing.

    python3 hub-bar.py              try it, ctrl-c stops it
    python3 hub-bar.py --install    run it in the background and at every boot (systemd user unit)

Read only, no packages, Python 3.8 or newer. It serves http://<this machine>:1131/status.json.

There is no password. By default it listens on localhost and, when Tailscale is running, on the
Tailscale address. `--host 0.0.0.0` opens it to the whole network: do that only at home, never on
a machine that is reachable from the internet.
"""
import argparse, collections, glob, json, os, re, shutil, socket, subprocess, sys, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = 1131
POINTS, SPAN = 120, 1200          # every graph: 120 points over the last 20 minutes
FAST, SLOW = 2, 10                # seconds between samples: while the app asks, and otherwise
FILESYSTEMS = {'ext2', 'ext3', 'ext4', 'xfs', 'btrfs', 'f2fs', 'bcachefs', 'ntfs3', 'fuseblk', 'exfat', 'vfat'}
CGROUPS = ('/sys/fs/cgroup/system.slice/docker-{}.scope', '/sys/fs/cgroup/docker/{}')
# Names a browser can only reach on a private network. Anything else is refused, so a website
# that points its own domain at this machine (dns rebinding) can't read the page.
PRIVATE = re.compile(r'^([^.:]+|.+\.(ts\.net|local|lan|home|internal|home\.arpa)|\d+(\.\d+){3}|\[[0-9a-f:.]+\])(:\d+)?$', re.I)


def read(path):
    try:
        with open(path, errors='replace') as f: return f.read()
    except OSError: return ''


def run(*command):
    """Output of a command, or None when it is missing, fails or hangs."""
    try: done = subprocess.run(command, capture_output=True, text=True, timeout=5)
    except (OSError, subprocess.SubprocessError): return None
    return done.stdout if done.returncode == 0 else None


def number(text):
    try: return float(text)
    except (TypeError, ValueError): return None


def scaled(path, factor):
    value = number(read(path).strip())
    return None if value is None else value * factor


# ── what the machine says ───────────────────────────────────────────

def cpu_times():
    out = {}
    for line in read('/proc/stat').splitlines():
        if not line.startswith('cpu'): break
        name, *ticks = line.split(); ticks = [int(x) for x in ticks[:8]]
        out[name] = (sum(ticks), ticks[3] + ticks[4])
    return out


def cpu_temp():
    for want in ('k10temp', 'coretemp', 'zenpower', 'cpu_thermal'):
        for folder in glob.glob('/sys/class/hwmon/hwmon*'):
            if read(folder + '/name').strip() == want:
                temp = scaled(folder + '/temp1_input', 1e-3)
                if temp is not None: return temp
    return None


def memory():
    m = {l.split(':')[0]: int(l.split()[1]) * 1024 for l in read('/proc/meminfo').splitlines() if ':' in l}
    return {'used': m['MemTotal'] - m['MemAvailable'], 'total': m['MemTotal'],
            'swapUsed': m.get('SwapTotal', 0) - m.get('SwapFree', 0), 'swapTotal': m.get('SwapTotal', 0)}


def mounts(chosen):
    """[(name, path, device)]: the disks from --disk, or every real file system once."""
    table = {}
    for line in read('/proc/mounts').splitlines():
        device, path, kind = line.split()[:3]
        table[re.sub(r'\\([0-7]{3})', lambda m: chr(int(m.group(1), 8)), path)] = (device, kind)
    if chosen: return [(name, path, table.get(path, ('', ''))[0]) for path, name in chosen]
    out, seen = [], set()
    for path, (device, kind) in sorted(table.items(), key=lambda x: (len(x[0]), x[0])):
        real = kind in FILESYSTEMS and device.startswith('/dev/') and not re.match(r'/(boot|efi|snap|var/lib/docker)(/|$)', path)
        if path != '/' and (not real or device in seen): continue
        seen.add(device); out.append(('System' if path == '/' else os.path.basename(path), path, device))
    return out


def disks(chosen):
    stats = {l.split()[2]: l.split() for l in read('/proc/diskstats').splitlines()}
    out = []
    for name, path, device in mounts(chosen):
        try: s = os.statvfs(path)
        except OSError: continue
        used, free = (s.f_blocks - s.f_bfree) * s.f_frsize, s.f_bavail * s.f_frsize
        if used + free == 0: continue
        io = stats.get(os.path.basename(os.path.realpath(device))) if device else None
        out.append({'name': name, 'used': used, 'free': free, 'percent': used * 100 / (used + free),
                    '_bytes': (int(io[5]) * 512, int(io[9]) * 512) if io else (0, 0)})
    names = collections.Counter(d['name'] for d in out)
    seen = collections.Counter()
    for d in out:                 # the app needs every name once
        if names[d['name']] > 1: seen[d['name']] += 1; d['name'] += f" {seen[d['name']]}"
    return out


def network():
    """Bytes received and sent: (real network cards, tailscale or None)."""
    table = {}
    for line in read('/proc/net/dev').splitlines():
        if ':' in line:
            name, f = line.split(':', 1); f = f.split(); table[name.strip()] = (int(f[0]), int(f[8]))
    cards = [n for n in table if os.path.exists(f'/sys/class/net/{n}/device')]
    if not cards: cards = [n for n in table if n.startswith(('eth', 'en'))]     # inside a container
    return tuple(sum(table[n][i] for n in cards) for i in (0, 1)), table.get('tailscale0')


def containers():
    """[{id, name, ok}], or None without Docker (or without the right to use it)."""
    out = run('docker', 'ps', '--no-trunc', '--format', '{{.ID}}\t{{.Names}}\t{{.Status}}')
    if out is None: return None
    rows = [l.split('\t') for l in out.splitlines()]
    return [{'id': i, 'name': n, 'state': 'restarting' if s.startswith('Restarting') else 'unhealthy' if '(unhealthy)' in s else 'ok'}
            for i, n, s in rows]


def failed_units():
    out = []
    for scope in ('--system', '--user'):
        text = run('systemctl', scope, 'list-units', '--state=failed', '--plain', '--no-legend', '--no-pager')
        out += [l.split()[0] for l in (text or '').splitlines() if l.strip()]
    return out


def nvidia():
    text = run('nvidia-smi', '--query-gpu=name,utilization.gpu,temperature.gpu,power.draw,power.limit,fan.speed,memory.used,memory.total',
               '--format=csv,noheader,nounits')
    if not text or not text.strip(): return None
    f = [x.strip() for x in text.splitlines()[0].split(',')]
    percent, temp, watts, limit, fan, used, total = map(number, f[1:8])
    return {'name': f[0], 'percent': percent or 0, 'temp': temp, 'watts': watts, 'wattLimit': limit, 'fan': fan,
            'used': (used or 0) * 2 ** 20, 'total': (total or 0) * 2 ** 20}


def amd(root='/sys/class/drm'):
    for card in sorted(glob.glob(root + '/card*/device')):
        percent = number(read(card + '/gpu_busy_percent').strip())
        total = number(read(card + '/mem_info_vram_total').strip())
        if percent is None or not total: continue
        sensors = (glob.glob(card + '/hwmon/hwmon*') or [''])[0]
        watts = scaled(sensors + '/power1_average', 1e-6)
        return {'name': 'AMD GPU', 'percent': percent, 'temp': scaled(sensors + '/temp1_input', 1e-3),
                'watts': scaled(sensors + '/power1_input', 1e-6) if watts is None else watts,
                'wattLimit': scaled(sensors + '/power1_cap', 1e-6), 'fan': scaled(sensors + '/pwm1', 100 / 255),
                'used': number(read(card + '/mem_info_vram_used').strip()) or 0, 'total': total}
    return None


def gpu_user(docker):
    """The process (or container) with the most NVIDIA memory, and the model file it was started with."""
    text = run('nvidia-smi', '--query-compute-apps=pid,used_memory,process_name', '--format=csv,noheader,nounits')
    rows = [[x.strip() for x in l.split(',', 2)] for l in (text or '').splitlines()]
    rows = [r for r in rows if len(r) == 3 and r[0].isdigit()]
    if not rows: return None, None
    pid, _, process = max(rows, key=lambda r: number(r[1]) or 0)
    args = read(f'/proc/{pid}/cmdline').split('\0'); model = None
    for flag, value in zip(args, args[1:]):
        if flag in ('-m', '--model'): model = re.sub(r'(-\d{5}-of-\d{5})?\.gguf$', '', os.path.basename(value.rstrip('/')))
    inside = re.search(r'[0-9a-f]{64}', read(f'/proc/{pid}/cgroup'))
    name = next((c['name'] for c in docker or [] if inside and c['id'] == inside.group()), None)
    return name or os.path.basename(process), model


# ── samples ─────────────────────────────────────────────────────────

class Sampler:
    def __init__(self, name, chosen):
        self.name, self.chosen = name, chosen
        self.before, self.count = None, 0
        self.docker, self.failed, self.user = None, [], (None, None)
        self.rows = collections.deque(maxlen=SPAN // FAST + 10)

    def sample(self):
        now = time.time()
        if self.count % 5 == 0: self.docker = containers()
        if self.count % 15 == 0: self.failed = failed_units()
        gpu = nvidia() or amd()
        if gpu:
            if self.count % 3 == 0: self.user = gpu_user(self.docker)
            gpu['holder'], gpu['model'] = self.user
        self.count += 1

        cpu, drives, (lan, vpn) = cpu_times(), disks(self.chosen), network()
        boxes = None if self.docker is None else [self.container(c) for c in self.docker]
        raw = {'at': time.monotonic(), 'cpu': cpu, 'lan': lan, 'vpn': vpn,
               'disks': {d['name']: d.pop('_bytes') for d in drives},
               'boxes': {c['name']: c.pop('_used') for c in boxes or []}}
        old = self.before or raw; self.before = raw
        seconds = max(raw['at'] - old['at'], 1e-6)

        def busy(core):
            total, idle = (a - b for a, b in zip(cpu[core], old['cpu'].get(core, cpu[core])))
            return min(max((total - idle) * 100 / total, 0), 100) if total > 0 else 0

        def rates(new, last):
            return [max(a - b, 0) / seconds for a, b in zip(new, last or new)]

        for d in drives: d['read'], d['write'] = rates(raw['disks'][d['name']], old['disks'].get(d['name']))
        for c in boxes or []: c['cpu'] = rates([raw['boxes'][c['name']]], [old['boxes'].get(c['name'], raw['boxes'][c['name']])])[0] / 1e4
        net = dict(zip(('down', 'up'), rates(lan, old['lan'])))
        if vpn: net.update(zip(('vpnDown', 'vpnUp'), rates(vpn, old['vpn'])))
        ram, cores = memory(), sorted((k for k in cpu if k != 'cpu'), key=lambda k: int(k[3:]))

        if old is not raw:
            self.rows.append((now, {'cpu': busy('cpu'), 'gpu': gpu and gpu['percent'],
                                    'vram': gpu['used'] * 100 / gpu['total'] if gpu and gpu['total'] else None,
                                    'ram': ram['used'] * 100 / ram['total'],
                                    'io': sum(d['read'] + d['write'] for d in drives), 'net': net['down'] + net['up']}))
        return {
            'name': self.name, 'time': now, 'uptime': float(read('/proc/uptime').split()[0]),
            'cpu': {'percent': busy('cpu'), 'temp': cpu_temp(), 'load': os.getloadavg()[0], 'cores': [busy(c) for c in cores]},
            'gpu': gpu, 'memory': ram, 'disks': drives, 'network': net,
            'containers': boxes and sorted(boxes, key=lambda c: (c['ok'], -c['memory'])),
            'problems': self.problems(drives), 'history': self.history(now),
        }

    @staticmethod
    def container(c):
        folder = next((p for p in (g.format(c['id']) for g in CGROUPS) if os.path.exists(p)), '')
        used = re.search(r'usage_usec (\d+)', read(folder + '/cpu.stat')) if folder else None
        return {'name': c['name'], 'ok': c['state'] == 'ok', 'memory': number(read(folder + '/memory.current').strip()) or 0 if folder else 0,
                '_used': int(used.group(1)) if used else 0}

    def problems(self, drives):
        out = [f"{c['name']} is {c['state']}" for c in self.docker or [] if c['state'] != 'ok']
        out += [f'{unit} has failed' for unit in self.failed]
        return out + [f"{d['name']} disk is almost full" for d in drives if d['percent'] >= 95]

    def history(self, now):
        """Averages for each point, oldest first, None where there is no data."""
        out = {}
        for key in ('cpu', 'gpu', 'vram', 'ram', 'io', 'net'):
            points = [[] for _ in range(POINTS)]
            for at, row in self.rows:
                i = POINTS - 1 - int((now - at) * POINTS / SPAN)
                if 0 <= i < POINTS and row[key] is not None: points[i].append(row[key])
            out[key] = [round(sum(p) / len(p), 1) if p else None for p in points]
        return out


class Shared:
    lock = threading.Condition()
    body, at, asked = None, 0.0, 0.0


def sample_forever(sampler):
    while True:
        try:
            body = json.dumps(sampler.sample(), separators=(',', ':')).encode()
            with Shared.lock: Shared.body, Shared.at = body, time.time(); Shared.lock.notify_all()
        except Exception as error: print('sample failed:', repr(error), file=sys.stderr, flush=True)
        start = time.time()
        with Shared.lock:         # when the app comes back, the next sample does not wait 10 seconds
            Shared.lock.wait_for(lambda: time.time() - start >= FAST and Shared.asked > time.time() - 15, timeout=FAST)
            if Shared.asked < time.time() - 15: Shared.lock.wait_for(lambda: Shared.asked > start, timeout=SLOW - FAST)


class Handler(BaseHTTPRequestHandler):
    timeout = 10
    allowed = ()

    def do_GET(self):
        host = self.headers.get('Host', '')
        if not PRIVATE.match(host) and host.split(':')[0].lower() not in self.allowed:
            return self.send_error(403, 'Unknown host name', 'Start the server with --allow-host and this name.')
        if self.path.split('?')[0] != '/status.json': return self.send_error(404)
        with Shared.lock:
            Shared.asked = time.time(); Shared.lock.notify_all()
            Shared.lock.wait_for(lambda: time.time() - Shared.at < 5, timeout=4)
            body = Shared.body if time.time() - Shared.at < 30 else None
        if body is None: return self.send_error(503)
        self.send_response(200)
        self.send_header('Content-Type', 'application/json; charset=utf-8')
        self.send_header('Cache-Control', 'no-store')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args): pass


class Server(ThreadingHTTPServer):
    daemon_threads = True


# ── start ───────────────────────────────────────────────────────────

def install(arguments):
    """Writes a systemd user unit that starts this file with the same options."""
    folder = os.path.expanduser('~/.config/systemd/user'); os.makedirs(folder, exist_ok=True)
    quoted = ' '.join('"' + a.replace('\\', '\\\\').replace('"', '\\"').replace('%', '%%').replace('$', '$$') + '"'
                      for a in [sys.executable, os.path.abspath(__file__), *arguments])
    with open(folder + '/hub-bar.service', 'w') as f:
        f.write(f'[Unit]\nDescription=Hub Bar server\n\n[Service]\nExecStart={quoted}\nRestart=always\nRestartSec=10\n\n'
                '[Install]\nWantedBy=default.target\n')
    for command in (['daemon-reload'], ['enable', 'hub-bar'], ['restart', 'hub-bar']):
        subprocess.run(['systemctl', '--user', *command], check=True)
    print('Installed. Logs: journalctl --user -u hub-bar')
    if (run('loginctl', 'show-user', str(os.getuid()), '--property=Linger') or '').strip() != 'Linger=yes':
        print('To keep it running while you are logged out: sudo loginctl enable-linger ' + (os.environ.get('USER') or str(os.getuid())))


def disk(text):
    path, _, name = text.partition('=')
    path = path.rstrip('/') or '/'
    return path, name or os.path.basename(path) or 'System'


def main():
    p = argparse.ArgumentParser(description='Tells the Hub Bar app on your Mac how this machine is doing.')
    p.add_argument('--host', action='append', metavar='ADDRESS', help='address to listen on, can be repeated (default: localhost and Tailscale)')
    p.add_argument('--port', type=int, default=PORT)
    p.add_argument('--name', default=socket.gethostname().split('.')[0], help='name in the app (default: the host name)')
    p.add_argument('--disk', action='append', type=disk, metavar='PATH[=NAME]', help='show only these disks, can be repeated')
    p.add_argument('--allow-host', action='append', default=[], metavar='NAME', help='a public domain name you use for this machine')
    p.add_argument('--install', action='store_true', help='run in the background and at every boot')
    args = p.parse_args()
    if not sys.platform.startswith('linux'): sys.exit('This part runs on the Linux server. The Mac app is in app/.')
    tailscale = (run('tailscale', 'ip', '-4') or '').split()[:1]
    if not args.host and not tailscale:
        if shutil.which('tailscale'): sys.exit('Tailscale is not connected yet.')      # early at boot: systemd tries again
        if args.install: sys.exit('No Tailscale found, so your Mac could not reach this. Add --host 0.0.0.0 to open it to your network.')
    if args.install: return install([a for a in sys.argv[1:] if a != '--install'])

    Handler.allowed = tuple(name.lower() for name in args.allow_host)
    hosts = args.host or ['127.0.0.1', *tailscale]
    servers = [Server((host, args.port), Handler) for host in hosts]
    for host in hosts: print(f'http://{host}:{args.port}/status.json', flush=True)
    if not args.host and not tailscale:
        print('Only this machine can read it. No Tailscale found: use --host 0.0.0.0 to open it to your network.', flush=True)
    threading.Thread(target=sample_forever, args=(Sampler(args.name, args.disk),), daemon=True).start()
    for server in servers: threading.Thread(target=server.serve_forever, daemon=True).start()
    try: threading.Event().wait()
    except KeyboardInterrupt: pass


if __name__ == '__main__': main()
