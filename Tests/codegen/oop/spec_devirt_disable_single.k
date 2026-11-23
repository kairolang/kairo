// --disable-kairo-pass=spec-devirt also turns off clang's own speculative
// devirtualization, which versions a virtual call with exactly one possible
// target (the Kairo pass, Optimize/SpecDevirt.k, leaves such a site to it).
// Pet has no subclass, so the call through Pet::noise has one target: it
// keeps one compare with the slot by default and none with the pass off.

class Pet {
    fn Pet(self) { }
    virtual fn noise(const self) -> i64 { return 0 }
}

pub fn noise_of(p: *const Pet) -> i64 { return p->noise() }

fn main() -> i32 {
    var pet = Pet()
    return noise_of(const &pet) as i32
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.d
// RUN: %FileCheck %s --check-prefix=ON < %t.d/spec_devirt_disable_single.ll
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.d --disable-kairo-pass=spec-devirt
// RUN: %FileCheck %s --check-prefix=OFF < %t.d/spec_devirt_disable_single.ll
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.d --disable-kairo-pass=alloc-model
// RUN: %FileCheck %s --check-prefix=ON < %t.d/spec_devirt_disable_single.ll

// ON-LABEL: define {{.*}}@_ZN26spec_devirt_disable_single8noise_ofEPKNS_3PetE(
// ON:       icmp eq ptr %{{.*}}, @_ZNK26spec_devirt_disable_single3Pet5noiseEv
// ON:       {{^}}}

// OFF-LABEL: define {{.*}}@_ZN26spec_devirt_disable_single8noise_ofEPKNS_3PetE(
// OFF-NOT:   icmp eq
// OFF:       call {{.*}}i64 %{{.*}}(ptr
// OFF-NOT:   icmp eq
// OFF:       {{^}}}
