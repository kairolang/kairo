// A user's own libc header, as a program that imports os alongside it has.
#pragma once
#include <sys/stat.h>
#include <unistd.h>
using user_stat = struct ::stat;
using user_off_t = off_t;
using user_ino_t = ino_t;
