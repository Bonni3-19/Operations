"""EGI MFG desktop app: finds the EGI MFG server and opens the board in its own window.

    EGI-MFG.exe                          desk board (Priority Queue)
    EGI-MFG.exe --page tv|calendar|guide
    EGI-MFG.exe --page tv --kiosk        full screen, for a shop TV PC

Used by the setup wizard (EGI-MFG-Setup.exe):
    --discover --out FILE      list servers on the network   (lines: name|address|http_port|version)
    --probe ADDR --out FILE    check one address             (OK|name|address|version  or  ERR|message)
    --configure ADDR           trust the server's certificate and remember it   (needs admin)
    --unconfigure              remove the certificate again                      (needs admin)

The server's address can change (DHCP, moved to another PC): each launch tries the
network name first, then the last address that worked, then a broadcast search.
"""
import argparse
import concurrent.futures as cf
import ctypes
import hashlib
import json
import os
import shutil
import socket
import ssl
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

from netname import DISCOVERY_ASK, DISCOVERY_PORT, local_ipv4s

APP = "EGI MFG"
CONF_DIR = Path(os.environ.get("ProgramData", r"C:\ProgramData")) / "EGI-MFG Client"
CONF, CA = CONF_DIR / "client.json", CONF_DIR / "ca.crt"
LAST = Path(os.environ.get("LOCALAPPDATA", str(Path.home()))) / "EGI-MFG" / "last.json"
PAGES = {"board": "/", "tv": "/tv", "calendar": "/calendar", "guide": "/guide"}
NO_WINDOW = 0x08000000


# ------------------------------------------------------------------ helpers
def message(text, title=APP, icon=0x40, buttons=0):
    """Windows message box; returns the button id (1 OK, 2 Cancel, 4 Retry, 6 Yes, 7 No)."""
    return ctypes.windll.user32.MessageBoxW(None, text, title, icon | buttons | 0x10000)


def read_json(path):
    try:
        return json.loads(Path(path).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}


def write_json(path, data):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, indent=1), encoding="utf-8")


def split_addr(addr, default_port):
    addr = addr.strip().removeprefix("http://").removeprefix("https://").strip("/")
    host, _, port = addr.partition(":")
    return host, int(port) if port.isdigit() else default_port


def url(host, port, secure):
    return f"{'https' if secure else 'http'}://{host}{'' if port == (443 if secure else 80) else f':{port}'}"


def get_json(u, ctx=None, timeout=3.0):
    with urllib.request.urlopen(u, timeout=timeout, context=ctx) as r:
        return json.loads(r.read())


def hello_http(addr, port=80):
    host, port = split_addr(addr, port)
    d = get_json(url(host, port, False) + "/api/hello", timeout=4)
    if d.get("app") != APP:
        raise ValueError("not an EGI MFG server")
    return host, port, d


def ca_thumbprint(pem):
    der = ssl.PEM_cert_to_DER_cert(pem)
    return hashlib.sha1(der).hexdigest().upper()


# ------------------------------------------------------------------ discovery
def discover(wait=2.0):
    """Ask every EGI MFG server on the local networks to answer."""
    found, socks = {}, []
    for ip in local_ipv4s() or ["0.0.0.0"]:
        try:
            s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
            s.bind((ip, 0))
            s.setblocking(False)
            s.sendto(DISCOVERY_ASK, ("255.255.255.255", DISCOVERY_PORT))
            socks.append(s)
        except OSError:
            pass
    end = time.time() + wait
    while time.time() < end:
        for s in socks:
            try:
                data, peer = s.recvfrom(4000)
                d = json.loads(data)
                if d.get("app") == APP:
                    d["ip"] = d.get("ip") or peer[0]
                    found.setdefault(d["id"], d)
            except (BlockingIOError, OSError, ValueError):
                pass
        time.sleep(0.05)
    for s in socks:
        s.close()
    return list(found.values())


def cmd_discover(out):
    servers = {d["id"]: d for d in discover()}
    for name in ("egi-mfg", "egi-mfg.local"):            # also try the default name directly
        try:
            host, port, d = hello_http(name)
            servers.setdefault(d["id"], dict(d, ip=socket.gethostbyname(host)))
        except Exception:
            pass
    lines = []
    for d in servers.values():
        addr = d["ip"] if d["http_port"] == 80 else f"{d['ip']}:{d['http_port']}"
        lines.append(f"{d['name']}|{addr}|{d['http_port']}|{d.get('version', '')}")
    Path(out).write_text("\n".join(lines), encoding="utf-8")


def cmd_probe(addr, out):
    try:
        host, port, d = hello_http(addr)
        ip = socket.gethostbyname(host)
        text = f"OK|{d['name']}|{ip if port == 80 else f'{ip}:{port}'}|{d.get('version', '')}"
    except Exception as e:
        text = f"ERR|Can't reach an EGI MFG server at {addr} ({e})"
    Path(out).write_text(text, encoding="utf-8")


# ------------------------------------------------------------------ configure (admin)
def certutil(*args):
    return subprocess.run(["certutil", *args], capture_output=True, text=True, creationflags=NO_WINDOW)


def cmd_configure(addr):
    host, port, d = hello_http(addr)
    old = read_json(CONF)
    CONF_DIR.mkdir(parents=True, exist_ok=True)
    thumb = None
    if d.get("ca"):
        thumb = ca_thumbprint(d["ca"])
        if old.get("ca_thumb") and old["ca_thumb"] != thumb:
            certutil("-delstore", "Root", old["ca_thumb"])        # server was replaced: drop its old CA
        CA.write_text(d["ca"], encoding="utf-8")
        r = certutil("-addstore", "-f", "Root", str(CA))
        if r.returncode != 0:
            raise RuntimeError("Couldn't add the certificate: " + (r.stdout or r.stderr).strip()[-300:])
    try:
        ip = socket.gethostbyname(host)
    except OSError:
        ip = host
    write_json(CONF, dict(id=d["id"], name=d["name"], http_port=d["http_port"], https_port=d.get("https_port"),
                          ca_thumb=thumb, address=ip))
    write_json(LAST, dict(host=ip))


def cmd_unconfigure():
    c = read_json(CONF)
    if c.get("ca_thumb"):
        certutil("-delstore", "Root", c["ca_thumb"])
    shutil.rmtree(CONF_DIR, ignore_errors=True)


def elevate(args):
    """Run this program again as administrator (UAC prompt) and wait for it."""
    frozen = getattr(sys, "frozen", False)
    params = " ".join(f'"{a}"' for a in ([] if frozen else [os.path.abspath(__file__)]) + args)
    exe = sys.executable

    class SEI(ctypes.Structure):
        _fields_ = [("cbSize", ctypes.c_ulong), ("fMask", ctypes.c_ulong), ("hwnd", ctypes.c_void_p),
                    ("lpVerb", ctypes.c_wchar_p), ("lpFile", ctypes.c_wchar_p), ("lpParameters", ctypes.c_wchar_p),
                    ("lpDirectory", ctypes.c_wchar_p), ("nShow", ctypes.c_int), ("hInstApp", ctypes.c_void_p),
                    ("lpIDList", ctypes.c_void_p), ("lpClass", ctypes.c_wchar_p), ("hkeyClass", ctypes.c_void_p),
                    ("dwHotKey", ctypes.c_ulong), ("hIcon", ctypes.c_void_p), ("hProcess", ctypes.c_void_p)]
    sei = SEI(cbSize=ctypes.sizeof(SEI), fMask=0x40, lpVerb="runas", lpFile=exe, lpParameters=params, nShow=0)
    if not ctypes.windll.shell32.ShellExecuteExW(ctypes.byref(sei)):
        return False
    ctypes.windll.kernel32.WaitForSingleObject(sei.hProcess, 60000)
    code = ctypes.c_ulong()
    ctypes.windll.kernel32.GetExitCodeProcess(sei.hProcess, ctypes.byref(code))
    return code.value == 0


# ------------------------------------------------------------------ launch
def find_server(conf):
    """Base URL of the configured server, trying name, last address, then a broadcast search."""
    secure = bool(conf.get("https_port")) and CA.exists()
    port = conf["https_port"] if secure else conf["http_port"]
    ctx = ssl.create_default_context(cafile=str(CA)) if secure else None
    last = read_json(LAST).get("host")
    hosts = [h for h in dict.fromkeys([conf["name"], conf["name"] + ".local", last, conf.get("address")]) if h]

    def check(host):
        d = get_json(url(host, port, secure) + "/api/hello", ctx, timeout=3)
        if d.get("id") != conf["id"]:
            raise ValueError("different server")
        return host

    ex = cf.ThreadPoolExecutor(len(hosts))
    try:
        for fut in cf.as_completed([ex.submit(check, h) for h in hosts]):   # fastest answer wins;
            try:                                                            # the certificate covers them all
                h = fut.result()
                return url(h, port, secure), h
            except Exception:
                continue
    finally:
        ex.shutdown(wait=False, cancel_futures=True)
    for d in discover():
        if d["id"] == conf["id"] and d.get("ip"):
            try:
                check(d["ip"])
                return url(d["ip"], port, secure), d["ip"]
            except Exception:
                pass
    return None, None


def browser():
    for base in (os.environ.get("ProgramFiles(x86)"), os.environ.get("ProgramFiles"), os.environ.get("LOCALAPPDATA")):
        for rel in (r"Microsoft\Edge\Application\msedge.exe", r"Google\Chrome\Application\chrome.exe"):
            if base and Path(base, rel).exists():
                return str(Path(base, rel))
    return None


def open_app(target, kiosk):
    exe = browser()
    if not exe:
        os.startfile(target)
        return
    args = [exe, f"--app={target}", "--no-first-run"]
    if kiosk:
        args.append("--start-fullscreen")
    subprocess.Popen(args, creationflags=NO_WINDOW)


def cmd_launch(page, kiosk):
    conf = read_json(CONF)
    if not conf.get("id"):
        message("EGI MFG isn't connected to a server yet.\n\nRun EGI MFG Setup again, or ask IT.", icon=0x30)
        return 1
    while True:
        base, host = find_server(conf)
        if base:
            write_json(LAST, dict(host=host))
            path = PAGES.get(page, "/")
            open_app(base + path + ("?kiosk=1" if kiosk else ""), kiosk)
            return 0
        if kiosk:                                      # shop TV: keep trying quietly (server may be booting)
            time.sleep(20)
            continue
        found = [d for d in discover() if d.get("ip")]
        if found:                                      # a server answered, but not the one we know (replaced?)
            d = found[0]
            if message(f"The EGI MFG server you were connected to wasn't found, but '{d['name']}' at {d['ip']} answered.\n\n"
                       "Connect this PC to it now? (Windows will ask for administrator approval.)",
                       icon=0x20, buttons=4) == 6:
                addr = d["ip"] if d["http_port"] == 80 else f"{d['ip']}:{d['http_port']}"
                if elevate(["--configure", addr]):
                    conf = read_json(CONF)
                    continue
            return 1
        if message(f"Can't reach the EGI MFG server ({conf['name']}).\n\n"
                   "Check that this PC is on the shop network and the server PC is switched on.",
                   icon=0x30, buttons=5) != 4:        # Retry / Cancel
            return 1


def main():
    ap = argparse.ArgumentParser(prog="EGI-MFG")
    ap.add_argument("--page", default="board", choices=sorted(PAGES))
    ap.add_argument("--kiosk", action="store_true")
    ap.add_argument("--discover", action="store_true")
    ap.add_argument("--probe")
    ap.add_argument("--configure")
    ap.add_argument("--unconfigure", action="store_true")
    ap.add_argument("--out")
    a = ap.parse_args()
    try:
        if a.discover:
            return cmd_discover(a.out)
        if a.probe:
            return cmd_probe(a.probe, a.out)
        if a.configure:
            cmd_configure(a.configure)
            return 0
        if a.unconfigure:
            cmd_unconfigure()
            return 0
        return cmd_launch(a.page, a.kiosk)
    except Exception as e:
        if a.out:
            Path(a.out).write_text(f"ERR|{e}", encoding="utf-8")
        else:
            message(f"EGI MFG: {e}", icon=0x10)
        return 1


if __name__ == "__main__":
    sys.exit(main() or 0)
