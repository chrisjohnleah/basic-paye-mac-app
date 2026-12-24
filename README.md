# Basic PAYE Launcher

A free, open-source macOS launcher by Happy Webs that automates HMRC's official browser-mode workaround so Basic PAYE Tools opens in a normal Mac window with zero Terminal commands.

On recent versions of macOS (including Apple Silicon), HMRC's official `Basic PAYE Tools.app` (`26.1.26134.173934`) gets stuck on the loading screen, ignores custom port settings, stalls on Rosetta 2 startup, and quits silently if you click the splash screen. HMRC's own backend server inside the app (`rti.app`) still works fine.

Basic PAYE Launcher automates running that official backend and displays it inside a native macOS `WKWebView` window. You install HMRC's Basic PAYE Tools as normal, then open **Basic PAYE Launcher** instead.

## Safety guarantees

- **Never modifies HMRC's app.** `/Applications/Basic PAYE Tools.app` is left completely untouched and its Developer ID signature stays intact.
- **Never touches your payroll database format.** Only HMRC's own `rti` binary reads and writes `~/HMRC/payetools-rti/sqlite3.db` and its backups.
- **Never intercepts HMRC credentials.** Your Government Gateway login goes directly into HMRC's own `rti.app` process, just as before.
- **Leaves `~/HMRC/` clean.** Writes zero custom files into your HMRC data directory and reads `bptshell-settings.ini` read-only.
- **Works automatically with future HMRC updates.** Launches whatever version of `Basic PAYE Tools.app` is installed in `/Applications/` (or `~/Applications/`).
- **Clean uninstall.** Once HMRC fixes the official app, drag `Basic PAYE Launcher.app` to the Trash.

## How it works

Basic PAYE Launcher is built in [Blood](https://github.com/anomalyco/blood) (`0.0.20`) with a small Objective-C `AppKit`/`WebKit` shim (`mac/webview_mac.m`). It compiles to a small native `arm64` binary that links only Apple system frameworks (`AppKit`, `WebKit`, `Foundation`), replacing `494 MB` of Rosetta-emulated Qt `6.5.3` and Chromium `108` with macOS's built-in `WKWebView`.

When opened, it runs HMRC's own server lifecycle:

1. Finds `Basic PAYE Tools.app` in `/Applications/` or `~/Applications/` (or via `--app-path` / `BPT_APP_PATH`).
2. Reads `language`, `mode`, and preferred `port` from `~/HMRC/payetools-rti/bptshell-settings.ini` if present.
3. Picks a free local port on `127.0.0.1` (trying `46729` or your configured port first, then scanning `46730–46799`).
4. Runs `rti startdb` and waits for exit code `0`.
5. Starts `rti runserver 127.0.0.1:<port>` (never `localhost`, because Django's `ALLOWED_HOSTS` rejects it with HTTP `400`).
6. Polls `GET http://127.0.0.1:<port>/system/hasOutstandingSubmissions` until it returns HTTP `200`.
7. Opens `http://127.0.0.1:<port>/bptrti/datareview/` in a native macOS window with back/forward/reload, printing, PDF downloads, and standard keyboard shortcuts (or your default browser in assistive mode).
8. On quit, checks `/system/hasOutstandingSubmissions` and warns if a submission is still running, sends `SIGINT` to stop `rti` cleanly (~`200 ms`), and runs `rti autobackup`.

CLI flags: `--app-path <path>`, `--port <n>`, `--assistive` / `-a`, and `--check-only` (headless startup/healthcheck/shutdown test).

## The four bugs we found in HMRC Basic PAYE Tools `26.1.26134.173934`

1. **Infinite splash screen hang:** `ReadinessChecker::handleResponse` (`0x1000075b0`) polls `GET /` and demands a non-empty response body, while `GET /` returns HTTP `302` with an empty body.
2. **Broken port setting:** `ShellAppController::runMainWorker` (`0x100020984`) hardcodes `"runserver 46729"` and then calls `.replace("<PORT>", port)`, which does nothing.
3. **16.2-second Rosetta 2 stall:** All 19 Qt frameworks include `arm64` slices, yet the main `Basic PAYE Tools` binary is thin `x86_64`, forcing Rosetta 2 to AOT-translate the `194.4 MB` `x86_64` slice of `QtWebEngineCore` before `main()` even starts.
4. **Silent exit on click:** `SplashScreen` does not override `mousePressEvent`, and `standard` mode skips `setQuitOnLastWindowClosed(false)` (`0x10001ea5d`), so clicking the splash screen kills the app silently.

See [`docs/REVERSE-ENGINEERING.md`](docs/REVERSE-ENGINEERING.md) for the full technical teardown, binary offsets, `rti.app` lifecycle, and measurements.

## Build and package

Requires macOS on Apple Silicon with Xcode Command Line Tools and [Blood](https://github.com/anomalyco/blood) (`0.0.20`) installed at `~/.blood/bin/blood`.

```bash
# Type-check and run unit tests
blood check
blood test

# Build the native arm64 binary
blood build

# Assemble dist/Basic PAYE Launcher.app
./scripts/package-app.sh

# Optional: sign with Developer ID (hardened runtime) and build a DMG
./scripts/package-app.sh --sign "Developer ID Application: Your Name (TEAMID)" --dmg
```

## Disclaimer

This is an unofficial community tool published by Happy Webs. It is not affiliated with, endorsed by, or supported by HM Revenue & Customs.

Payroll records matter: keep regular backups of `~/HMRC/payetools-rti/` (Time Machine or an external copy) before running payroll or submitting to HMRC.
