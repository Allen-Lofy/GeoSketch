// 一个模块的内存和开始、重来。由 前缀_env.c 在最后包含
u8 *PRE(mem); u32 PRE(pages); const u32 PRE(size) = TABLE;
void *reserve(void); int commit(u8 *at, u64 size); void forget(u8 *at, u64 size);

u32 PRE(grow)(u32 more) {
    u32 was = PRE(pages);
    if ((u64)was + more > MOST) return (u32)-1;
    if (more && !commit(PRE(mem) + ((u64)was << 16), (u64)more << 16)) return (u32)-1;
    PRE(pages) = was + more;
    return was;
}
/// 从头开始（第一次用，或者上次出错以后）。返回内存的开头，失败是 0
EXPORT u8 *PRE(_reset)(void) {
    if (!PRE(mem) && !(PRE(mem) = reserve())) return 0;
    if (PRE(pages)) forget(PRE(mem), (u64)PRE(pages) << 16);
    PRE(pages) = 0;
    if (PRE(grow)(PAGES) == (u32)-1) return 0;
    fill();
    return PRE(mem);
}
/// 第 i 个要主程序提供的函数，形如 "geo.measure"；没有了是 0
EXPORT const char *PRE(_import)(int i) { return PRE(names)[i]; }
EXPORT u32 PRE(_pages)(void) { return PRE(pages); }
