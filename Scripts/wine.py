#!/usr/bin/env python3
"""Windows programs on this host, under Wine."""
from common import run_command

COMMANDS = {
    "run": ("wine.run", "run a Windows program in a prefix of its own", "a.exe"),
    "kairo": ("wine.kairo", "run the kairo.exe in $KAIRO_WIN_BIN as a local compiler", "--version"),
    "probe": ("wine.probe", "compile the codegen tests for Windows and compare each run with the native one", "--limit 20"),
}

if __name__ == "__main__":
    run_command(__doc__, COMMANDS)
