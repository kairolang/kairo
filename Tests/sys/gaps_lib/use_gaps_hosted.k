// What sys::signal's Watch (and its blocking wait), Terminate's number,
// process::Child::exit_watch and the user facts of sys::info are on a
// hosted target; lib_type_check_gaps.k type-checks it per target.

import sys::error::*
import sys::info
import sys::os_str::*
import sys::poll
import sys::process
import sys::signal
import sys::signal::Signal

fn watch_all(@inout p: poll::Poller, @inout src: poll::Source) panic(SpawnError!) -> signal::Watch {
    var w = signal::Watch::create([Signal::Interrupt, Signal::Terminate])
    unsafe p.attach(&src, w.read_end(), 1)
    return w
}

fn exit_of(@inout p: poll::Poller, @inout src: poll::Source, const c: process::Child) panic(SpawnError!) {
    unsafe p.watch_exit(&src, c.exit_watch(), 2)
}

fn facts() panic(FsError!) -> usize {
    const home: OsString? = info::home_dir()
    const user: OsString? = info::user_name()
    const temp            = info::temp_dir()
    var   n               = temp.size()
    if home != null {
        n += home.size()
    }

    if user != null {
        n += user.size()
    }

    return n
}

fn blocking(const w: signal::Watch) panic(FsError!) -> bool {
    return w.wait() == Signal::Interrupt
}

// Terminate has a number on every hosted OS: SIGTERM, or Windows's close event
fn terminate_number() -> i32 {
    return signal::number(Signal::Terminate) ?? -1
}
