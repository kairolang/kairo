// A core MP Services lends that is late in the image (no RUN line;
// threads_late_lent_uefi.k builds it over copies of the library that hold the
// core at one point of os_core_loop). -D picks the case:
//   IN       the core is held once it is in the image; the image asks its
//            cores back meanwhile
//   REFUSED  the core enters the image once the wait for it has given up
//   GAP      the core is held between ONLINE and its first thread, and is
//            asked back for ExitBootServices meanwhile
// (threads_late_lent.c looks into the scheduler)

import sys::osthread

ffi "c" {
    fn os_rt_say(msg: *const u8, len: usize)
    fn os_thread_cores() -> u32
    fn os_thread_release_cores()
    fn late_in_image() -> u32
    fn late_kept() -> u32
}

fn say(s: string) {
    var t = s + "\n"
    unsafe os_rt_say(t.data(), t.size())
}

fn nothing(arg: unsafe *void) { }

fn main() -> i32 {
    try {
        var t = unsafe osthread::create(nothing, &null, osthread::Options {})
        osthread::join(t)
    } catch {
        say("lent: create failed")
    }

    eval if defined!(GAP) {
        while unsafe os_thread_cores() < 2 { }
        say(f"lent: {unsafe late_kept()} cores kept")
    } else {
        eval if defined!(IN) {
            while unsafe late_in_image() == 0 { }
        }

        unsafe os_thread_release_cores()
        say(f"lent: {unsafe late_in_image()} cores in the image")
    }

    say("lent: done")
    return 0
}
