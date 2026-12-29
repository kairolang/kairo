#!/usr/bin/env python3
"""A release: its archives, their licenses, and the check that an unpacked one works."""
from common import run_command

COMMANDS = {
    "dist": ("release.dist", "every step of a release, from the build to its notes", "0.3.3 --dry-run"),
    "package": ("release.package", "the archive of each built tree", "x86_64-linux-musl"),
    "smoke": ("release.smoke", "compile and run small programs with an unpacked archive", "build/ship/fresh"),
    "licenses": ("release.licenses", "check and write the license files of a staged tree", "<staged tree>"),
}

if __name__ == "__main__":
    run_command(__doc__, COMMANDS)
