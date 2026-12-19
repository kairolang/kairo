// A pointer field read through a `const self` is a const pointer to const, which
// C++ spells apart from the pointer a cast names; the two are still one C++
// type, so inside an eval fn the cast is a static_cast (a reinterpret_cast is
// never a constant expression). Outside one it stays a reinterpret_cast, and a
// cast to a different pointee is never turned into an identity cast.

class S {
    var p: *const u8? = null

    eval fn raw(const self) -> unsafe *const u8 {
        if self.p? {
            unsafe {
                return self.p as unsafe *const u8
            }
        }

        return &null as unsafe *const u8
    }

    fn at_run(const self) -> unsafe *const u8 {
        if self.p? {
            unsafe {
                return self.p as unsafe *const u8
            }
        }

        return &null as unsafe *const u8
    }

    eval fn as_i8(const self) -> unsafe *const i8 {
        if self.p? {
            unsafe {
                return self.p as unsafe *const i8
            }
        }

        return &null as unsafe *const i8
    }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=IR
// IR:      raw() const noexcept
// IR:      static_cast<const unsigned char *>(this->p.__value())
// IR:      as_i8() const noexcept
// IR:      reinterpret_cast<const signed char *>(this->p.__value())
// IR:      at_run() const noexcept
// IR:      reinterpret_cast<const unsigned char *>(this->p.__value())
