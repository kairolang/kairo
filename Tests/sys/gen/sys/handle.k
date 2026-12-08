/// An open OS object and the reads every kind of handle has.

import module::error::*

eval if defined!(__UEFI__) {
    import os::uefi::proto

    pub fn uefi_file(slot: isize) -> unsafe *proto::EfiFile
    pub fn uefi_slot(file: unsafe *proto::EfiFile) -> isize
}

/// The OS's number for an open object: an fd, or a HANDLE's bits. Owns nothing.
pub struct RawHandle {
    pub var value: isize
    //@ raw linux, posix: i32 = value as i32 <- RawHandle { value: r as isize }
    //@ raw else: isize = value <- RawHandle { value: r }
    //@ raw windows: HANDLE = value as HANDLE <- RawHandle { value: r as isize }
    //@ raw uefi: unsafe *EfiFile = uefi_file(value) <- RawHandle { value: uefi_slot(r) }
}

/// Owns an open object; moves, never copies.
pub class Handle {
    priv var _raw: RawHandle
    //@ raw linux, posix: i32 = Handle::release(self).value as i32 <- Handle::adopt(RawHandle { value: r as isize })
    //@ raw windows: HANDLE = Handle::release(self).value as HANDLE <- Handle::adopt(RawHandle { value: r as isize })
    //@ raw uefi: unsafe *EfiFile = uefi_file(Handle::release(self).value) <- Handle::adopt(RawHandle { value: uefi_slot(r) })

    priv fn Handle(self, raw: RawHandle) { self._raw = raw }

    /// Takes ownership of `raw`.
    pub static fn adopt(raw: RawHandle) -> Handle {
        return Handle(raw)
    }

    /// Gives up ownership without closing.
    pub static fn release(@move h: Handle) -> RawHandle {
        const r = h._raw
        h._raw = RawHandle { value: -1 }
        return r
    }
}

/// Reads up to `buf.size()` bytes; 0 at end of file.
//@ posix:   read(h, buf)
//@ windows: ReadFile(h, buf, out, null); on ERROR_BROKEN_PIPE => 0
//@ uefi:    Read(h, out n = buf.size(), buf.data())
//@ else:    console_read(h, buf)
pub inline fn read(h: RawHandle, @inout buf: [u8;]) panic(FsError!) -> usize

/// Closes `h` and reports what the OS said. The handle is gone either way.
//@ posix:   close(h)
//@ windows: CloseHandle(h)
//@ uefi:    Close(h)
//@ else:    nop
pub inline fn close(@move h: Handle) panic(FsError!)
