// Calls every function of sys::user on a POSIX target, so a type check of this file checks each body.

import sys::error::*
import sys::os_str::*
import sys::user

fn walk() panic(FsError!) -> usize {
    var n: usize = 0
    var a? = user::user_by_name(OsStr::of("root"))
    if a != null {
        n += a.name.size()
        if a.group != null {
            n += a.group.number() as usize
        }

        if a.home != null {
            n += a.home.size()
        }

        if a.shell != null {
            n += a.shell.size()
        }
    }

    var b? = user::user_by_id(user::Id::from_number(0))
    if b != null {
        n += b.id.number() as usize
    }

    var g? = user::group_by_name(OsStr::of("root"))
    if g != null {
        n += g.members.size()
    }

    var h? = user::group_by_id(user::Id::from_number(0))
    if h != null {
        n += h.id.to_string().size()
        if h.id.same(user::Id::from_number(0)) {
            ++n
        }
    }

    var c? = user::current_user()
    if c != null {
        n += c.name.size()
    }

    return n
}

fn main() -> i32 {
    return 0
}
