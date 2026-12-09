/// --- The Kairo Project ------------------ Lib/os/darwin/fsevents.k --- ///
///
///   os::darwin::fsevents: FSEvents streams on a dispatch queue, the
///   frameworks loaded at the first use (no link flag), and the flags of
///   their events. The flags are os::darwin::shim's FSE_ names.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if defined!(__APPLE__) {
    ffi "c++" import "../include/darwin_watch.hh" as c

    import builtin::ctypes::c_char

    /// A stream's callback: the stream, the `info` it was made with, the
    /// number of events, their paths (extended data: read each with
    /// `fsevents_record`), their flags and their ids.
    pub type FseCallback = c::os::fsevents_callback


    /// A started stream on the directory `path`, calling `callback` with
    /// `info` on `queue`; null when the frameworks are missing or the
    /// stream cannot be made. `latency` is in seconds.
    pub inline fn fsevents_open(callback: FseCallback,
                                info:     unsafe *void,
                                path:     unsafe *const c_char,
                                latency:  f64,
                                flags:    u32,
                                queue:    unsafe *void) unsafe -> unsafe *void {
        return c::os::fsevents_open(callback, info, path, latency, flags, queue)
    }

    /// Stops and frees a stream `fsevents_open` made; a callback running on
    /// its queue may still finish.
    pub inline fn fsevents_close(stream: unsafe *void) unsafe {
        c::os::fsevents_close(stream)
    }

    /// Event `index` of a callback's `paths`: its path into `buffer`,
    /// terminated, and its file id; the path's length, or -1.
    pub inline fn fsevents_record(paths:    unsafe *void,
                                  index:    usize,
                                  buffer:   unsafe *c_char,
                                  capacity: isize,
                                  file_id:  unsafe *u64) unsafe -> isize {
        return c::os::fsevents_record(paths, index, buffer, capacity, file_id) as isize
    }

    /// A serial dispatch queue.
    pub inline fn watch_queue_create() -> unsafe *void {
        return c::os::watch_queue_create()
    }

    /// Returns once every block queued on `queue` before the call has run.
    pub inline fn watch_queue_drain(queue: unsafe *void) unsafe {
        c::os::watch_queue_drain(queue)
    }

    pub inline fn watch_queue_release(queue: unsafe *void) unsafe {
        c::os::watch_queue_release(queue)
    }
}
