// Each name below is declared once per branch of an `eval if`; only the
// taken branch's declaration exists, here and in every importer.

eval if defined!(BIG) {
    priv eval K = 2
    priv eval fn kf() -> i32 {
        return 20
    }

    pub fn val() -> i32 {
        return K + kf()
    }
} else {
    priv eval K = 1
    priv eval fn kf() -> i32 {
        return 10
    }

    pub fn val() -> i32 {
        return K + kf()
    }
}

// decided once types are known, after imports are resolved
eval if sizeof usize == 8 {
    priv eval W = 64
    pub fn width() -> i32 {
        return W
    }
} else {
    priv eval W = 32
    pub fn width() -> i32 {
        return W
    }
}

pub fn ak() -> i32 {
    return K
}
