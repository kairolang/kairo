// sys::user on Windows: the running user's record from the process token, the
// same user found again by its name and by its SID, the well-known group
// Everyone by SID (S-1-1-0), a missing name is null, and a byte string that is
// not a SID is no Id. A local group's members come from netapi32, which this
// Wine cannot load, so no group with members is asked for here.

import sys::error::*
import sys::handle
import sys::os_str::*
import sys::user
import sys::user::Group
import sys::user::User

fn put(text: string) {
    try {
        handle::write(handle::stdout(), text.bytes())
    } catch {
    }
}

fn put_os(label: string, o: [const u8;]) {
    put(label)
    try {
        handle::write(handle::stdout(), o)
    } catch {
    }

    put("\n")
}

fn same(a: [const u8;], b: [const u8;]) -> bool {
    if a.size() != b.size() {
        return false
    }

    for var i: usize = 0; i < a.size(); ++i {
        if a[i] != b[i] {
            return false
        }
    }

    return true
}

fn run() panic(FsError!) -> i32 {
    var me? = user::current_user()
    if me == null {
        return 1
    }

    put_os("me ", me.name.bytes())
    put(f"id {me.id.to_string()}\n")
    if me.group != null {
        put(f"group {me.group.to_string()}\n")
    }

    if me.home != null {
        put_os("home ", me.home.bytes())
    }

    // the same account by name and by SID
    var by_name? = user::user_by_name(me.name.as_os_str())
    if by_name == null || !by_name.id.same(me.id) {
        return 2
    }

    var by_id? = user::user_by_id(me.id)
    if by_id == null || !same(by_id.name.bytes(), me.name.bytes()) {
        return 3
    }

    if me.shell != null {
        return 4
    }

    const everyone: [u8; 12] = [1, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0]
    var id? = user::Id::from_sid(everyone[0..12])
    if id == null || id.to_string() != "S-1-1-0" {
        return 5
    }

    var g? = user::group_by_id(id)
    if g == null || !same(g.name.bytes(), b"Everyone") {
        return 6
    }

    put_os("group ", g.name.bytes())
    put(f"members {g.members.size()}\n")
    var g2? = user::group_by_name(OsStr::of("Everyone"))
    if g2 == null || !g2.id.same(id) {
        return 7
    }

    // a group is no user, and a user no group
    if user::user_by_id(id) != null || user::group_by_id(me.id) != null {
        return 8
    }

    if user::user_by_name(OsStr::of("no-such-user-sq22")) != null || user::group_by_name(OsStr::of("no-such-group-sq22")) != null {
        return 9
    }

    const junk: [u8; 3] = [1, 2, 3]
    if user::Id::from_sid(junk[0..3]) != null {
        return 10
    }

    put("ok\n")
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
// REQUIRES: shell, wine, sysroot-x86_64-windows-gnu
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu %s -o %t/user.exe --cache-dir %t/c
// RUN: %wine %t/user.exe | %FileCheck %s
// CHECK: ok
