// A constructor whose complete form clang makes an alias of its base form,
// for kcc_callconv_got.k.
struct Most {
    long v;
    __attribute__((preserve_most)) Most(long x);
};

Most::Most(long x) : v(x) {}

extern "C" long made(long x) {
    Most m(x);
    return m.v;
}
