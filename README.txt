EGI MFG - transfer package
==========================

Server\
  EGI-MFG-Server-Setup.exe   Install this on the new server PC.
  Data-to-import\            Run order (state.json), calendar (events.json) and the AIMS
                             connection (database.json) from the old server.
                             database.json holds the AIMS password: keep this package private.
  Source\                    Server code: app\ (server.py, services_rentals.py, certs.py, netname.py, pages, images),
                             egi_mfg_server.py (exe entry point), server-setup.ps1, server.iss (wizard).

Client\
  EGI-MFG-Setup.exe          The desktop app for shop/office PCs. The server also offers it
                             at http://egi-mfg/setup, so you don't need to copy it around.
  Source\                    Client code: egi_mfg.py (launcher), client.iss (wizard).

Refresh-Data.cmd             Run on the OLD server right before moving: copies the newest
                             run order, calendar and AIMS connection into Server\Data-to-import.
build.ps1                    Rebuilds both installers from Source after a code change.
tools\make_icons.py          Rebuilds the app icons from app\logo-red.png (build.ps1 runs it).


Moving day
----------
1. On the old NUC: double-click Refresh-Data.cmd, then copy this whole folder to the new PC
   (USB drive or network share).
2. On the new PC: install "Microsoft ODBC Driver 18 for SQL Server" (x64) from Microsoft.
   Server setup offers the download link if it's missing.
3. Run Server\EGI-MFG-Server-Setup.exe:
     - Network page: keep egi-mfg, ports 80 and 443.
     - "Bring over existing data": Browse to Server\Data-to-import in this folder.
4. Setup opens EGI MFG Server Admin. Check that AIMS shows "Connected".
5. Stop the old server so two PCs don't answer to the same name. On the NUC, in an
   Administrator PowerShell:
     Disable-ScheduledTask -TaskName "EGI Priority Queue"; Stop-ScheduledTask -TaskName "EGI Priority Queue"
   then restart the NUC (or end its python process).
6. On each user PC: open http://egi-mfg/setup, download and run EGI-MFG-Setup.exe.
   If Windows SmartScreen appears: More info -> Run anyway (the installers aren't code-signed).

Notes
- The new server keeps its data in C:\ProgramData\EGI-MFG (admins only). Back that folder up.
  Keep its certs\ subfolder if the server ever moves again; installed PCs keep working.
- Rebuilding needs Python 3.13 (pip install pyodbc cryptography pyinstaller pillow)
  and Inno Setup 6 (winget install JRSoftware.InnoSetup).

Version 2.1 (Nov 2026)
- New Services & Rentals board at http://<server>/services (wrench button on the board).
  Reads open service orders (SO-ORDH/SO-ORDD) and rental contracts (RB-ORDH/RB-ORDD) from AIMS.
  Shop edits are saved in C:\ProgramData\EGI-MFG\services_state.json. AIMS is never written to.
- Same light/dark theme, text size and TV mode as the board. ?view=rent opens the Rentals tab;
  add &kiosk=1 for a TV.
