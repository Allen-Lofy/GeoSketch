// 公式引擎：QuickJS，只露出三个函数。先编成 wasm，启动好 MathJax 存下内存（snapshot.mjs），再和内核一样翻成原生代码
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "quickjs/quickjs.h"
#define API(name) __attribute__((export_name(#name))) name

static JSRuntime *rt; static JSContext *ctx; static const char *out; static size_t length;

/// 一个公式最多排这么久（秒）：套了几千层的不要让人一直等
enum { LIMIT = 4 };
static time_t begun;
static int late(JSContext *c, void *o) { return time(0) - begun > LIMIT; }

char *API(alloc)(int n) { return malloc(n); }
/// 上一次的结果有多长（UTF-8）
int API(size)(void) { return (int)length; }
/// 运行一段脚本，返回结果文字；出错时以 ! 开头。text 由这里释放
const char *API(run)(char *text, int n) {
    if (!rt) {
        rt = JS_NewRuntime();
        JS_SetMaxStackSize(rt, 0);                  // 嵌套太深由外面接住
        JS_SetInterruptHandler(rt, late, 0);
        ctx = JS_NewContext(rt);
    }
    if (out) { JS_FreeCString(ctx, out); out = 0; }
    text[n] = 0; begun = time(0);
    JSValue v = JS_Eval(ctx, text, n, "geo", JS_EVAL_TYPE_GLOBAL);
    free(text);
    for (JSContext *c; JS_ExecutePendingJob(rt, &c) > 0;);
    if (JS_IsException(v)) {
        int slow = time(0) - begun > LIMIT;
        JSValue e = JS_GetException(ctx); const char *s = slow ? 0 : JS_ToCString(ctx, e);
        size_t k = s ? strlen(s) : 0; char *b = malloc(k + 2); b[0] = '!'; if (k) memcpy(b + 1, s, k); b[k + 1] = 0;
        JSValue r = JS_NewString(ctx, b); free(b); if (s) JS_FreeCString(ctx, s); JS_FreeValue(ctx, e);
        out = JS_ToCStringLen(ctx, &length, r); JS_FreeValue(ctx, r);
    } else { out = JS_ToCStringLen(ctx, &length, v); JS_FreeValue(ctx, v); }
    if (!out) length = 0;
    return out;
}
/// 整理内存（存下之前用）：回收不用的，空着的地方清零，压缩后小很多
void API(tidy)(void) {
    JS_RunGC(rt);
    void *head = 0; size_t pages = __builtin_wasm_memory_size(0);
    for (size_t n = 1 << 20; n >= 16; n /= 2)
        for (void **b; (b = malloc(n)); head = b) {
            if (__builtin_wasm_memory_size(0) != pages) { pages = __builtin_wasm_memory_size(0); free(b); break; }      // 这么大的没有了
            memset(b, 0, n); *b = head;
        }
    while (head) { void *next = *(void **)head; *(void **)head = 0; free(head); head = next; }
}
