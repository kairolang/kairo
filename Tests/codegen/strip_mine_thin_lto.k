// strip-mine (Optimize/StripMine.k) runs at the vectorizer-start point,
// which ThinLTO pre-link does not have, and the linker's post-link pipeline
// runs no Kairo pass. Under thin LTO it runs at the end of pre-link instead,
// so -O3's thin LTO keeps it. --lto=thin with --emit=llvm-ir writes the
// pre-link module the link gets (it carries the ThinLTO flag and summary):
// in it lanes8's loop is unrolled with a remainder loop (`%unroll_iter`,
// `.epil`). With --disable-kairo-pass=strip-mine pre-link unrolls nothing,
// so the unrolling is the pass's. Full LTO's pre-link has the point itself.
// The program linked at -O3 still computes what it does at -O0.

fn step(h: u32, b: u8) -> u32 {
    var x = (h << 5) + h + (b as u32)
    return (x + (x << 10)) ^ (x >> 6)
}

@no_inline
fn lanes8(const data: [u8]) -> u32 {
    var hashes: [u32; 8] = [
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    ]

    for var i: usize = 0; i < data.size(); i += 1 {
        var idx = i % 8
        hashes[idx] = step(hashes[idx], data[i])
    }

    return hashes[0] ^ hashes[3] ^ hashes[7]
}

fn main() -> i32 {
    var d = [u8]::filled(100, 3)
    return (lanes8(d) % 7) as i32
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.thin %t.off %t.full %t.d && mkdir -p %t.d
// RUN: %kairo %s --emit=llvm-ir -O3 --lto=thin -fno-vectorize --target=x86_64-linux-gnu --cache-dir %t.thin
// RUN: %kairo %s --emit=llvm-ir -O3 --lto=thin -fno-vectorize --target=x86_64-linux-gnu --cache-dir %t.off --disable-kairo-pass=strip-mine
// RUN: %kairo %s --emit=llvm-ir -O4 --lto=full -fno-vectorize --target=x86_64-linux-gnu --cache-dir %t.full
// RUN: %FileCheck %s --check-prefix=ON < %t.thin/strip_mine_thin_lto.ll
// RUN: %FileCheck %s --check-prefix=PRELINK < %t.thin/strip_mine_thin_lto.ll
// RUN: %FileCheck %s --check-prefix=OFF < %t.off/strip_mine_thin_lto.ll
// RUN: %FileCheck %s --check-prefix=ON < %t.full/strip_mine_thin_lto.ll

// ON-LABEL: define {{.*}}@_ZN19strip_mine_thin_lto6lanes8E
// ON-DAG:   %unroll_iter =
// ON-DAG:   .epil =
// ON:       {{^}}}

// OFF-LABEL: define {{.*}}@_ZN19strip_mine_thin_lto6lanes8E
// OFF-NOT:   %unroll_iter
// OFF-NOT:   .epil =
// OFF:       {{^}}}

// PRELINK: !"EnableSplitLTOUnit"

// RUN: rm -f %t.d/o0 %t.d/o3
// RUN: %kairo %s -O0 -o %t.d/o0 --cache-dir %t.d/c0
// RUN: %t.d/o0; echo "exit $?" > %t.d/o0.txt
// RUN: %kairo %s -O3 -o %t.d/o3 --cache-dir %t.d/c3
// RUN: %t.d/o3; echo "exit $?" > %t.d/o3.txt
// RUN: diff %t.d/o0.txt %t.d/o3.txt
