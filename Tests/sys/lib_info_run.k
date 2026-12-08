// sys::info's user facts on the host, against the environment and the
// user database as getent and id report them: HOME and TMPDIR win when set,
// an empty one counts as unset, and without them the home directory is the
// passwd entry's and the temporary directory /tmp; the user name is the
// passwd entry's for the effective user.

import std::io
import sys::info
import sys::os_str::*

fn show(label: string, v: OsString?) {
    if v == null {
        io::println(f"{label}: none")
    } else {
        io::println(f"{label}: {v.to_string() ?? "?"}")
    }
}

fn main() -> i32 {
    show("home", info::home_dir())
    show("user", info::user_name())
    try {
        show("temp", info::temp_dir())
    } catch {
        io::println("temp: failed")
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.exe
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe
// RUN: env HOME=/sys-info/home TMPDIR=/sys-info/tmp %t.exe | %FileCheck --check-prefix=SET -DUSER="$(id -un)" %s
// RUN: env -u HOME -u TMPDIR %t.exe | %FileCheck --check-prefix=DB -DUSER="$(id -un)" -DHOME="$(getent passwd $(id -u) | cut -d: -f6)" %s
// RUN: env HOME= TMPDIR= %t.exe | %FileCheck --check-prefix=DB -DUSER="$(id -un)" -DHOME="$(getent passwd $(id -u) | cut -d: -f6)" %s
// SET: home: /sys-info/home
// SET-NEXT: user: [[USER]]
// SET-NEXT: temp: /sys-info/tmp
// DB: home: [[HOME]]{{$}}
// DB-NEXT: user: [[USER]]{{$}}
// DB-NEXT: temp: /tmp{{$}}
