# Reverse-engineering HMRC Basic PAYE Tools `26.1.26134.173934` on macOS 27.3 (`arm64`)

This document records what broke inside HMRC's official Basic PAYE Tools macOS app (`26.1.26134.173934`, built 14 May 2026) when tested on macOS 27.3 (`26C62`, Apple Silicon `arm64`), and why a standalone native `arm64` launcher is the safest fix.

All live tests ran against an extracted copy of the official `.pkg` payload using isolated `HOME` directories (`/tmp/bpt-test-home` and `/tmp/bpt-test-rti-home`). Real `~/HMRC/` data was never touched.

## Bundle overview (`650 MB` total)

`Basic PAYE Tools.app` is split into an outer Qt/Chromium shell (`bptshell`) and an inner Python/Django server (`Helpers/rti.app`).

| Component | Path | Size | Architecture | Stack & signing |
| --- | --- | --- | --- | --- |
| Main executable (`bptshell`) | `Contents/MacOS/Basic PAYE Tools` | `896 KB` (`916,032 B`) | Thin `x86_64` (`minos 15.0`, `sdk 26.2`) | C++, Qt `6.5.3` (`0x60503`), `LC_RPATH=@executable_path/../Frameworks` |
| Qt frameworks (19 total) | `Contents/Frameworks/` | `487 MB` | Universal `x86_64 + arm64` | Qt `6.5.3`, incl. `QtWebEngineCore.framework` (`400 MB`: `194.4 MB` `x86_64`, `175.0 MB` `arm64`, `minos 11.0`, `sdk 13.1`, Chromium `108.0.5359.220`) and `QtWebEngineProcess.app` |
| Qt plugins | `Contents/PlugIns/` | `6.9 MB` | Universal `x86_64 + arm64` | `libqcocoa`, `libqmacstyle`, TLS backends, image/print plugins |
| Resources | `Contents/Resources/` | `104 KB` | Data | `hmrc_128x128.icns`, `qt.conf` |
| Backend server (`rti.app`) | `Contents/Helpers/rti.app` | `155 MB` | Thin `x86_64` | py2app `0.24`, Python `2.7.16` (compiled 6 Mar 2026), Django `1.6`, South `0.8.2`, SQLite `3.51.2`, OpenSSL `3.6.1`, `lxml 4.5.2`, ReportLab `3.5.0`, `pyPdf`, `Helpers/update.app` (`11 MB`) |

Outer bundle metadata and signing:

- Bundle ID: `uk.gov.hmrc.bptrti` (`CFBundleShortVersionString=26.1`, `CFBundleVersion=26.1.26134.173934`, `LSMinimumSystemVersion=""`).
- Signed by `Developer ID Application: VE3 Global Ltd (6DYLJ52V9Y)`, hardened runtime (`0x10000`), `codesign --verify --deep --strict` exits `0`.
- Runtime version: `26.2.0` (main binary), `13.1.0` (`QtWebEngineProcess`).
- Entitlements (main binary and `QtWebEngineProcess`): `com.apple.security.cs.allow-unsigned-executable-memory`, `com.apple.security.cs.allow-dyld-environment-variables`, `com.apple.security.cs.disable-library-validation`.
- Linked dylibs (`otool -L`): 13 `@rpath/Qt*.framework` (`6.5.3`, compat `6.0.0`), plus `AppKit`, `Metal`, `OpenGL`, `IOKit`, `DiskArbitration`, `ImageIO`, `ApplicationServices`, `libcups.2`, `libc++.1`, and `libSystem.B`.
- On launch, the Chromium `108` shell also logs `sandbox_extension_issue_file_to_process failed ... 1 (Operation not permitted)`.

Inner bundle metadata (`Helpers/rti.app`):

- Bundle ID: `uk.gov.hmrc.bptserver`, `TeamIdentifier=6DYLJ52V9Y`, hardened runtime (`0x10000`), `Runtime Version=10.10.0`.
- Every Mach-O under `Contents/MacOS/{rti,python}` and `Contents/Frameworks/*.dylib` is thin `x86_64`, and runs cleanly under Rosetta 2 on macOS 27.3 `arm64`.
- The web UI served by `rti.app` is plain server-rendered Django HTML with Closure-compiled jQuery UI `1.8.23` (`static/js/min.js`, `324 KB`) and CSS (`static/css/min.css`, `192 KB`). It has zero Qt, `window.external`, or WebChannel JavaScript dependencies.

## How `bptshell` launches `rti.app`

From `ShellAppController` disassembly, `bptshell` uses `QSharedMemory` (`hmrc-bpt-<hash(HOME)>`) and `QLocalServer` for single-instance locking, reads `${HOME}/HMRC/payetools-rti/bptshell-settings.ini`, and writes logs to `${HOME}/HMRC/payetools-rti/logs/rti-shell.log`. It then invokes `Helpers/rti.app/Contents/MacOS/rti` with working directory `Contents/` and `PYTHONUNBUFFERED=1`:

1. `rti startdb` (migrations, integrity check, startup backup)
2. `rti updatecheck` (polls `https://www.gov.uk/government/uploads/uploaded/hmrc/realtimepayetools-update-v26.xml`; spawns `update.app/Contents/MacOS/osx-x86_64`)
3. `rti runserver 46729` (intended to use the configured port, with `BPT_LANGUAGE=en|cy` and `BPT_MODE=standard|assistive`)

While waiting for the server, `ReadinessChecker` polls `http://127.0.0.1:<port>/` every `200 ms` (`0xc8`) with a 5-minute timeout (`0x493E0` ms). Once ready, it opens `http://127.0.0.1:<port>/bptrti/datareview/` in `QWebEngineView` (or the default browser in assistive mode). On quit, it requests `GET /system/hasOutstandingSubmissions` (3-second timeout, `0xBB8` ms), sends `SIGINT` (`kill(pid, 2)`) to `runserver`, and runs `rti autobackup`.

## Four root causes

### 1. Infinite splash screen hang in `ReadinessChecker::handleResponse` (`0x1000075b0`)

When tested live on both the default port (`46729`) and a custom port (`46799`), `rti startdb` (~4.0 s) and `rti updatecheck` (~8.2 s) exited `0`, and `rti runserver` booted and settled idle at `0.0%` CPU in roughly 6 seconds. Despite the server running normally, `Basic PAYE Tools` remained stuck on `Waiting for response from web server...` and never logged `Got response from web server. Showing main window.`

Disassembly of `ReadinessChecker::handleResponse(QNetworkReply*)` at `0x1000075b0` explains why. It polls `GET http://127.0.0.1:<port>/` and requires both:

- `reply->error() == QNetworkReply::NoError`
- `!reply->readAll().isEmpty()`

`GET /` returns HTTP `302` with an empty body (`Location: /pages/home/`). Without following redirects or probing the dedicated endpoint `GET /system/hasOutstandingSubmissions` (HTTP `200`, body `b'0'` or `b'1'`), the check fails forever until the 5-minute timeout expires. Taking a `sample` of the hung process showed the main thread and `QNetworkAccessManager` thread simply idling in `mach_msg` and `qt_safe_poll` between retries.

### 2. Dead port substitution in `ShellAppController::runMainWorker` (`0x100020984`)

HMRC's `README.txt` tells users who need a different port to set `port=<number>` in `~/HMRC/payetools-rti/bptshell-settings.ini`. Disassembly of `ShellAppController::runMainWorker()` at `0x100020984` shows the shell loads the hardcoded UTF-16 literal `"runserver 46729"` and then calls `.replace("<PORT>", port)`.

Because `"<PORT>"` does not appear in `"runserver 46729"`, `.replace()` is a dead no-op. Changing `port` in the INI file still launches `rti` on `46729`, while `ReadinessChecker` polls the configured port for 5 minutes and gives up.

### 3. 16.2-second Rosetta 2 AOT stall from thin `x86_64` main binary

All 19 Qt frameworks and `QtWebEngineProcess.app` already include `arm64` slices. Even so, HMRC shipped the `896 KB` `Basic PAYE Tools` main executable as thin `x86_64`.

On first launch on Apple Silicon, `dyld` has to AOT-translate the `194.4 MB` `x86_64` slice of `QtWebEngineCore` under Rosetta 2 before `main()` even creates `rti-shell.log`. `sample` attributed a `16.2 s` cold-start stall to `dyld4::JustInTimeLoader::withRegions` invoking the Rosetta runtime. Combined with `startdb`, `updatecheck`, and `runserver`, cold startup takes 30 to 35 seconds before the main window can attempt to appear.

### 4. Clicking the splash screen silently quits the app

`SplashScreen` subclasses `QSplashScreen` without overriding `mousePressEvent()`, so any click during startup hides the splash window. In `standard` mode, `ShellAppController` (`0x10001ea5d`) skips calling `setQuitOnLastWindowClosed(false)` (it only calls it in `assistive` mode).

Clicking the splash window during the 20 to 35 second wait closes the last visible window. Qt fires `aboutToQuit`, sends `SIGINT` to `rti`, runs `autobackup`, and exits silently with code `0`. This was reproduced live.

## `rti.app` lifecycle and runtime contract

`Contents/MacOS/rti` invokes Django's `manage.py` with `DJANGO_SETTINGS_MODULE=mysite.settings`. All HMRC data lives under `~/HMRC/payetools-rti/` (not `~/Library/Application Support/HMRC`).

| Item | Behaviour / measured value |
| --- | --- |
| User data dir | `~/HMRC/payetools-rti/` (`sqlite3.db`, `backups/`, `bptshell-settings.ini`, `logs/rti-shell.log`) |
| `rti.cfg` search order | `<Helpers>/rti.cfg`, `<App/Contents>/rti.cfg`, `~/HMRC/payetools-rti/rti.cfg`, `~/Library/Preferences/uk.gov.hmrc.bptserver.cfg` |
| Environment vars | `PYTHONUNBUFFERED=1`, `BPT_MODE=standard\|assistive`, `BPT_LANGUAGE=en\|cy`, `HOME` |
| `rti startdb` | Required before `runserver` on a fresh `HOME`. Copies the `7,753,728`-byte pre-migrated `sqlite3.db`, runs South migrations, checks integrity across 277 `INSTALLED_APPS`, clears stuck `SUBMITTED` rows, runs GDPR old-year removal, and creates an `AUTO_BACKUP_EVENT_STARTUP` backup. Took `4.34 s` (exit `0`). Running `runserver` without it creates an empty 0-byte `sqlite3.db`. |
| `rti runserver 127.0.0.1:<port>` | Threaded by default, autoreloader hardcoded off (`use_reloader = False`). Ready for HTTP in `5.84–6.96 s` under Rosetta 2 (stdout is block-buffered when piped). |
| `ALLOWED_HOSTS` | `['127.0.0.1', 'testserver']`. Requests with `Host: localhost:<port>` return **HTTP 400**. Always connect to `127.0.0.1`. |
| Health / quit-guard endpoint | `GET /system/hasOutstandingSubmissions` returns HTTP `200` in `~26 ms` (`@never_cache`), body `b'0'` or `b'1'`. |
| Main web UI | `GET /` and `GET /bptrti/datareview/` return `302` to `/pages/home/` (`200`, `25 KB` HTML + jQuery UI `1.8.23` + `window.vars`). `/bptrtistatic/settings/` sets the `csrftoken` cookie. |
| `SIGINT` shutdown | Caught cleanly (`KeyboardInterrupt` -> `sys.exit(0)`) in `200.5 ms` (`rc=0`). |
| `SIGTERM` shutdown | Default OS termination in `25.4 ms` (`rc=-15`). No exit backup runs. |
| `rti autobackup` | Took `3.67 s` (exit `0`). Writes `backups/RTI-26-1-26134__<timestamp>_EXIT.bak`. |
| HTTP shutdown endpoint | None. |

### Database, backups, and credentials

- `sqlite3.db` is plain, unencrypted SQLite `3.51.2` with 674 tables (HMRC clones roughly 48 tables per tax year across `r16`–`r26`, plus legacy `bptrti_*` tables).
- `.bak` backup files are standard `ZIP_DEFLATED` archives containing `sqlite3.db`, `version`, and `sqlite3.db.sha256`.
- Government Gateway credentials are not stored in SQLite. They stay in memory for the submission and are stripped before XML is saved.
- Payroll calculations (`r26_lib/calculations/`) are deterministic `Decimal` modules for PAYE, NI, student/postgraduate loans, statutory pay, and BIKs. Submissions (`bptrti_submission/`, `r26_lib/submissions/`) post GovTalk v2.0 XML (`FPS`, `EPS`, `NVR`, `VendorID=9205`, C14N + SHA-1 `IRmark`) over HTTPS to `https://transaction-engine.tax.service.gov.uk/submission`.

Because `rti.app` still runs cleanly under Rosetta 2 and implements every tax table and GovTalk rule directly, wrapping `rti.app` is immediately useful without risking submission errors. A clean-room native rewrite would be a much larger project involving statutory-pay edge cases, director multi-category NI, and HMRC Gateway testing.

## Why a standalone native `arm64` wrapper is the safest fix

Patching `bptshell` directly causes more problems than it solves:

- Config files and environment variables cannot fix the `ReadinessChecker` empty-body bug, the hardcoded `46729` port string, the thin `x86_64` Rosetta stall, or the splash-click exit.
- Binary-patching `Contents/MacOS/Basic PAYE Tools` invalidates VE3 Global Ltd's Developer ID signature and gets overwritten by every HMRC update.
- It still forces `494 MB` of macOS `13.1`-SDK Qt `6.5.3` and Chromium `108` onto the machine just to display local HTML.

A standalone native `arm64` launcher avoids all of that:

1. **HMRC's app bundle stays intact.** Nothing inside `/Applications/Basic PAYE Tools.app` is modified, re-signed, or replaced.
2. **Your database format stays untouched.** Only HMRC's own `rti` binary reads and writes `~/HMRC/payetools-rti/sqlite3.db` and its `.bak` archives.
3. **Zero extra files in `~/HMRC/`.** The launcher reads `bptshell-settings.ini` read-only and stores nothing custom alongside your payroll records.
4. **Automatic compatibility with future HMRC updates.** It launches whatever version is installed at `/Applications/Basic PAYE Tools.app` (or `~/Applications/Basic PAYE Tools.app`).
5. **Clean removal.** When HMRC fixes the official app, drag `Basic PAYE Launcher.app` to the Trash.
6. **Minimal footprint.** A native `arm64` Blood binary with a small Objective-C `AppKit`/`WebKit` shim (`WKWebView`) links only Apple system frameworks, replacing `494 MB` of Rosetta-emulated Chromium `108` with macOS's built-in web engine.
