// Vectors of shapes that are not lane vector types: 3 lanes, 64 bits, and a
// 128-bit vector whose typedef lowers the alignment.
typedef float qgi_f3 __attribute__((ext_vector_type(3)));
typedef float qgi_f2 __attribute__((vector_size(8)));
typedef long long qgi_u2 __attribute__((vector_size(16), aligned(1)));
