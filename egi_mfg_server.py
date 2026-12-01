"""EGI-MFG-Server.exe: the packaged EGI MFG server.

    EGI-MFG-Server.exe                 Start menu "EGI MFG": open the dashboard (starts the server if needed)
    EGI-MFG-Server.exe --admin         Start menu "EGI MFG Server Admin"
    EGI-MFG-Server.exe --watchdog      what the "EGI MFG Server" boot task runs: keeps --serve running
    EGI-MFG-Server.exe --serve         the web server itself (queue/server.py)
    EGI-MFG-Server.exe --init ...      used by the installer: settings, data import, certificates

Data (state, calendar, settings, AIMS connection, certificates, log): %ProgramData%\\EGI-MFG
"""
import argparse
import ctypes
import json
import os
import shutil
import subprocess
import sys
import time
import urllib.request
from datetime import datetime
from pathlib import Path

APP = "EGI MFG Server"
TASK = "EGI MFG Server"
DATA = Path(os.environ.get("EGI_MFG_DATA") or Path(os.environ.get("ProgramData", r"C:\ProgramData")) / "EGI-MFG")
LOG = DATA / "server.log"
NO_WINDOW = 0x08000000
IMPORT_FILES = ("state.json", "events.json", "services_state.json", "settings.json", "database.json")


def message(text, icon=0x40, buttons=0):
    return ctypes.windll.user32.MessageBoxW(None, text, APP, icon | buttons | 0x10000)


def settings():
    try:
        return json.loads((DATA / "settings.json").read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}


def self_cmd(*args):
    """Command line that runs this program again (frozen exe or python + script)."""
    if getattr(sys, "frozen", False):
        return [sys.executable, *args]
    return [sys.executable, os.path.abspath(__file__), *args]


# ------------------------------------------------------------------ server + watchdog
def run_serve():
    DATA.mkdir(parents=True, exist_ok=True)
    log = open(LOG, "a", encoding="utf-8", buffering=1)
    sys.stdout = sys.stderr = log
    sys.argv = ["server.py", "--host", "0.0.0.0", "--data", str(DATA)]
    import server                                  # queue/server.py, bundled
    server.main()


def run_watchdog():
    DATA.mkdir(parents=True, exist_ok=True)
    while True:
        if LOG.exists() and LOG.stat().st_size > 5_000_000:
            LOG.replace(LOG.with_suffix(".old.log"))
        with open(LOG, "a", encoding="utf-8") as f:
            f.write(f"{datetime.now().isoformat(timespec='seconds')}  starting server\n")
        code = subprocess.call(self_cmd("--serve"), creationflags=NO_WINDOW)
        with open(LOG, "a", encoding="utf-8") as f:
            f.write(f"{datetime.now().isoformat(timespec='seconds')}  server exited (code {code})"
                    f"{'' if code == 3 else ' - restarting in 5s'}\n")
        time.sleep(1 if code == 3 else 5)          # 3 = restart asked for on the Admin page


# ------------------------------------------------------------------ installer step
def run_init(a):
    DATA.mkdir(parents=True, exist_ok=True)
    if a.import_dir:
        import_data(Path(a.import_dir))
    s = settings()
    s.update(name=a.name.strip().lower(), http_port=a.http, https_port=a.https)
    s.setdefault("https", True)
    s.setdefault("redirect", False)
    (DATA / "settings.json").write_text(json.dumps(s, indent=1), encoding="utf-8")
    sys.path.insert(0, str(Path(__file__).parent))
    import certs
    certs.ensure_ca(DATA / "certs")                # the server makes its own server cert at start-up
    print("initialised", DATA)


def import_data(src):
    """Copy board data from an old install (C:\\EGI-Manboard\\queue) or a copied data folder."""
    if not src.is_dir():
        raise SystemExit(f"import folder not found: {src}")
    backup = DATA / f"backup-{datetime.now():%Y%m%d-%H%M%S}"
    candidates = {f: [src / f] for f in IMPORT_FILES}
    candidates["database.json"] += [src / "schema-doc" / "config" / "database.json",
                                    src.parent / "schema-doc" / "config" / "database.json"]
    for name, paths in candidates.items():
        found = next((p for p in paths if p.is_file()), None)
        if not found:
            continue
        if (DATA / name).exists():
            backup.mkdir(exist_ok=True)
            shutil.copy2(DATA / name, backup / name)
        shutil.copy2(found, DATA / name)
        print("imported", found)
    if (src / "certs" / "ca.key").is_file():       # same CA -> already-installed PCs keep trusting the server
        if (DATA / "certs").exists():
            backup.mkdir(exist_ok=True)
            shutil.copytree(DATA / "certs", backup / "certs", dirs_exist_ok=True)
        shutil.copytree(src / "certs", DATA / "certs", dirs_exist_ok=True)
        print("imported certificates")


# ------------------------------------------------------------------ Start menu launcher
def hello():
    """The running server's /api/hello, or None.  The data folder is admin-only, so when
    settings.json can't be read the usual HTTP ports are tried."""
    s = settings()
    for port in dict.fromkeys([s.get("http_port", 80), 80, 8080]):
        try:
            with urllib.request.urlopen(f"http://localhost:{port}/api/hello", timeout=2) as r:
                return dict(json.loads(r.read()), http_port=port)
        except Exception:
            continue
    return None


def local_url(h, path):
    if h.get("https_port"):
        port = h["https_port"]
        return f"https://localhost{'' if port == 443 else f':{port}'}{path}"
    port = h["http_port"]
    return f"http://localhost{'' if port == 80 else f':{port}'}{path}"


def start_task():
    """Start the boot task now; needs admin rights, so Windows asks (UAC)."""
    r = ctypes.windll.shell32.ShellExecuteW(None, "runas", "schtasks.exe", f'/Run /TN "{TASK}"', None, 0)
    return r > 32


def browser():
    for base in (os.environ.get("ProgramFiles(x86)"), os.environ.get("ProgramFiles"), os.environ.get("LOCALAPPDATA")):
        for rel in (r"Microsoft\Edge\Application\msedge.exe", r"Google\Chrome\Application\chrome.exe"):
            if base and Path(base, rel).exists():
                return str(Path(base, rel))
    return None


def run_launcher(path):
    h = hello()
    if not h:
        if message("The EGI MFG server isn't running.\n\nStart it now? (Windows will ask for administrator approval.)",
                   icon=0x30, buttons=4) != 6:
            return 1
        start_task()
        for _ in range(20):
            time.sleep(1)
            h = hello()
            if h:
                break
        else:
            message(f"The server didn't start. See the log:\n{LOG}", icon=0x10)
            return 1
    target = local_url(h, path)
    exe = browser()
    if exe:
        subprocess.Popen([exe, f"--app={target}", "--no-first-run"], creationflags=NO_WINDOW)
    else:
        os.startfile(target)
    return 0


def main():
    ap = argparse.ArgumentParser(prog="EGI-MFG-Server")
    ap.add_argument("--serve", action="store_true")
    ap.add_argument("--watchdog", action="store_true")
    ap.add_argument("--admin", action="store_true")
    ap.add_argument("--page", default="/")
    ap.add_argument("--init", action="store_true")
    ap.add_argument("--name", default="egi-mfg")
    ap.add_argument("--http", type=int, default=80)
    ap.add_argument("--https", type=int, default=443)
    ap.add_argument("--import-dir", default="")
    a = ap.parse_args()
    if a.serve:
        return run_serve()
    if a.watchdog:
        return run_watchdog()
    if a.init:
        try:
            return run_init(a)
        except (SystemExit, Exception) as e:      # the installer shows "see setup.log"
            DATA.mkdir(parents=True, exist_ok=True)
            with open(DATA / "setup.log", "a", encoding="utf-8") as f:
                f.write(f"{datetime.now().isoformat(timespec='seconds')}  --init failed: {e}\n")
            return 1
    return run_launcher("/admin" if a.admin else a.page)


if __name__ == "__main__":
    sys.exit(main() or 0)
