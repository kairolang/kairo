// The second module of temp_hidden_type_run.k.

pub class Own {
    priv class In {
        var b: [i32; 4]

        fn In(self, n: i32) {
            self.b = [n, n, n, n]
        }

        fn op finally(self) {
            self.b[0] = -100
        }

        pub fn num(const self) -> i32 {
            return self.b[0]
        }
    }

    prot class Kept {
        var n: i32

        fn Kept(self, n: i32) {
            self.n = n
        }

        fn op finally(self) {
            self.n = -100
        }

        pub fn num(const self) -> i32 {
            return self.n
        }
    }

    priv class Mid {
        pub class Deep {
            var n: i32

            fn Deep(self, n: i32) {
                self.n = n
            }

            fn op finally(self) {
                self.n = -100
            }

            pub fn num(const self) -> i32 {
                return self.n
            }
        }
    }

    pub static fn mk(n: i32) -> In {
        return In(n)
    }

    pub static fn kept(n: i32) -> Kept {
        return Kept(n)
    }

    pub static fn deep(n: i32) -> Mid::Deep {
        return Mid::Deep(n)
    }
}
