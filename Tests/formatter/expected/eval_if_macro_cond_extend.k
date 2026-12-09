// RUN: %kfmt --stdout %s | diff -u %S/expected/eval_if_macro_cond_extend.k -
// RUN: %kfmt --check %S/expected/eval_if_macro_cond_extend.k
//
// An `eval if backend!(linux)` (a macro the file does not define) in an
// `extend`, its first branch over 128 tokens long: the blocks stay where
// they are and are laid out. The branch is parsed whole, so the `else`
// branch's function and every method after it keep the `extend`'s
// indentation and read as inside it.

struct Addr {
    eval if backend!(windows) {
        priv var _len: u8 = 0
        priv var _sid: [u8; 68]
    } else {
        priv var _n: u32 = 0
    }
}

extend Addr {
    eval if backend!(linux) {
        /// The Linux abstract Unix socket `name`.
        pub static fn unix_abstract(name: [const u8;]) -> Addr {
            const n = name.size()
            if n >= 108 {
                return Addr{}
            }

            var o: Addr
            for var i: usize = 0; i < n; ++i {
                o._n = o._n + (name[i] as u32)
            }

            for var i: usize = 0; i < n; ++i {
                o._n = o._n + (name[i] as u32)
            }

            for var i: usize = 0; i < n; ++i {
                o._n = o._n + (name[i] as u32)
            }

            for var i: usize = 0; i < n; ++i {
                o._n = o._n + (name[i] as u32)
            }

            return o
        }
    } else {
        /// Abstract Unix names are Linux's.
        @unavailable("abstract Unix names are Linux's")
        pub static fn unix_abstract(name: [const u8;]) -> Addr {
            crash!("unix_abstract off Linux")
        }
    }

    /// Whether this is an abstract name.
    pub fn is_abstract(const self) -> bool {
        return self._n == 0
    }

    pub fn number(const self) -> u32 {
        return self._n
    }
}
