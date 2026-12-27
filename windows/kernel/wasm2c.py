# 把 wasm 翻译成 C：wasm2c.py 文件.wasm 前缀 输出文件夹 [份数] [内存.bin]
# 给了内存.bin 时，初始数据换成它：一开始就是启动好的样子（见 snapshot.mjs）
# 生成 前缀_N.c（函数，分成几份好同时编译）、前缀_env.c（全局变量、函数表、初始数据、导出）、前缀_data.bin。
# 只支持 Swift、clang 实际会用到的指令：没有 SIMD、异常、多返回值；遇到不认识的会停下来报错。
# 内存越界不用一条条检查：内存预留 8 GB 地址，越界的访问必然落在没有提交的地方，由 rt.c 接住
import os, struct, sys
from multiprocessing import Pool

T = {0x7f: 'i', 0x7e: 'l', 0x7d: 'f', 0x7c: 'd'}
C = {'i': 'u32', 'l': 'u64', 'f': 'float', 'd': 'double'}

class Bin:
    def __init__(s, d): s.d = d; s.p = 0
    def u(s):
        r = k = 0; d = s.d; p = s.p
        while True:
            b = d[p]; p += 1; r |= (b & 127) << k; k += 7
            if b < 128: s.p = p; return r
    def s(s):
        r = k = 0
        while True:
            b = s.d[s.p]; s.p += 1; r |= (b & 127) << k; k += 7
            if b < 128: return r - (1 << k) if b & 64 else r
    def byte(s): s.p += 1; return s.d[s.p - 1]
    def take(s, n): s.p += n; return s.d[s.p - n:s.p]
    def name(s): return s.take(s.u()).decode()

def table():
    b = {}
    def op(code, args, r, e): b[code] = (args, r, e)
    for base, t, w, st in ((0x45, 'i', 32, 'i32'), (0x50, 'l', 64, 'i64')):
        op(base, t, 'i', '(%s)==0')
        for k, o in enumerate(('==', '!=')): op(base + 1 + k, t * 2, 'i', '(%s)' + o + '(%s)')
        for k, o in enumerate(('<', '>', '<=', '>=')):
            op(base + 3 + 2 * k, t * 2, 'i', f'({st})(%s){o}({st})(%s)')
            op(base + 4 + 2 * k, t * 2, 'i', f'(%s){o}(%s)')
    for base, t in ((0x5b, 'f'), (0x61, 'd')):
        for k, o in enumerate(('==', '!=', '<', '>', '<=', '>=')): op(base + k, t * 2, 'i', '(%s)' + o + '(%s)')
    for base, t, w, st in ((0x67, 'i', 32, 'i32'), (0x79, 'l', 64, 'i64')):
        for k, n in enumerate(('clz', 'ctz', 'popcnt')): op(base + k, t, t, f'{n}{w}(%s)')
        for k, o in enumerate('+-*'): op(base + 3 + k, t * 2, t, '(%s)' + o + '(%s)')
        for k, n in enumerate(('divs', 'divu', 'rems', 'remu')): op(base + 6 + k, t * 2, t, f'{n}{w}(%s,%s)')
        for k, o in enumerate('&|^'): op(base + 10 + k, t * 2, t, '(%s)' + o + '(%s)')
        m = w - 1
        op(base + 13, t * 2, t, f'(%s)<<((%s)&{m})')
        op(base + 14, t * 2, t, f'({C[t]})(({st})(%s)>>((%s)&{m}))')
        op(base + 15, t * 2, t, f'(%s)>>((%s)&{m})')
        op(base + 16, t * 2, t, f'rotl{w}(%s,%s)'); op(base + 17, t * 2, t, f'rotr{w}(%s,%s)')
    for base, t, x in ((0x8b, 'f', 'f'), (0x99, 'd', '')):
        for k, n in enumerate(('fabs', '-', 'ceil', 'floor', 'trunc', 'roundeven', 'sqrt')):
            op(base + k, t, t, '-(%s)' if n == '-' else f'__builtin_{n}{x}(%s)')
        for k, o in enumerate('+-*/'): op(base + 7 + k, t * 2, t, '(%s)' + o + '(%s)')
        op(base + 11, t * 2, t, f'fmin{x or "d"}(%s,%s)'); op(base + 12, t * 2, t, f'fmax{x or "d"}(%s,%s)')
        op(base + 13, t * 2, t, f'__builtin_copysign{x}(%s,%s)')
    op(0xa7, 'l', 'i', '(u32)(%s)')
    for c, a, r, n in ((0xa8, 'f', 'i', 's'), (0xa9, 'f', 'i', 'u'), (0xaa, 'd', 'i', 's'), (0xab, 'd', 'i', 'u'),
                       (0xae, 'f', 'l', 's'), (0xaf, 'f', 'l', 'u'), (0xb0, 'd', 'l', 's'), (0xb1, 'd', 'l', 'u')):
        w = 32 if r == 'i' else 64
        op(c, a, r, f'tr{n}{w}(%s)'); op((0xfc, {0xa8: 0, 0xa9: 1, 0xaa: 2, 0xab: 3, 0xae: 4, 0xaf: 5, 0xb0: 6, 0xb1: 7}[c]), a, r, f'sat{n}{w}(%s)')
    op(0xac, 'i', 'l', '(u64)(i64)(i32)(%s)'); op(0xad, 'i', 'l', '(u64)(%s)')
    for c, a, r, e in ((0xb2, 'i', 'f', '(float)(i32)'), (0xb3, 'i', 'f', '(float)'), (0xb4, 'l', 'f', '(float)(i64)'), (0xb5, 'l', 'f', '(float)'), (0xb6, 'd', 'f', '(float)'),
                       (0xb7, 'i', 'd', '(double)(i32)'), (0xb8, 'i', 'd', '(double)'), (0xb9, 'l', 'd', '(double)(i64)'), (0xba, 'l', 'd', '(double)'), (0xbb, 'f', 'd', '(double)'),
                       (0xbc, 'f', 'i', 'f2i'), (0xbd, 'd', 'l', 'd2l'), (0xbe, 'i', 'f', 'i2f'), (0xbf, 'l', 'd', 'l2d'),
                       (0xc0, 'i', 'i', '(u32)(i32)(i8)'), (0xc1, 'i', 'i', '(u32)(i32)(i16)'), (0xc2, 'l', 'l', '(u64)(i64)(i8)'), (0xc3, 'l', 'l', '(u64)(i64)(i16)'), (0xc4, 'l', 'l', '(u64)(i64)(i32)')):
        op(c, a, r, e + '(%s)')
    return b
OPS = table()
LOAD = {0x28: ('i', 'u32', ''), 0x29: ('l', 'u64', ''), 0x2a: ('f', 'float', ''), 0x2b: ('d', 'double', ''),
        0x2c: ('i', 'i8', '(u32)(i32)'), 0x2d: ('i', 'u8', ''), 0x2e: ('i', 'i16', '(u32)(i32)'), 0x2f: ('i', 'u16', ''),
        0x30: ('l', 'i8', '(u64)(i64)'), 0x31: ('l', 'u8', ''), 0x32: ('l', 'i16', '(u64)(i64)'), 0x33: ('l', 'u16', ''), 0x34: ('l', 'i32', '(u64)(i64)'), 0x35: ('l', 'u32', '')}
STORE = {0x36: 'u32', 0x37: 'u64', 0x38: 'float', 0x39: 'double', 0x3a: 'u8', 0x3b: 'u16', 0x3c: 'u8', 0x3d: 'u16', 0x3e: 'u32'}

class Module:
    def __init__(m, data, pre):
        m.pre = pre; m.types = []; m.imports = []; m.funcs = []; m.globals = []; m.exports = []; m.elems = []; m.data = []; m.code = []; m.table = 0; m.start = None
        r = Bin(data); assert r.take(8) == b'\0asm\1\0\0\0'
        while r.p < len(data):
            sec = r.byte(); size = r.u(); end = r.p + size
            if sec == 1:
                for _ in range(r.u()):
                    assert r.byte() == 0x60
                    a = ''.join(T[x] for x in r.take(r.u())); b = ''.join(T[x] for x in r.take(r.u())); assert len(b) < 2
                    m.types.append((a, b))
            elif sec == 2:
                for _ in range(r.u()):
                    mod, name, kind = r.name(), r.name(), r.byte(); assert kind == 0, '只支持导入函数'
                    m.imports.append((mod, name, r.u()))
            elif sec == 3: m.funcs = [r.u() for _ in range(r.u())]
            elif sec == 4:
                assert r.u() == 1 and r.byte() == 0x70
                f = r.byte(); m.table = r.u(); f and r.u()
            elif sec == 5:
                assert r.u() == 1
                f = r.byte(); m.pages = r.u(); m.most = r.u() if f & 1 else 65536
            elif sec == 6:
                for _ in range(r.u()): t = T[r.byte()]; r.byte(); m.globals.append((t, m.const(r)))
            elif sec == 7:
                for _ in range(r.u()): n = r.name(); m.exports.append((n, r.byte(), r.u()))
            elif sec == 8: m.start = r.u()
            elif sec == 9:
                for _ in range(r.u()):
                    assert r.u() == 0; at = int(m.const(r)); m.elems.append((at, [r.u() for _ in range(r.u())]))
            elif sec == 11:
                for _ in range(r.u()):
                    k = r.u(); assert k in (0, 1); at = int(m.const(r)) if k == 0 else None
                    m.data.append((at, r.take(r.u())))
            elif sec == 10:
                for _ in range(r.u()): n = r.u(); m.code.append((r.p, n)); r.p += n
            r.p = end
        m.bin = data
        # 结构一样的类型合并成一个编号，间接调用时比较它
        seen = {}; m.sig = [seen.setdefault(t, len(seen) + 1) for t in m.types]
    def const(m, r):
        o = r.byte()
        if o == 0x41: v = str(r.s() & 0xffffffff)
        elif o == 0x42: v = str(r.s() & 0xffffffffffffffff)
        elif o == 0x43: v = fl(struct.unpack('<I', r.take(4))[0], 32)
        elif o == 0x44: v = fl(struct.unpack('<Q', r.take(8))[0], 64)
        else: raise SystemExit(f'初值不认识 {o:#x}')
        assert r.byte() == 0x0b
        return v
    def typeof(m, f): n = len(m.imports); return m.types[m.imports[f][2] if f < n else m.funcs[f - n]]
    def proto(m, f):
        a, b = m.typeof(f)
        return f"{C[b] if b else 'void'} {m.pre}{f}({','.join(C[x] for x in a) or 'void'})"

def fl(bits, w):
    if w == 32:
        v = struct.unpack('<f', struct.pack('<I', bits))[0]
        return v.hex() + 'f' if v == v and abs(v) != float('inf') else f'i2f({bits}u)'
    v = struct.unpack('<d', struct.pack('<Q', bits))[0]
    return v.hex() if v == v and abs(v) != float('inf') else f'l2d({bits}ull)'

def func(m, k, used):
    n = len(m.imports); f = k + n; at, size = m.code[k]; r = Bin(m.bin); r.p = at; end = at + size; pre = m.pre
    a, ret = m.typeof(f); loc = list(a)
    for _ in range(r.u()): c = r.u(); loc += [T[r.byte()]] * c
    out = []; w = out.append; st = []; slots = set(); calls = False; labels = 0
    def push(t, e):
        v = f's{len(st)}{t}'; slots.add(v); w(f'{v}={e};'); st.append(v)
    ctl = [['f', 0, 0, ret, False]]      # 种类、标号、进来时栈的高度、结果类型、有没有跳到这里
    def go(d):
        c = ctl[-1 - d]
        if c[0] == 'f': return f'return {st[-1]};' if ret else 'return;'
        c[4] = True; s = ''
        if c[3] and c[0] != 'loop':
            v = f's{c[2]}{c[3]}'; slots.add(v)
            if st[-1] != v: s = f'{v}={st[-1]};'
        return s + f'goto L{c[1]};'
    dead = 0
    while r.p < end:
        o = r.byte()
        if dead:
            # 走不到的代码：只数层次
            if o in (2, 3, 4): r.s(); dead += 1; continue
            if o == 0x0b and dead > 1: dead -= 1; continue
            if not (dead == 1 and o in (5, 0x0b)):
                if o in LOAD or o in STORE or o == 0x11: r.u(); r.u()
                elif o in (0x0c, 0x0d, 0x10, 0x20, 0x21, 0x22, 0x23, 0x24, 0x3f, 0x40): r.u()
                elif o in (0x41, 0x42): r.s()
                elif o == 0x43: r.p += 4
                elif o == 0x44: r.p += 8
                elif o == 0x0e: [r.u() for _ in range(r.u() + 1)]
                elif o == 0xfc:
                    x = r.u()
                    if x in (8, 10): r.u(); r.u()
                    elif x in (9, 11): r.u()
                    elif x > 7: raise SystemExit(f'不认识的指令 fc {x}')
                elif o not in OPS and o not in (0, 1, 0x0f, 0x1a, 0x1b, 5, 0x0b): raise SystemExit(f'不认识的指令 {o:#x}')
                continue
        if o == 0x20: v = r.u(); push(loc[v], f'l{v}')
        elif o == 0x21: v = r.u(); w(f'l{v}={st.pop()};')
        elif o == 0x22: v = r.u(); w(f'l{v}={st[-1]};')
        elif o == 0x41: st.append(f'{r.s() & 0xffffffff}u')
        elif o == 0x42: st.append(f'{r.s() & 0xffffffffffffffff}ull')
        elif o in LOAD:
            r.u(); off = r.u(); t, c, cast = LOAD[o]; push(t, f'{cast}LD({c},{st.pop()},{off}ull)')
        elif o in STORE:
            r.u(); off = r.u(); v = st.pop(); w(f'ST({STORE[o]},{st.pop()},{off}ull,{v});')
        elif o in OPS:
            x, t, e = OPS[o]
            if len(x) == 1: push(t, e % st.pop())
            else: v = st.pop(); push(t, e % (st.pop(), v))
        elif o == 0x10:
            v = r.u(); x, b = m.typeof(v); used.add(v); calls = True
            args = st[len(st) - len(x):]; del st[len(st) - len(x):]
            e = f"{pre}{v}({','.join(args)})"
            push(b, e) if b else w(e + ';')
        elif o == 0x11:
            y = r.u(); assert r.u() == 0; x, b = m.types[y]; calls = True; i = st.pop()
            args = st[len(st) - len(x):]; del st[len(st) - len(x):]
            e = f"(({C[b] if b else 'void'}(*)({','.join(C[q] for q in x) or 'void'}))find({i},{m.sig[y]}))({','.join(args)})"
            push(b, e) if b else w(e + ';')
        elif o in (2, 3, 4):
            b = r.s(); assert b < 0; b = '' if b == -64 else T[b & 0x7f]
            labels += 1
            if o == 4: w(f'if({st.pop()}){{')
            # 栈里还没用的常量不受影响；变量的名字按高度来，里面不会改到下面的
            if o == 3: w(f'L{labels}:;')
            ctl.append([{2: 'block', 3: 'loop', 4: 'if'}[o], labels, len(st), b, False])
        elif o == 5 or o == 0x0b:
            c = ctl[-1]
            if not dead and c[3] and c[0] != 'f':
                v = f's{c[2]}{c[3]}'; slots.add(v)
                if st[-1] != v: w(f'{v}={st[-1]};')
            if o == 5:
                c[0] = 'else'; w('}else{'); del st[c[2]:]; dead = 0; continue
            ctl.pop()
            if c[0] == 'f':
                if not dead and ret: w(f'return {st[-1]};')
                break
            if c[0] in ('if', 'else'): w('}')
            if c[4] and c[0] != 'loop': w(f'L{c[1]}:;')
            del st[c[2]:]
            if c[3]: v = f's{c[2]}{c[3]}'; slots.add(v); st.append(v)
            # 只有前面走得到、或者有跳转过来，后面的才走得到；多翻一点没关系，clang 会去掉
            dead = 0
        elif o == 0x0c: w(go(r.u())); dead = 1
        elif o == 0x0d: x = st.pop(); w(f'if({x}){{{go(r.u())}}}')
        elif o == 0x0e:
            x = st.pop(); ts = [r.u() for _ in range(r.u())]; d = r.u()
            w(f'switch({x}){{' + ''.join(f'case {i}:{go(q)}' for i, q in enumerate(ts) if q != d) + f'default:{go(d)}}}'); dead = 1
        elif o == 0x0f: w(f'return {st[-1]};' if ret else 'return;'); dead = 1
        elif o == 0x00: w('trap(1);'); dead = 1
        elif o == 0x01: pass
        elif o == 0x1a: st.pop()
        elif o == 0x1b:
            x = st.pop(); q = st.pop(); p = st.pop()
            # 类型看变量名的结尾；两个都是常量时看写法
            t = p[-1] if p[0] == 's' else q[-1] if q[0] == 's' else kind(p); push(t, f'({x})?({p}):({q})')
        elif o == 0x23: v = r.u(); push(m.globals[v][0], f'{pre}g{v}')
        elif o == 0x24: v = r.u(); w(f'{pre}g{v}={st.pop()};')
        elif o == 0x43: st.append(fl(struct.unpack('<I', r.take(4))[0], 32))
        elif o == 0x44: st.append(fl(struct.unpack('<Q', r.take(8))[0], 64))
        elif o == 0x3f: r.u(); push('i', f'{pre}pages')
        elif o == 0x40: r.u(); push('i', f'{pre}grow({st.pop()})'); calls = True
        elif o == 0xfc:
            x = r.u()
            if x in (10, 11): z = st.pop(); y = st.pop(); d = st.pop()
            if x < 8: a_, t, e = OPS[(0xfc, x)]; push(t, e % st.pop())
            elif x == 10: r.u(); r.u(); w(f'memmove(m+({d}),m+({y}),{z});')
            elif x == 11: r.u(); w(f'memset(m+({d}),(int)({y}),{z});')
            else: raise SystemExit(f'不认识的指令 fc {x}')
        else: raise SystemExit(f'不认识的指令 {o:#x}')
    head = f"{C[ret] if ret else 'void'} {pre}{f}({','.join(f'{C[t]} l{i}' for i, t in enumerate(a)) or 'void'}){{"
    d = {}
    for i in range(len(a), len(loc)): d.setdefault(loc[i], []).append(f'l{i}=0')
    for s in sorted(slots): d.setdefault(s[-1], []).append(s)
    return head + ('DEEP;' if calls else '') + 'u8*const m=' + pre + 'mem;(void)m;' + ''.join(f"{C[t]} {','.join(v)};" for t, v in d.items()) + '\n' + '\n'.join(out) + '\n}\n'

def kind(e):
    if e.endswith('ull'): return 'l'
    if e.endswith('ull)'): return 'd'
    if e.endswith('u)'): return 'f'
    if e.endswith('u'): return 'i'
    return 'f' if e.endswith('f') else 'd'

def shard(a):
    m, i, lo, hi, out = a; used = set()
    body = [func(m, k, used) for k in range(lo, hi)]
    n = len(m.imports)
    with open(f'{out}/{m.pre}_{i}.c', 'w') as f:
        f.write(f'#define PRE(x) {m.pre}##x\n#include "rt.h"\n')
        f.write(''.join(f'extern {C[t]} {m.pre}g{k};\n' for k, (t, _) in enumerate(m.globals)))
        f.write(''.join(m.proto(v) + ';\n' for v in sorted(used | set(range(lo + n, hi + n)))))
        f.writelines(body)

def main():
    src, pre, out = sys.argv[1:4]; parts = int(sys.argv[4]) if len(sys.argv) > 4 else 1
    m = Module(open(src, 'rb').read(), pre); n = len(m.imports)
    if len(sys.argv) > 5: b = open(sys.argv[5], 'rb').read(); m.pages = len(b) >> 16; m.data = [(0, b.rstrip(b'\0'))]
    total = sum(s for _, s in m.code); cuts = [0]; got = 0
    for k, (_, s) in enumerate(m.code):
        got += s
        if got >= total * len(cuts) / parts and len(cuts) < parts: cuts.append(k + 1)
    cuts.append(len(m.code))
    jobs = [(m, i, cuts[i], cuts[i + 1], out) for i in range(len(cuts) - 1)]
    with Pool(min(len(jobs), os.cpu_count() or 4)) as p: p.map(shard, jobs, 1)
    # 初始数据：挨着放进一个文件，编译时整块嵌进去
    blob = b''.join(d for _, d in m.data); open(f'{out}/{pre}_data.bin', 'wb').write(blob)
    tab = [0] * m.table
    for at, fs in m.elems: tab[at:at + len(fs)] = fs
    with open(f'{out}/{pre}_env.c', 'w') as f:
        w = f.write
        w(f'#define PRE(x) {pre}##x\n#include "rt.h"\n#define TABLE {m.table}\n#define PAGES {m.pages}\n#define MOST {m.most}\n')
        w(''.join(f'{C[t]} {pre}g{k};\n' for k, (t, _) in enumerate(m.globals)))
        w(''.join(m.proto(v) + ';\n' for v in sorted(set(x for x in tab if x) | set(e[2] for e in m.exports if e[1] == 0) | set(range(n)))))
        for i, (_, _, y) in enumerate(m.imports):
            a, b = m.types[y]; put = {'i': '(u64)l%d', 'l': 'l%d', 'f': '(u64)f2i(l%d)', 'd': 'd2l(l%d)'}; get = {'i': '(u32)v', 'l': 'v', 'f': 'i2f((u32)v)', 'd': 'l2d(v)'}
            w(f"{C[b] if b else 'void'} {pre}{i}({','.join(f'{C[t]} l{k}' for k, t in enumerate(a)) or 'void'}){{u64 a[]={{{','.join(put[t] % k for k, t in enumerate(a)) or '0'}}},v=host({pre}id,{i},a);if(stopped)trap(9);" + (f'return {get[b]};' if b else '(void)v;') + '}\n')
        w(f"const char*const {pre}names[]={{{','.join(f'{chr(34)}{a}.{b}{chr(34)}' for a, b, _ in m.imports)},0}};\n")
        w(f"const Entry {pre}table[TABLE]={{{','.join(f'{{(void*){pre}{x},{m.sig[(m.imports[x][2] if x < n else m.funcs[x - n])]}}}' if x else '{0,0}' for x in tab)}}};\n")
        w('static void fill(void){' + ''.join(f'{pre}g{k}={v}{ {"i": "u", "l": "ull"}.get(t, "") };' for k, (t, v) in enumerate(m.globals)))
        at = 0
        for to, d in m.data:
            assert to is not None, '不支持 passive 数据'
            w(f'memmove({pre}mem+{to}u,{pre}data+{at},{len(d)});'); at += len(d)
        w('}\n')
        for name, k, v in m.exports:
            if k: continue
            a, b = m.typeof(v); get = {'i': '(u32)a[%d]', 'l': 'a[%d]', 'f': 'i2f((u32)a[%d])', 'd': 'l2d(a[%d])'}; put = {'i': '(u64)', 'l': '', 'f': '(u64)f2i', 'd': 'd2l'}
            e = f"{pre}{v}({','.join(get[t] % i for i, t in enumerate(a))})"
            w(f"static void in_{name}(u64*a){{(void)a;{f'a[0]={put[b]}({e})' if b else e};}}\nEXPORT int {pre}_{name.lstrip('_')}(u64*a){{return enter(in_{name},a);}}\n")
        w('#include "env.h"\n')
        w(f'__asm__(".section .rdata,\\"dr\\"\\n.globl {pre}data\\n.balign 16\\n{pre}data:\\n.incbin \\"{pre}_data.bin\\"\\n");\n')
    print(f'{pre}：{len(m.code)} 个函数，{len(cuts) - 1} 份')

if __name__ == '__main__': main()
