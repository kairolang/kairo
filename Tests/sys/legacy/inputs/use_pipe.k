// Imported by type_check.k: the pipe stand-in and the handle calls on it.
import sys::error::*
import sys::handle
import sys::pipe

fn all() panic(FsError!, SpawnError!) {
    var p = pipe::create(false)
    var buf: [u8; 4]
    var view: [u8;] = buf[0..4]
    handle::write(p.write.raw(), b"x")
    handle::read(p.read.raw(), &view)
    handle::close(p.read)
}

fn main() -> i32 {
    return 0
}
