"""Entry point: python -m yotahealth (and the frozen .exe)."""
from __future__ import annotations

import argparse
import socket
import sys

from . import __version__
from .server import run


def _free_port(preferred: int) -> int:
    for port in (preferred, 0):
        try:
            s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            s.bind(("127.0.0.1", port))
            chosen = s.getsockname()[1]
            s.close()
            return chosen
        except OSError:
            continue
    return preferred


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="Yota Health - OBD-II diagnostics for Toyota trucks")
    parser.add_argument("--port", type=int, default=8723, help="Port for the local server")
    parser.add_argument("--no-browser", action="store_true", help="Don't open a browser automatically")
    parser.add_argument("--version", action="store_true")
    args = parser.parse_args(argv)

    if args.version:
        print(f"Yota Health {__version__}")
        return 0

    port = _free_port(args.port)
    print(f"Yota Health {__version__}")
    try:
        run(host="127.0.0.1", port=port, open_browser=not args.no_browser)
    except KeyboardInterrupt:
        pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
