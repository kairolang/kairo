"""The prebuilt sysroots each host archive ships. It imports nothing: release.py smoke reads it on hosts
the LLVM build scripts refuse, such as FreeBSD and NetBSD."""

# The prebuilt roots a host archive keeps (the rest come from ksys, share/kairo/sysroot).
# The rule: the roots a user of that host most likely targets first, so the common
# `--target <host>` and the native-libc case need no first-use build (about 5-25 s, and a
# working kcc + the runtimes source). Linux hosts are musl-hosted toolchains whose users
# build for both libcs of their own arch: the musl root and the glibc one (glibc's name
# carries its version and, on armv7, the gnueabihf ABI, so names are spelled out here,
# never derived). Windows keeps its own -windows-gnu root (the default target there);
# the BSDs keep none: their root would mostly repeat share/kairo/sysroot/<bsd>/ (about
# 90 MiB xz per archive), and ksys builds it in about 12 s on first use. macOS keeps none: its native root is the user's Apple SDK
# plus share/kairo/sdk-overlays (scripts/darwin-sysroot.sh, run by the installer).
# Every key of cross.FAMILIES must be here: a new host is a decision, not a default
HOST_ROOTS = {
    "x86_64-linux-musl":        ["x86_64-linux-musl", "x86_64-linux-gnu-glibc2.31"],
    "i686-linux-musl":          ["i686-linux-musl", "i686-linux-gnu-glibc2.31"],
    "aarch64-linux-musl":       ["aarch64-linux-musl", "aarch64-linux-gnu-glibc2.31"],
    "armv7-linux-musl":         ["armv7-linux-musl", "armv7-linux-gnueabihf-glibc2.31"],
    "riscv64-linux-musl":       ["riscv64-linux-musl", "riscv64-linux-gnu-glibc2.31"],
    "x86_64-windows-gnu":       ["x86_64-windows-gnu"],
    "i686-windows-gnu":         ["i686-windows-gnu"],
    "aarch64-windows-gnu":      ["aarch64-windows-gnu"],
    "armv7-windows-gnu":        ["armv7-windows-gnu"],
    "x86_64-unknown-freebsd":   [],
    "aarch64-unknown-freebsd":  [],
    "x86_64-unknown-netbsd":    [],
    "arm64-apple-macosx11.0":   [],
    "x86_64-apple-macosx10.15": [],
}
