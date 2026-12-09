// sys::user reads the user and group database: the records it gives for a
// name, an id and the running user are the ones getent and id print, with a
// buffer that starts too small for any record and has to grow, and a missing
// user or group is null, not an error.

import sys::args
import sys::error::*
import sys::handle
import sys::os_str::*
import sys::user
import sys::user::Group
import sys::user::User

fn put(b: [const u8;]) {
    try {
        handle::write(handle::stdout(), b)
    } catch {
    }
}

fn put_opt(o: OsString?) {
    if o != null {
        put(o.bytes())
    }
}

fn number(a: OsStr) -> u32 {
    var n: u32 = 0
    for c in a.bytes() {
        n = n * 10 + (c - 0x30) as u32
    }

    return n
}

// name:uid:gid:home:shell, or none
fn show_user(u: User?) {
    if u == null {
        put(b"none\n")
        return
    }

    put(u.name.bytes())
    put(b":")
    put(u.id.to_string().bytes())
    put(b":")
    if u.group != null {
        put(u.group.to_string().bytes())
    }

    put(b":")
    put_opt(u.home)
    put(b":")
    put_opt(u.shell)
    put(b"\n")
}

// name:gid:member,member, or none
fn show_group(g: Group?) {
    if g == null {
        put(b"none\n")
        return
    }

    put(g.name.bytes())
    put(b":")
    put(g.id.to_string().bytes())
    put(b":")
    for var i: usize = 0; i < g.members.size(); ++i {
        if i != 0 {
            put(b",")
        }

        put(g.members[i].bytes())
    }

    put(b"\n")
}

fn run() panic(FsError!) -> i32 {
    user::test_first_size(8)
    const mode? = args::get(1)
    if mode == null {
        return 1
    }

    const arg? = args::get(2)
    if mode.bytes()[0] == 0x75 {
        // "user NAME"
        if arg == null { return 2 }
        show_user(user::user_by_name(arg))
    } else if mode.bytes()[0] == 0x69 {
        // "id N"
        if arg == null { return 2 }
        show_user(user::user_by_id(user::Id::from_number(number(arg))))
    } else if mode.bytes()[0] == 0x67 {
        // "group NAME"
        if arg == null { return 2 }
        show_group(user::group_by_name(arg))
    } else if mode.bytes()[0] == 0x6E {
        // "ngroup N"
        if arg == null { return 2 }
        show_group(user::group_by_id(user::Id::from_number(number(arg))))
    } else {
        // "me"
        show_user(user::current_user())
    }

    return 0
}

fn main() -> i32 {
    try {
        return run()
    } catch {
        return 101
    }
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.exe %t.got %t.want
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys -DKAIRO_SYS_TEST %s -o %t.exe
// RUN: %t.exe user root > %t.got
// RUN: getent passwd root | awk -F: '{print $1":"$3":"$4":"$6":"$7}' > %t.want
// RUN: diff %t.want %t.got
// RUN: %t.exe id 0 > %t.got
// RUN: diff %t.want %t.got
// RUN: %t.exe group root > %t.got
// RUN: getent group root | awk -F: '{print $1":"$3":"$4}' > %t.want
// RUN: diff %t.want %t.got
// RUN: %t.exe ngroup 0 > %t.got
// RUN: diff %t.want %t.got
// RUN: %t.exe me > %t.got
// RUN: { getent passwd "$(id -u)" || echo none; } | awk -F: '{if ($1 == "none") print "none"; else print $1":"$3":"$4":"$6":"$7}' > %t.want
// RUN: diff %t.want %t.got
// RUN: %t.exe user no-such-user-sq22 > %t.got
// RUN: echo none > %t.want
// RUN: diff %t.want %t.got
// RUN: %t.exe ngroup 4242424 > %t.got
// RUN: diff %t.want %t.got
// a group with members when the machine has one: its list comes back whole
// RUN: g="$(getent group | awk -F: '$4 != "" {print $1; exit}')"; if [ -n "$g" ]; then %t.exe group "$g" > %t.got; getent group "$g" | awk -F: '{print $1":"$3":"$4}' > %t.want; diff %t.want %t.got; fi
