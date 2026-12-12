typedef long long vli_v2di __attribute__((vector_size(16)));
typedef long long vli_v2di_u __attribute__((vector_size(16), aligned(1)));
typedef float vli_v4sf __attribute__((ext_vector_type(4)));
typedef char vli_c16 __attribute__((vector_size(16)));
vli_v2di vli_mk(void);
vli_v4sf vli_mkf(void);
vli_v2di vli_load(const vli_v2di_u *p);
vli_v2di vli_load_aligned(const vli_v2di *p);
