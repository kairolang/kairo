// Shared by the float environment run tests (no RUN line): main, or
// efi_main on UEFI, asks inputs/float_env_probe.c what the float unit does
// and the runtime writes "float env: default" when it is IEEE's default.
// The start code of a target with no OS sets it (Lib/os/include/float_env.h).

ffi "c" fn float_env_report()

eval if defined!(__UEFI__) {
    ffi "c" fn efi_main(image: unsafe *void, st: unsafe *void) -> usize {
        float_env_report()
        return 0
    }
} else {
    fn main() -> i32 {
        float_env_report()
        return 0
    }
}
