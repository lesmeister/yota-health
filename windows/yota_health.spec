# PyInstaller spec for Yota Health (one-file exe). Lives at the repo root.
# Build:  pyinstaller yota_health.spec --noconfirm --clean
from PyInstaller.utils.hooks import collect_all, collect_submodules, copy_metadata

datas = [("web", "web")]
binaries = []
hiddenimports = []

# bleak ships its own PyInstaller hooks that pull in the Windows (WinRT) backend,
# but collect everything explicitly to be safe across versions.
d, b, h = collect_all("bleak")
datas += d; binaries += b; hiddenimports += h
try:
    datas += copy_metadata("bleak")
except Exception:
    pass

# aiohttp + its async deps.
for pkg in ("aiohttp", "multidict", "yarl", "frozenlist", "aiosignal", "attr", "attrs"):
    try:
        hiddenimports += collect_submodules(pkg)
    except Exception:
        pass

# pkg_resources (pulled in transitively) needs platformdirs bundled at runtime.
hiddenimports += ["platformdirs"]
try:
    datas += copy_metadata("platformdirs")
except Exception:
    pass

# WinRT projection packages used by bleak on Windows (ignored on other OSes).
hiddenimports += [
    "winrt.windows.devices.bluetooth",
    "winrt.windows.devices.bluetooth.advertisement",
    "winrt.windows.devices.bluetooth.genericattributeprofile",
    "winrt.windows.devices.enumeration",
    "winrt.windows.foundation",
    "winrt.windows.foundation.collections",
    "winrt.windows.storage.streams",
]

a = Analysis(
    ["run_yota_health.py"],
    pathex=["."],
    binaries=binaries,
    datas=datas,
    hiddenimports=hiddenimports,
    excludes=["tkinter", "test", "unittest"],
    noarchive=False,
)
pyz = PYZ(a.pure)

# Including a.binaries + a.datas here (with no COLLECT step) makes a single-file exe.
exe = EXE(
    pyz, a.scripts, a.binaries, a.datas, [],
    name="YotaHealth",
    debug=False,
    strip=False,
    upx=True,
    console=True,          # a small window shows status; closing it quits the app
    icon=None,
)
