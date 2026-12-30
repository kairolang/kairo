// A call of a function that keeps more registers than the C convention
// (`@preserve_most`, `@preserve_all`), or takes arguments in others
// (`@preserve_none`), does not go through a lazy entry: another image may
// define a generic's instance, so its call loads the target from the GOT, at
// every -O level. A function of this file keeps its direct call, an ordinary one
// its PLT entry. A function of the library is in every image that holds Kairo
// code: it is protected, so its call is direct and a link without it fails.
// Mach-O has no such visibility, and there its call loads the target too

@preserve_most
@no_inline
priv fn <T> most(x: T, n: i64) -> T {
    if n > 9 {
        return most(x, n - 9)
    }

    return x
}

@preserve_all
@no_inline
priv fn <T> all(x: T, n: i64) -> T {
    if n > 9 {
        return all(x, n - 9)
    }

    return x
}

@preserve_none
@no_inline
priv fn <T> none(x: T, n: i64) -> T {
    if n > 9 {
        return none(x, n - 9)
    }

    return x
}

@no_inline
priv fn <T> plain(x: T, n: i64) -> T {
    if n > 9 {
        return plain(x, n - 9)
    }

    return x
}

@preserve_most
@no_inline
priv fn here(x: i64, n: i64) -> i64 {
    if n > 9 {
        return here(x, n - 9) + here(n, 3)
    }

    return x
}

ffi "c" fn each(x: i64, n: i64) -> i64 {
    var a = most(x, n)
    var b = all(x, n)
    var c = none(x, n)
    var d = plain(x, n)
    var e = here(x, n)
    return a + b * 2 + c * 3 + d * 4 + e * 5
}

ffi "c" fn grown(v: *[i64], x: i64) {
    v->push(x)
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-linux-gnu, sysroot-aarch64-linux-gnu
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --shared --emit=llvm-ir -O0 --target=x86_64-linux-gnu -o %t.d/x0.ll --cache-dir %t.d/x0
// RUN: %FileCheck %s --check-prefix=IR < %t.d/x0.ll
// RUN: %kairo %s --shared --emit=llvm-ir -O2 --target=x86_64-linux-gnu -o %t.d/x2.ll --cache-dir %t.d/x2
// RUN: %FileCheck %s --check-prefixes=IR,GROW < %t.d/x2.ll
// RUN: %kairo %s --shared --emit=llvm-ir -O0 --target=aarch64-linux-gnu -o %t.d/a0.ll --cache-dir %t.d/a0
// RUN: %FileCheck %s --check-prefix=IR < %t.d/a0.ll
// RUN: %kairo %s --shared --emit=llvm-ir -O2 --target=aarch64-linux-gnu -o %t.d/a2.ll --cache-dir %t.d/a2
// RUN: %FileCheck %s --check-prefixes=IR,GROW < %t.d/a2.ll
// IR-DAG:   define {{.*}}preserve_mostcc {{.*}}4most{{.*}} #[[MARK:[0-9]+]]
// IR-DAG:   define {{.*}}preserve_allcc {{.*}}3all{{.*}} #[[MARK]]
// IR-DAG:   define {{.*}}preserve_nonecc {{.*}}4none{{.*}} #[[MARK]]
// IR-DAG:   attributes #[[MARK]] = { {{.*}}nonlazybind
// GROW-DAG: declare protected preserve_mostcc {{.*}}10grow_bytes
// RUN: %kairo %s -c --emit=llvm-ir -O2 --target=x86_64-linux-gnu -o %t.d/c2.ll --cache-dir %t.d/c2
// RUN: %FileCheck %s --check-prefix=GROW < %t.d/c2.ll
// RUN: %kairo %S/../../Lib/builtin/containers/vector.k -c --emit=llvm-ir -O2 --target=x86_64-linux-gnu -o %t.d/lib.ll --cache-dir %t.d/lib
// RUN: %FileCheck %s --check-prefix=LIB < %t.d/lib.ll
// LIB: define protected preserve_mostcc {{.*}}10grow_bytes

// COFF has no lazy entry.
// RUN: %if sysroot-x86_64-windows-gnu %{ %kairo %s -c --emit=llvm-ir -O2 --target=x86_64-windows-gnu -o %t.d/w.ll --cache-dir %t.d/w && %FileCheck %s --check-prefix=NONE < %t.d/w.ll %}
// RUN: %if sysroot-arm64-macosx %{ %kairo %s -c --emit=asm -O2 --target=arm64-apple-macosx11.0 -o %t.d/m.s --cache-dir %t.d/m && %FileCheck %s --check-prefix=MAC < %t.d/m.s %}
// NONE-NOT: nonlazybind
// MAC-LABEL: {{^}}_each:
// MAC:       ldr {{.*}}4most{{.*}}@GOTPAGEOFF
// MAC:       ldr {{.*}}3all{{.*}}@GOTPAGEOFF
// MAC:       ldr {{.*}}4none{{.*}}@GOTPAGEOFF
// MAC:       bl {{.*}}5plain
// MAC:       bl {{.*}}4here
// MAC:       ret
// MAC:       ldr {{.*}}10grow_bytes{{.*}}@GOTPAGEOFF

// RUN: %kairo %s --shared --emit=asm -O0 --target=x86_64-linux-gnu -o %t.d/x0.s --cache-dir %t.d/x0
// RUN: %FileCheck %s --check-prefix=X0 < %t.d/x0.s
// X0-LABEL: {{^}}each:
// X0:       4most{{.*}}@GOTPCREL(%rip)
// X0:       callq *
// X0:       3all{{.*}}@GOTPCREL(%rip)
// X0:       callq *
// X0:       4none{{.*}}@GOTPCREL(%rip)
// X0:       callq *
// X0:       callq {{.*}}5plain{{.*}}@PLT
// X0:       callq {{[^*]*}}4here
// X0:       retq

// RUN: %kairo %s --shared --emit=asm -O2 --target=x86_64-linux-gnu -o %t.d/x2.s --cache-dir %t.d/x2
// RUN: %FileCheck %s --check-prefix=X2 < %t.d/x2.s
// X2-LABEL: {{^}}each:
// X2:       callq *{{.*}}4most{{.*}}@GOTPCREL(%rip)
// X2:       callq *{{.*}}3all{{.*}}@GOTPCREL(%rip)
// X2:       callq *{{.*}}4none{{.*}}@GOTPCREL(%rip)
// X2:       callq {{.*}}5plain{{.*}}@PLT
// X2:       callq {{[^*]*}}4here
// X2:       retq
// X2:       callq {{[^*]*}}10grow_bytes

// RUN: %kairo %s --shared --emit=asm -O0 --target=aarch64-linux-gnu -o %t.d/a0.s --cache-dir %t.d/a0
// RUN: %FileCheck %s --check-prefix=A64 < %t.d/a0.s
// RUN: %kairo %s --shared --emit=asm -O2 --target=aarch64-linux-gnu -o %t.d/a2.s --cache-dir %t.d/a2
// RUN: %FileCheck %s --check-prefixes=A64,A2 < %t.d/a2.s
// A64-LABEL: {{^}}each:
// A64:       ldr {{.*}}:got_lo12:{{.*}}4most
// A64:       blr
// A64:       ldr {{.*}}:got_lo12:{{.*}}3all
// A64:       blr
// A64:       ldr {{.*}}:got_lo12:{{.*}}4none
// A64:       blr
// A64:       bl {{.*}}5plain
// A64:       bl {{.*}}4here
// A64:       ret
// A2:        bl {{.*}}10grow_bytes
