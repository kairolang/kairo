#pragma once

struct Base { int k = 1; };
struct Left : Base {};
struct Right : Base {};
struct Both : Left, Right {};
