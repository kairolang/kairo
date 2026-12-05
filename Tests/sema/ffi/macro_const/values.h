#pragma once
#define DEC 42
#define HEX 0xFF
#define OCT 010
#define NEG (-5)
#define UMAX 0xFFFFFFFFu
#define LMAX 0x7FFFFFFFFFFFFFFFL
#define LLMIN (-9223372036854775807LL - 1)
#define SHIFT (1 << 4)
#define MASK (~0u)
#define CHR 'A'
#define TERN (DEC > 40 ? 7 : 8)
#define CMP (3 > 2)
#define NESTED (DEC + HEX)
#define NARROW ((unsigned char)300)
#define WRAP (0u - 1)
enum { E_ONE = 1, E_TWO = 2 };
#define ENUMV (E_TWO * 10)
typedef unsigned int u32_t;
#define TYPED ((u32_t)-1)
#define LATER (EARLIER * 2)
#define EARLIER 21
