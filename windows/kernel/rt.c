// 内核在 Windows 上的运行部分：进出、接住错误、内存。不用 C 运行库，只用 kernel32 的几个函数。
// 同一时间只能有一个线程在用（主程序保证，见 ../Kernel.cs）
#include "rt.h"

__declspec(dllimport) void *VirtualAlloc(void *, u64, u32, u32);
__declspec(dllimport) int VirtualFree(void *, u64, u32);
__declspec(dllimport) void *AddVectoredExceptionHandler(u32, void *);
extern u8 __ImageBase[];
int _fltused = 1;

const int geoid = 0, jsid = 1;
volatile int stopped;
u64 deepest, top; u32 owner;

// enter(f, args)：记下现场再调用 f(args)，返回 0。trap(why)：不管嵌套多深，直接回到这里，返回 why。
// 可以套着用（内核 → 主程序 → 公式引擎），所以旧的现场存在栈上
__asm__(R"(
    .text
    .globl enter
    .globl trap
    .balign 16
enter:
    pushq %rbp; pushq %rbx; pushq %rdi; pushq %rsi; pushq %r12; pushq %r13; pushq %r14; pushq %r15
    subq $216, %rsp
    movaps %xmm6, 32(%rsp); movaps %xmm7, 48(%rsp); movaps %xmm8, 64(%rsp); movaps %xmm9, 80(%rsp); movaps %xmm10, 96(%rsp)
    movaps %xmm11, 112(%rsp); movaps %xmm12, 128(%rsp); movaps %xmm13, 144(%rsp); movaps %xmm14, 160(%rsp); movaps %xmm15, 176(%rsp)
    movq top(%rip), %rax
    movq %rax, 192(%rsp)
    movq deepest(%rip), %rax
    movq %rax, 200(%rsp)
    movq %rsp, top(%rip)
    movq %gs:0x1478, %rax
    addq $0x20000, %rax
    movq %rax, deepest(%rip)
    movl %gs:0x48, %eax
    movl %eax, owner(%rip)
    movq %rcx, %rax
    movq %rdx, %rcx
    callq *%rax
    xorl %eax, %eax
leave_:
    movq 192(%rsp), %rcx
    movq %rcx, top(%rip)
    movq 200(%rsp), %rcx
    movq %rcx, deepest(%rip)
    movaps 32(%rsp), %xmm6; movaps 48(%rsp), %xmm7; movaps 64(%rsp), %xmm8; movaps 80(%rsp), %xmm9; movaps 96(%rsp), %xmm10
    movaps 112(%rsp), %xmm11; movaps 128(%rsp), %xmm12; movaps 144(%rsp), %xmm13; movaps 160(%rsp), %xmm14; movaps 176(%rsp), %xmm15
    addq $216, %rsp
    popq %r15; popq %r14; popq %r13; popq %r12; popq %rsi; popq %rdi; popq %rbx; popq %rbp
    cld
    retq
trap:
    movl %ecx, %eax
    movq top(%rip), %rsp
    jmp leave_

    .globl __chkstk
__chkstk:
    pushq %rcx; pushq %rax
    leaq 24(%rsp), %rcx
1:  cmpq $4096, %rax
    jb 2f
    subq $4096, %rcx
    testb %cl, (%rcx)
    subq $4096, %rax
    jmp 1b
2:  subq %rax, %rcx
    testb %cl, (%rcx)
    popq %rax; popq %rcx
    retq
)");

typedef struct { u32 code, flags; void *next, *at; } Record;
typedef struct { Record *record; u8 *context; } Pointers;
/// 内存越界时系统先叫到这里：确定是内核里的，就改成从 trap 接着走；别处的错误（.NET 自己的）一概不管
static i32 __attribute__((ms_abi)) caught(Pointers *p) {
    u64 *rip = (u64 *)(p->context + 0xF8), base = (u64)__ImageBase;
    u32 size = *(u32 *)(base + *(u32 *)(base + 0x3C) + 24 + 56), me, code = p->record->code;
    __asm__("movl %%gs:0x48, %0" : "=r"(me));
    if (!top || me != owner || *rip - base >= size) return 0;
    if (code != 0xC0000005 && code != 0xC0000006 && code != 0xC000001D && code != 0xC0000094 && code != 0xC0000095 && code != 0xC00000FD) return 0;
    *(u64 *)(p->context + 0x80) = code == 0xC00000FD ? 6 : 2;
    *rip = (u64)trap;
    return -1;
}

typedef u64 Host(int module, int import, u64 *args);
static Host *call;
/// 主程序先调用：给出处理外部函数的回调
EXPORT int kernel_open(Host *h) {
    if (!call && !AddVectoredExceptionHandler(1, caught)) return 0;
    call = h; stopped = 0;
    return 1;
}
/// 主程序在回调里出了错：回调返回以后内核马上停下
EXPORT void kernel_stop(int on) { stopped = on; }
u64 host(int module, int import, u64 *args) { return call(module, import, args); }

// 地址加偏移最多 8 GB，后面再留一点
void *reserve(void) { return VirtualAlloc(0, 0x200010000ull, 0x2000, 1); }
int commit(u8 *at, u64 size) { return VirtualAlloc(at, size, 0x1000, 4) != 0; }
void forget(u8 *at, u64 size) { VirtualFree(at, size, 0x4000); }

typedef u8 V __attribute__((vector_size(16), aligned(1), may_alias));
typedef u64 U8 __attribute__((aligned(1), may_alias)); typedef u32 U4 __attribute__((aligned(1), may_alias)); typedef u16 U2 __attribute__((aligned(1), may_alias));
#define ENDS(T) { T a = *(const T *)s, b = *(const T *)(s + n - sizeof(T)); *(T *)d = a; *(T *)(d + n - sizeof(T)) = b; return to; }
void *memmove(void *to, const void *from, u64 n) {
    u8 *d = to; const u8 *s = from;
    if (n <= 16) {
        if (n >= 8) ENDS(U8)
        if (n >= 4) ENDS(U4)
        if (n >= 2) ENDS(U2)
        if (n) *d = *s;
        return to;
    }
    if (n <= 32) ENDS(V)
    if ((u64)(d - s) >= n) {
        if (n >= 1024) { void *D = d; const void *S = s; __asm__ volatile("rep movsb" : "+D"(D), "+S"(S), "+c"(n) :: "memory"); return to; }
        V last = *(const V *)(s + n - 16);
        for (u64 i = 0; i < n - 16; i += 16) { V v = *(const V *)(s + i); *(V *)(d + i) = v; }
        *(V *)(d + n - 16) = last;
    } else {
        V first = *(const V *)s;
        for (u64 i = n; i > 16; i -= 16) { V v = *(const V *)(s + i - 16); *(V *)(d + i - 16) = v; }
        *(V *)d = first;
    }
    return to;
}
void *memcpy(void *d, const void *s, u64 n) { return memmove(d, s, n); }
void *memset(void *to, int c, u64 n) { void *d = to; __asm__ volatile("rep stosb" : "+D"(d), "+c"(n) : "a"(c) : "memory"); return to; }
