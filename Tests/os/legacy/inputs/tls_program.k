// Shared by the main-thread TLS run tests (no RUN line), UEFI and BIOS: a
// `thread` global keeps its initial value and its writes, a zero-filled one
// reads zero, and the one line the program prints says so. On UEFI it
// prints on the console and powers the machine off; with no OS it writes to
// the serial port and returns, which halts.

thread counter: u64 = 41
thread zeroed: u64 = 0
thread label: string = "per-thread"

fn report() -> string {
    counter += 1
    zeroed += counter * 2
    label += " ok"
    return f"tls main: counter {counter}, zeroed {zeroed}, label {label}"
}

eval if defined!(__UEFI__) {
    import os::uefi::misc as efi_misc
    import os::uefi::uefibasetype as efi_base
    import os::uefi::uefispec as efi_spec

    ffi "c" fn efi_main(image: efi_base::EFI_HANDLE, st: unsafe *efi_spec::EFI_SYSTEM_TABLE) -> efi_base::EFI_STATUS {
        var w: [u16]
        for ch in report() {
            w.push(ch as u16)
        }

        w.push(13)
        w.push(10)
        w.push(0)
        unsafe {
            st->ConOut->OutputString(st->ConOut, unsafe &w[0])
            st->RuntimeServices->ResetSystem(efi_misc::EfiResetShutdown, efi_base::EFI_SUCCESS, 0, &null)
        }

        return efi_base::EFI_SUCCESS
    }
} else {
    ffi "c" {
        fn os_x86_say(msg: *const u8, len: usize)
    }

    fn main() -> i32 {
        var s = report()
        s += "\n"
        unsafe os_x86_say(s.data(), s.size())
        return 0
    }
}
