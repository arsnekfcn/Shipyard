#!/usr/bin/env bash
# Build the plugin and deploy it — WITH its NuGet deps as separate files — into Pulsar's Local
# folders, which Pulsar scans (recursively, *.dll) at startup. Legacy gets the net48 build, Interim
# the net10 build. Restart SE after running to pick up changes.
# Pulsar will list the dep DLLs (Octokit, LibGit2Sharp, ...) as their own entries; that's cosmetic — they load.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Windows username for the C:\Users\... Pulsar path. Auto-detected; override with WINUSER=... if it differs.
WINUSER="${WINUSER:-$(cmd.exe /c "echo %USERNAME%" 2>/dev/null | tr -d '\r\n')}"
WINUSER="${WINUSER:-$USER}"

PROJ_WIN="$(wslpath -w "$SCRIPT_DIR/ShipyardPlugin.csproj" 2>/dev/null || echo "$SCRIPT_DIR/ShipyardPlugin.csproj")"
PULSAR="/mnt/c/Users/$WINUSER/Desktop/Pulsar"

echo ">> building (Release, net48 + net10.0-windows)"
# --no-incremental: MSBuild's incremental check can miss source edits over the /mnt/c bridge (mtime quirks),
# silently shipping a stale DLL. Force a full compile every deploy.
DOTNET_CLI_TELEMETRY_OPTOUT=1 dotnet.exe build "$PROJ_WIN" -c Release -v minimal --no-incremental

# copy SRC into DEST; rename-aside on lock (a loaded DLL can be renamed but not overwritten, and
# Pulsar only scans *.dll so the .old is inert until the next deploy cleans it up).
copy() {
    local dest="$1" destwin="$2" src="$3" name; name="$(basename "$src")"
    [ -f "$src" ] || { echo ">> WARN missing (skipped): $src"; return 0; }
    rm -f "$dest/$name.old" 2>/dev/null || true
    if ! cp -f "$src" "$dest/" 2>/dev/null; then
        echo ">> $name is locked - renaming aside and copying fresh"
        powershell.exe -NoProfile -Command \
            "Rename-Item -LiteralPath '$destwin\\$name' '$name.old' -Force" 2>/dev/null || true
        cp -f "$src" "$dest/"
    fi
}

# ---- Legacy (net48): full closure (the DataProtection stack pulls a long shim tail) -------------
OUTDIR="$SCRIPT_DIR/bin/Release/net48"
DEST="$PULSAR/Legacy/Local/Shipyard"
DESTWIN="C:\\Users\\$WINUSER\\Desktop\\Pulsar\\Legacy\\Local\\Shipyard"
mkdir -p "$DEST/x64"
for f in "$OUTDIR"/*.dll; do
    copy "$DEST" "$DESTWIN" "$f"
done
# Native libgit2 (x64) — LibGit2Sharp restores it via NuGet; ship it where Plugin.FindNativeGitDir looks.
copy "$DEST" "$DESTWIN" "$OUTDIR/lib/win32/x64/git2-a418d9d.dll"
# Native SkiaSharp: netfx convention is an x64/ subfolder beside the managed DLL; also drop a copy
# in the root for loaders that probe the assembly dir directly.
copy "$DEST/x64" "$DESTWIN\\x64" "$OUTDIR/x64/libSkiaSharp.dll"
copy "$DEST" "$DESTWIN" "$OUTDIR/x64/libSkiaSharp.dll"
# Logo asset next to the DLL (Brand.LogoPath falls back here when Pulsar's LoadAssets isn't called
# for a bare Local install).
cp -f "$SCRIPT_DIR/assets/logo.png" "$DEST/logo.png"
echo ">> [Legacy] deployed to $DESTWIN"

# ---- Interim (net10): full closure (CopyLocalLockFileAssemblies) --------------------------------
OUTDIR="$SCRIPT_DIR/bin/Release/net10.0-windows"
DEST="$PULSAR/Interim/Local/Shipyard"
DESTWIN="C:\\Users\\$WINUSER\\Desktop\\Pulsar\\Interim\\Local\\Shipyard"
mkdir -p "$DEST/runtimes/win-x64/native"
for f in "$OUTDIR"/*.dll "$OUTDIR/Shipyard.deps.json" "$OUTDIR/Shipyard.pdb"; do
    copy "$DEST" "$DESTWIN" "$f"
done
for f in "$OUTDIR"/runtimes/win-x64/native/*.dll; do
    copy "$DEST/runtimes/win-x64/native" "$DESTWIN\\runtimes\\win-x64\\native" "$f"
done
# libSkiaSharp also beside the managed DLLs (DllImport probes the assembly dir first).
copy "$DEST" "$DESTWIN" "$OUTDIR/runtimes/win-x64/native/libSkiaSharp.dll"
cp -f "$SCRIPT_DIR/assets/logo.png" "$DEST/logo.png"
echo ">> [Interim] deployed to $DESTWIN"

echo ">> Restart Space Engineers (via Pulsar Legacy.exe or Interim.exe) and enable 'Shipyard' under Local."
