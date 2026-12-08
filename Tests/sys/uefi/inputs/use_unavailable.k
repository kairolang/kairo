// Imported by type_check.k: what UEFI's file systems cannot do fails the build with the reason.
import sys::error::*
import sys::fs
import sys::os_str::*

fn uses(h: sys::handle::RawHandle) panic(FsError!) {
    fs::lock(h, fs::LockKind::Shared)
    fs::symlink(OsStr::of("a"), OsStr::of("b"), false)
    fs::set_mode(OsStr::of("a"), 0o644)
}

fn main() -> i32 {
    return 0
}
