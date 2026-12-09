// RUN: %kfmt --stdout %s | diff -u %S/expected/macro_body_comments.k -
// RUN: %kfmt --check %S/expected/macro_body_comments.k
//
// A token macro's definition has no node; kfmt copies it as written. A
// comment inside its body is part of that text: the lines after it keep
// their indentation, at every depth. The function at the end is
// reformatted, so the output is checked before it is printed.

// a doc comment on a member that is not the first
priv macro prim_text!(T) {
    extend T {
        pub static fn from_str(const s: string) -> T {
            return T::parse(s)
        }

        /// The value `s` spells; raises a `ParseError` saying why and at
        /// which byte when it spells none.
        pub static fn try_from_str(const s: string) panic(ParseError) -> T {
            var err = ParseError { at: 0 }
            if err.at != 0 {
                panic err
            }

            return T::parse(s)
        }
    }
}

// comments from the body's first line on
priv macro sort_block_tier!(BLOCK) {
    // Bit k of `lm`: base[i + k] does not order before the pivot.
    var lm: u64 = 0
    while lm < 2 * BLOCK {
        // one flag byte per element
        if lm == 0 {
            var k: usize = 0
            while k < BLOCK {
                k += 1 // trailing
            }
        }

        /* a block
           comment */
        lm += 1
    }
}

// a doc comment on the first member of an extend
priv macro m!(T) {
    extend T {
        /// doc
        fn g() -> i32 {
            return 2
        }
    }
}

fn z() -> i32 {
    return 1
}
