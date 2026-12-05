#pragma once
#ifdef BIG
#define BUF_SIZE 64
typedef struct buf_s { char d[64]; } buf_t;
#else
#define BUF_SIZE 16
typedef struct buf_s { char d[16]; } buf_t;
#endif
