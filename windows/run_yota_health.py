"""Frozen-exe entry point for Yota Health."""
import multiprocessing

from yotahealth.__main__ import main

if __name__ == "__main__":
    multiprocessing.freeze_support()  # safe no-op; guards PyInstaller child processes
    raise SystemExit(main())
