/* --- The Kairo Project -------------------------- nolibc/errno.h --- *
 *
 *   errno on a target whose os layer stands in for the C library: one per
 *   thread (thread_rt.c), with Linux's numbers for the codes, since no OS
 *   defines others here.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#pragma once

#ifdef __cplusplus
extern "C" {
#endif

int *os_errno_location(void);
#define errno (*os_errno_location())

#ifdef __cplusplus
}
#endif

#define EPERM     1
#define ENOENT    2
#define EINTR     4
#define EIO       5
#define EBADF     9
#define EAGAIN    11
#define ENOMEM    12
#define EACCES    13
#define EFAULT    14
#define EBUSY     16
#define EEXIST    17
#define EINVAL    22
#define ENOSPC    28
#define ERANGE    34
#define EDEADLK   35
#define ENOSYS    38
#define EOVERFLOW 75
#define ETIMEDOUT 110
