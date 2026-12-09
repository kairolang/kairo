// Calls every function of sys::user on a Windows target, so a type check of this file checks each body.

import sys::error::*
import sys::os_str::*
import sys::user

fn walk() panic(FsError!) -> usize {
    var n: usize = 0
    var a? = user::user_by_name(OsStr::of("Administrator"))
    if a != null {
        n += a.name.size()
        if a.group != null {
            n += a.group.sid().size()
        }

        if a.home != null {
            n += a.home.size()
        }
    }

    const sid: [u8; 12] = [1, 1, 0, 0, 0, 0, 0, 5, 18, 0, 0, 0]
    var id? = user::Id::from_sid(sid[0..12])
    if id != null {
        var b? = user::user_by_id(id)
        if b != null {
            n += b.id.to_string().size()
        }

        var h? = user::group_by_id(id)
        if h != null {
            n += h.members.size()
            if h.id.same(id) {
                ++n
            }
        }
    }

    var g? = user::group_by_name(OsStr::of("Administrators"))
    if g != null {
        n += g.members.size()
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
