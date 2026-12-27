// 翻译出来的 C 代码共用的部分。PRE(x) 是模块的前缀（geo 内核、js 公式引擎），见 wasm2c.py
#pragma once
typedef unsigned char u8; typedef unsigned short u16; typedef unsigned int u32; typedef unsigned long long u64;
typedef signed char i8; typedef short i16; typedef int i32; typedef long long i64;
void *memmove(void *, const void *, u64); void *memset(void *, int, u64); void *memcpy(void *, const void *, u64);

#define EXPORT __declspec(dllexport)
#define INLINE static inline __attribute__((always_inline, unused))
/// 出错：回到最外面的 enter，返回这个编号。1 内核自己停下 2 越界 3 除数是零 4 数太大 5 函数对不上 6 嵌套太深 9 主程序要求停下
_Noreturn void trap(int why);
int enter(void (*f)(u64 *), u64 *args);
u64 host(int module, int import, u64 *args);
extern volatile int stopped;
extern u64 deepest;
/// 嵌套太深时停下，不让整个进程因为栈用完而退出
register u64 rsp __asm__("rsp");
#define DEEP if (__builtin_expect(rsp < deepest, 0)) trap(6)

typedef struct { void *f; u64 sig; } Entry;
#ifdef PRE
extern u8 *PRE(mem); extern u32 PRE(pages); extern const Entry PRE(table)[]; extern const u32 PRE(size); extern const int PRE(id); extern const u8 PRE(data)[];
u32 PRE(grow)(u32);
INLINE void *find(u32 i, u32 sig) { if (__builtin_expect(i >= PRE(size) || PRE(table)[i].sig != sig, 0)) trap(5); return PRE(table)[i].f; }
#endif

#define LD(T, a, o) (*(const T __attribute__((aligned(1), may_alias)) *)(m + (u64)(u32)(a) + (o)))
#define ST(T, a, o, v) (*(T __attribute__((aligned(1), may_alias)) *)(m + (u64)(u32)(a) + (o)) = (T)(v))

INLINE u32 f2i(float v) { u32 r; __builtin_memcpy(&r, &v, 4); return r; }
INLINE float i2f(u32 v) { float r; __builtin_memcpy(&r, &v, 4); return r; }
INLINE u64 d2l(double v) { u64 r; __builtin_memcpy(&r, &v, 8); return r; }
INLINE double l2d(u64 v) { double r; __builtin_memcpy(&r, &v, 8); return r; }
INLINE u32 clz32(u32 a) { return a ? __builtin_clz(a) : 32; }
INLINE u32 ctz32(u32 a) { return a ? __builtin_ctz(a) : 32; }
INLINE u32 popcnt32(u32 a) { return __builtin_popcount(a); }
INLINE u64 clz64(u64 a) { return a ? __builtin_clzll(a) : 64; }
INLINE u64 ctz64(u64 a) { return a ? __builtin_ctzll(a) : 64; }
INLINE u64 popcnt64(u64 a) { return __builtin_popcountll(a); }
#define ROT(w, T) INLINE T rotl##w(T a, T b) { return __builtin_rotateleft##w(a, b); } INLINE T rotr##w(T a, T b) { return __builtin_rotateright##w(a, b); }
ROT(32, u32) ROT(64, u64)
#define DIV(w, U, S, MIN) \
  INLINE U divu##w(U a, U b) { if (!b) trap(3); return a / b; } \
  INLINE U remu##w(U a, U b) { if (!b) trap(3); return a % b; } \
  INLINE U divs##w(U a, U b) { if (!b) trap(3); if (a == MIN && b == (U)-1) trap(4); return (U)((S)a / (S)b); } \
  INLINE U rems##w(U a, U b) { if (!b) trap(3); return b == (U)-1 ? 0 : (U)((S)a % (S)b); }
DIV(32, u32, i32, 0x80000000u) DIV(64, u64, i64, 0x8000000000000000ull)
// 小数变整数：lo、hi 都是能准确表示的界（不含）；float 先变成 double 不会丢精度
#define CONV(n, U, S, LO, HI, OK) \
  INLINE U tr##n(double v) { if (!(OK)) trap(4); return (U)(S)v; } \
  INLINE U sat##n(double v) { if (v != v) return 0; if (OK) return (U)(S)v; return v < 0 ? (U)(LO) : (U)(HI); }
CONV(s32, u32, i32, 0x80000000u, 0x7fffffffu, v > -2147483649.0 && v < 2147483648.0)
CONV(u32, u32, u32, 0, 0xffffffffu, v > -1.0 && v < 4294967296.0)
CONV(s64, u64, i64, 0x8000000000000000ull, 0x7fffffffffffffffull, v >= -9223372036854775808.0 && v < 9223372036854775808.0)
CONV(u64, u64, u64, 0, 0xffffffffffffffffull, v > -1.0 && v < 18446744073709551616.0)
#define MINMAX(x, T, BITS, U, one) \
  INLINE T fmin##x(T a, T b) { if (a != a || b != b) return a + b; if (a == b) return BITS(a) >> one ? a : b; return a < b ? a : b; } \
  INLINE T fmax##x(T a, T b) { if (a != a || b != b) return a + b; if (a == b) return BITS(a) >> one ? b : a; return a > b ? a : b; }
MINMAX(f, float, f2i, u32, 31) MINMAX(d, double, d2l, u64, 63)
