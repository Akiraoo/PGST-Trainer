// PUKEY GODDESS SHOT TRICK - 單檔修改器
// 依據 bbfox 的 CE 表 (2026/12/11 版) 與實測找到的手牌結構製作
#define WIN32_LEAN_AND_MEAN
#define _WIN32_WINNT 0x0601   // Windows 7 以上（SetProcessDPIAware）
#include <windows.h>
#include <tlhelp32.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include "blobs.h"
#include <stdarg.h>

// ---------------- log 輸出 ----------------
// 這是 GUI 程式（-mwindows），雙擊執行時沒有主控台，log 直接丟掉。
// 從 cmd / PowerShell 執行時：
//   - 輸出被導向（> log.txt 或 | 管線）→ 寫 UTF-8 到那個檔案/管線
//   - 否則附加到父行程的主控台（AttachConsole），用 WriteConsoleW 寫中文
static HANDLE logH;
static int logIsCon;
static void initLog(void) {
    HANDLE h = GetStdHandle(STD_OUTPUT_HANDLE);
    DWORD t = (h && h != INVALID_HANDLE_VALUE) ? GetFileType(h) : FILE_TYPE_UNKNOWN;
    if (t == FILE_TYPE_DISK || t == FILE_TYPE_PIPE) { logH = h; logIsCon = 0; return; }
    if (AttachConsole(ATTACH_PARENT_PROCESS)) {
        h = CreateFileW(L"CONOUT$", GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE,
                        NULL, OPEN_EXISTING, 0, NULL);
        if (h != INVALID_HANDLE_VALUE) { logH = h; logIsCon = 1; }
    }
}
static int uprintf(const char *fmt, ...) {
    char buf[4096]; wchar_t wbuf[4096];
    va_list ap; va_start(ap, fmt);
    int n = vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    if (!logH) return n;
    DWORD w;
    if (logIsCon) {
        int wn = MultiByteToWideChar(CP_UTF8, 0, buf, -1, wbuf, 4096);
        WriteConsoleW(logH, wbuf, wn > 0 ? wn - 1 : 0, &w, NULL);
    } else {
        WriteFile(logH, buf, (DWORD)strlen(buf), &w, NULL);
    }
    return n;
}
#define printf uprintf

#define PROC_NAME "PUKEY_GODDESS_SHOT_TRICK-Win64-Shipping.exe"
#define DEFAULT_MGR_VT_OFF 0x790C350ULL

typedef uint64_t u64;
typedef int32_t i32;

static HANDLE hProc;
static DWORD pid;
static u64 modBase, modSize;
static unsigned char *modImg;      // 模組映像副本 (AOB 用)
static CRITICAL_SECTION cs;

// ---------------- 基本讀寫 ----------------
static int rd(u64 a, void *buf, size_t n) {
    SIZE_T got = 0;
    if (a < 0x10000) return 0;
    return ReadProcessMemory(hProc, (LPCVOID)a, buf, n, &got) && got == n;
}
static u64 rq(u64 a) { u64 v = 0; return rd(a, &v, 8) ? v : 0; }
static int ri(u64 a, i32 *out) { return rd(a, out, 4); }
static i32 ri0(u64 a) { i32 v = 0; rd(a, &v, 4); return v; }
static unsigned char rb(u64 a) { unsigned char v = 0; rd(a, &v, 1); return v; }
static int wr(u64 a, const void *buf, size_t n) {
    SIZE_T w = 0;
    return WriteProcessMemory(hProc, (LPVOID)a, buf, n, &w) && w == n;
}
static int wq(u64 a, u64 v) { return wr(a, &v, 8); }
static int wi(u64 a, i32 v) { return wr(a, &v, 4); }

static int okPtr(u64 p) { return p > 0x10000 && p < 0x7FFFFFFFFFFFULL && (p % 8) == 0; }
static int inMod(u64 p) { return p >= modBase && p < modBase + modSize; }
static int isObj(u64 p) { return okPtr(p) && inMod(rq(p)); }

// ---------------- 行程 / 模組 ----------------
// 回傳 1 = 成功；0 = 還沒有遊戲行程；-1 = 打不開行程（權限）；-2 = 模組清單還沒準備好（可重試）
static int attach(void) {
    PROCESSENTRY32 pe; memset(&pe, 0, sizeof(pe)); pe.dwSize = sizeof(pe);
    HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (snap == INVALID_HANDLE_VALUE) return 0;
    DWORD found = 0;
    if (Process32First(snap, &pe)) do {
        if (_stricmp(pe.szExeFile, PROC_NAME) == 0) { found = pe.th32ProcessID; break; }
    } while (Process32Next(snap, &pe));
    CloseHandle(snap);
    if (hProc && found != pid) { CloseHandle(hProc); hProc = NULL; }   // 遊戲重開或關掉了
    pid = found;
    if (!pid) return 0;
    if (!hProc) hProc = OpenProcess(PROCESS_ALL_ACCESS, FALSE, pid);
    if (!hProc) return -1;
    MODULEENTRY32 me; memset(&me, 0, sizeof(me)); me.dwSize = sizeof(me);
    modBase = 0;
    snap = CreateToolhelp32Snapshot(TH32CS_SNAPMODULE | TH32CS_SNAPMODULE32, pid);
    if (snap == INVALID_HANDLE_VALUE) return -2;   // 剛啟動的行程常常會這樣，稍後再試
    if (Module32First(snap, &me)) do {
        if (_stricmp(me.szModule, PROC_NAME) == 0) {
            modBase = (u64)me.modBaseAddr; modSize = me.modBaseSize; break;
        }
    } while (Module32Next(snap, &me));
    CloseHandle(snap);
    if (!modBase) return -2;
    modImg = (unsigned char *)calloc(1, modSize);
    for (u64 off = 0; off < modSize; off += 0x1000) {
        SIZE_T got;
        ReadProcessMemory(hProc, (LPCVOID)(modBase + off), modImg + off, 0x1000, &got);
    }
    return 1;
}

// AOB: "48 8B 1D ?? ..." → 模組內的位址 (0 = 沒找到)
static u64 aob(const char *sig) {
    int pat[128], n = 0;
    const char *p = sig;
    while (*p) {
        while (*p == ' ') p++;
        if (!*p) break;
        if (p[0] == '?') { pat[n++] = -1; p += (p[1] == '?') ? 2 : 1; }
        else { pat[n++] = (int)strtol(p, NULL, 16); p += 2; }
    }
    for (u64 i = 0; i + n <= modSize; i++) {
        int k;
        for (k = 0; k < n; k++) if (pat[k] >= 0 && modImg[i + k] != pat[k]) break;
        if (k == n) return modBase + i;
    }
    return 0;
}

// ---------------- 記憶體掃描 (可寫入的私有記憶體，8 位元組對齊) ----------------
typedef int (*scan_cb)(u64 addr, u64 val, void *ctx);   // 回傳非 0 = 停止
static void scanMem(u64 lo, u64 hi, scan_cb cb, void *ctx) {
    MEMORY_BASIC_INFORMATION mbi;
    u64 a = 0x10000;
    static unsigned char buf[1 << 20];
    while (a < 0x7FFFFFFFFFFFULL && VirtualQueryEx(hProc, (LPCVOID)a, &mbi, sizeof(mbi))) {
        u64 base = (u64)mbi.BaseAddress, size = mbi.RegionSize;
        int good = mbi.State == MEM_COMMIT && !(mbi.Protect & PAGE_GUARD) &&
                   (mbi.Protect & (PAGE_READWRITE | PAGE_EXECUTE_READWRITE)) && mbi.Type == MEM_PRIVATE;
        if (good) {
            for (u64 off = 0; off < size; off += sizeof(buf)) {
                size_t n = (size_t)((size - off) < sizeof(buf) ? (size - off) : sizeof(buf));
                SIZE_T got = 0;
                if (!ReadProcessMemory(hProc, (LPCVOID)(base + off), buf, n, &got)) continue;
                for (size_t i = 0; i + 8 <= got; i += 8) {
                    u64 v = *(u64 *)(buf + i);
                    if (v >= lo && v <= hi && cb(base + off + i, v, ctx)) return;
                }
            }
        }
        a = base + size;
    }
}

// ---------------- 掛鉤 (code cave) ----------------
typedef struct {
    const char *name, *sig;
    const unsigned char *orig; int len;
    const unsigned char *blob; int blobLen; int retOff;
    u64 inject, cave;
} Hook;

static const unsigned char ALC_ORIG[18] = {0x42,0x8D,0x0C,0x28,0x41,0x8B,0xC6,0x85,0xC9,0x0F,0x4F,0xC1,0x8B,0x8E,0x2C,0x01,0x00,0x00};
static const unsigned char SUB_ORIG[16] = {0x4C,0x03,0xC8,0x4C,0x89,0x4A,0x20,0x8B,0x81,0x38,0x02,0x00,0x00,0x41,0x89,0x00};

static Hook hkAlc = { "醉酒值", "?? 8D ?? 28 ?? 8B ?? 85 ?? 0F 4F ?? 8B ?? 2C 01 00 00",
                      ALC_ORIG, 18, ALC_BLOB, sizeof(ALC_BLOB), ALC_RET, 0, 0 };
static Hook hkSub = { "進度/蠟燭", "?? 03 ?? ?? 89 ?? 20 8B ?? 38 02 00 00 ?? 89 ??",
                      SUB_ORIG, 16, SUB_BLOB, sizeof(SUB_BLOB), SUB_RET, 0, 0 };

static void tmpPath(char *out, const char *name) {
    char t[MAX_PATH]; GetTempPathA(MAX_PATH, t);
    snprintf(out, MAX_PATH, "%s%s", t, name);
}

static int writeCode(u64 a, const void *b, int n) {
    DWORD old;
    if (!VirtualProtectEx(hProc, (LPVOID)a, n, PAGE_EXECUTE_READWRITE, &old)) return 0;
    int ok = wr(a, b, n);
    VirtualProtectEx(hProc, (LPVOID)a, n, old, &old);
    FlushInstructionCache(hProc, (LPCVOID)a, n);
    return ok;
}

static int installHook(Hook *h) {
    char path[MAX_PATH], fn[64];
    snprintf(fn, sizeof(fn), "pukey_trainer_%s.txt", h == &hkAlc ? "alc" : "sub");
    tmpPath(path, fn);
    u64 at = aob(h->sig);
    if (at) {
        if (memcmp(modImg + (at - modBase), h->orig, h->len) != 0) return 0;  // 遊戲改版
    } else {
        // 上次修改器沒正常關閉 → 掛鉤還在，接回去用
        FILE *f = fopen(path, "r");
        unsigned long long rva = 0;
        if (f) { if (fscanf(f, "%I64x", &rva) != 1) rva = 0; fclose(f); }
        if (!rva) return 0;
        unsigned char cur[14];
        if (!rd(modBase + rva, cur, 14) || cur[0] != 0xFF || cur[1] != 0x25) return 0;
        h->inject = modBase + rva;
        h->cave = rq(h->inject + 6);
        return h->cave != 0;
    }
    u64 cave = (u64)VirtualAllocEx(hProc, NULL, 0x1000, MEM_COMMIT | MEM_RESERVE, PAGE_EXECUTE_READWRITE);
    if (!cave) return 0;
    unsigned char blob[256];
    memcpy(blob, h->blob, h->blobLen);
    *(u64 *)(blob + h->retOff) = at + h->len;
    if (!wr(cave, blob, h->blobLen)) return 0;
    unsigned char patch[32];
    memset(patch, 0x90, sizeof(patch));
    patch[0] = 0xFF; patch[1] = 0x25; memset(patch + 2, 0, 4);
    *(u64 *)(patch + 6) = cave;
    if (!writeCode(at, patch, h->len)) return 0;
    h->inject = at; h->cave = cave;
    FILE *f = fopen(path, "w");
    if (f) { fprintf(f, "%I64x", (unsigned long long)(at - modBase)); fclose(f); }
    return 1;
}

static void removeHook(Hook *h) {
    if (h->inject) writeCode(h->inject, h->orig, h->len);   // cave 留著不釋放，避免執行中被拔掉
    h->inject = 0;
}

// 只還原一次（主選單的「0 離開」和關視窗的處理常式都可能呼叫）
static volatile LONG restored;
static volatile int running = 1;
static void restoreAll(void) {
    if (InterlockedExchange(&restored, 1)) return;
    running = 0;
    removeHook(&hkAlc);
    removeHook(&hkSub);
}

// 按 X 關視窗、Ctrl+C、登出/關機時也還原遊戲程式碼。
// 不拿 cs 鎖：worker 可能正在掃記憶體，關視窗只有約 5 秒可以處理；
// 而且 worker 不會寫注入點，所以這裡不需要鎖。
static BOOL WINAPI ctrlHandler(DWORD type) {
    switch (type) {
    case CTRL_C_EVENT: case CTRL_BREAK_EVENT:
        restoreAll(); ExitProcess(0);
    case CTRL_CLOSE_EVENT: case CTRL_LOGOFF_EVENT: case CTRL_SHUTDOWN_EVENT:
        restoreAll(); return TRUE;
    }
    return FALSE;
}

// ---------------- 遊戲物件 ----------------
static u64 gworldAddr;

static u64 getDS(void) {
    if (!gworldAddr) return 0;
    u64 w = rq(gworldAddr);
    u64 gs = w ? rq(w + 0x1B0) : 0;
    u64 pa = gs ? rq(gs + 0x2C0) : 0;
    u64 ps = pa ? rq(pa) : 0;
    u64 pawn = ps ? rq(ps + 0x320) : 0;
    u64 ds = pawn ? rq(pawn + 0x340) : 0;
    return isObj(ds) ? ds : 0;
}

static int tarr(u64 p, u64 *data, i32 *num) {
    i32 n, m;
    *data = rq(p);
    if (!ri(p + 8, &n) || !ri(p + 12, &m)) return 0;
    if (n < 0 || n > m || m > 256 || (n > 0 && !okPtr(*data))) return 0;
    *num = n;
    return 1;
}

#define MAXDECK 32   // 牌組（+2F0）張數上限。2026/12/12 實測解鎖後有 9 張，原本的 8 太小

static int validMgr(u64 m, int strict) {
    if (!isObj(m)) return 0;
    u64 dd, hd; i32 dn, hn;
    if (!tarr(m + 0x2F0, &dd, &dn) || !tarr(m + 0x300, &hd, &hn)) return 0;
    if (dn < 1 || dn > MAXDECK || hn > 64) return 0;   // 牌組 = 已解鎖的詭計卡，遊戲共 18 種
    if (strict && hn < 1) return 0;
    u64 c0 = rq(dd);
    if (!isObj(c0)) return 0;
    u64 cls = rq(c0 + 0x10);
    int nonzero = 0;
    for (int i = 0; i < dn; i++) {
        u64 c = rq(dd + i * 8);
        if (!isObj(c) || rq(c + 0x10) != cls) return 0;
        i32 id = ri0(c + 0x34);
        if (id < 0 || id >= 1000) return 0;
        if (id) nonzero = 1;
    }
    if (strict && !nonzero) return 0;
    for (int i = 0; i < hn && i < 8; i++) {
        u64 c = rq(hd + i * 8);
        if (!isObj(c) || rq(c + 0x10) != cls) return 0;
        i32 id = ri0(c + 0x34);
        if (id < 0 || id >= 1000) return 0;
    }
    return 1;
}

static u64 mgrVtOff = DEFAULT_MGR_VT_OFF;
static u64 mgrCache;
static DWORD mgrLastFail;

typedef struct { u64 found; } FindCtx;
static int cbMgrVt(u64 addr, u64 val, void *ctx) {
    (void)val;
    if (validMgr(addr, 1)) { ((FindCtx *)ctx)->found = addr; return 1; }
    return 0;
}

static u64 getMgr(int allowScan) {
    if (mgrCache && validMgr(mgrCache, 0)) return mgrCache;
    mgrCache = 0;
    u64 ds = getDS();
    if (!ds) return 0;
    u64 m = rq(ds + 0x5C8);
    if (validMgr(m, 1)) { mgrCache = m; return m; }
    if (!allowScan || GetTickCount() - mgrLastFail < 5000) return 0;
    FindCtx c = { 0 };
    u64 vt = modBase + mgrVtOff;
    scanMem(vt, vt, cbMgrVt, &c);
    if (!c.found) { mgrLastFail = GetTickCount(); return 0; }
    mgrCache = c.found;
    return c.found;
}

// ---- 卡片目錄 ----
#define MAXCAT 64
static struct { i32 id; u64 obj; } cat[MAXCAT];
static int catN;
static u64 catClass;

// 詭計卡名稱（繁體中文，2026/12/12 從遊戲的翻譯表 DA_LocalizeTextData_Trick 傾印）
// 來源：reference/dump_card_names4.lua → card_names_dump4.txt
static const char *cardName(i32 id) {
    switch (id) {
    case 1:   return "檢查";
    case 2:   return "雙手";
    case 3:   return "醒酒";
    case 4:   return "惡魔的祝福";
    case 5:   return "錯亂之鐘";
    case 6:   return "突破";
    case 7:   return "禁藥";
    case 8:   return "天堂地獄";
    case 9:   return "嘔吐之吻";
    case 10:  return "重置槍擊";
    case 101: return "惡魔肝臟Lv1";
    case 102: return "惡魔肝臟Lv2";
    case 103: return "惡魔肝臟Lv3";
    case 104: return "惡魔肝臟MAX";
    case 201: return "惡醉Lv1";
    case 202: return "惡醉Lv2";
    case 203: return "惡醉Lv3";
    case 204: return "惡醉MAX";
    }
    return "?";
}

// tdVt：牌組裡真卡的 ItemName ITextData vtable。
// 已被釋放、記憶體被重用的「假卡」(+10 剛好等於 Class) 這個值會不一樣，藉此排除。
typedef struct { u64 hand[64]; int hn; u64 deck[MAXDECK]; int dn; u64 tdVt; } CatCtx;
static int cbCat(u64 addr, u64 val, void *vctx) {
    (void)val;
    CatCtx *c = (CatCtx *)vctx;
    u64 o = addr - 0x10;
    if (!isObj(o)) return 0;
    if (c->tdVt && rq(rq(o + 0x38)) != c->tdVt) return 0;
    for (int i = 0; i < c->hn; i++) if (c->hand[i] == o) return 0;
    i32 id = ri0(o + 0x34);
    if (id < 0 || id >= 1000) return 0;
    int pref = 0;
    for (int i = 0; i < c->dn; i++) if (c->deck[i] == o) pref = 1;
    for (int i = 0; i < catN; i++) if (cat[i].id == id) { if (pref) cat[i].obj = o; return 0; }
    if (catN < MAXCAT) { cat[catN].id = id; cat[catN].obj = o; catN++; }
    return 0;
}

static void buildCatalog(u64 mgr) {
    CatCtx c; memset(&c, 0, sizeof(c));
    u64 hd, dd; i32 hn, dn;
    catN = 0;
    if (!tarr(mgr + 0x300, &hd, &hn) || !tarr(mgr + 0x2F0, &dd, &dn) || dn < 1) return;
    for (int i = 0; i < hn && i < 64; i++) c.hand[c.hn++] = rq(hd + i * 8);
    for (int i = 0; i < dn && i < MAXDECK; i++) c.deck[c.dn++] = rq(dd + i * 8);
    u64 cls = rq(rq(dd) + 0x10);
    u64 tv = rq(rq(rq(dd) + 0x38));
    c.tdVt = inMod(tv) ? tv : 0;
    catN = 0; catClass = cls;
    scanMem(cls, cls, cbCat, &c);
    // 依 ID 排序
    for (int i = 0; i < catN; i++) for (int j = i + 1; j < catN; j++)
        if (cat[j].id < cat[i].id) { i32 t = cat[i].id; u64 o = cat[i].obj;
            cat[i] = cat[j]; cat[j].id = t; cat[j].obj = o; }
}

static DWORD catLastBuild;
static int catBuilt;

static void rebuildCatalog(u64 mgr) {
    buildCatalog(mgr);
    catLastBuild = GetTickCount(); catBuilt = 1;
}
static int catHas(i32 id) {
    for (int i = 0; i < catN; i++) if (cat[i].id == id) return 1;
    return 0;
}

// 重建目錄要掃整個記憶體，所以要節流：
//   目錄裡的物件失效了，或目錄是空的 → 最多 5 秒重建一次
//   目錄正常，只是沒有這個 ID → 最多 60 秒重建一次（遊戲可能之後才載入這張卡）
static u64 catLookup(u64 mgr, i32 id) {
    int stale = 0;
    for (int i = 0; i < catN; i++) if (cat[i].id == id) {
        if (isObj(cat[i].obj) && ri0(cat[i].obj + 0x34) == id) return cat[i].obj;
        stale = 1;
    }
    DWORD wait = (stale || catN == 0) ? 5000 : 60000;
    if (catBuilt && GetTickCount() - catLastBuild < wait) return 0;
    rebuildCatalog(mgr);
    for (int i = 0; i < catN; i++)
        if (cat[i].id == id && isObj(cat[i].obj) && ri0(cat[i].obj + 0x34) == id) return cat[i].obj;
    return 0;
}

// ---------------- 功能狀態 ----------------
static volatile int autoOn;
static i32 autoIds[16]; static int autoN;
static volatile int lpLock; static i32 lpValue;

static u64 getSubsys(void) {
    if (!hkSub.cave) return 0;
    u64 s = rq(hkSub.cave + SUB_PTR);
    return isObj(s) ? s : 0;
}
static u64 getOpp(void) {
    if (!hkAlc.cave) return 0;
    u64 o = rq(hkAlc.cave + ALC_OTHER);
    if (!isObj(o)) return 0;
    i32 mx = ri0(o + 0x12C);
    return (mx > 0 && mx < 100000) ? o : 0;
}

static void setLP(i32 v) {
    u64 s = getSubsys();
    if (!s) return;
    if (ri0(s + 0x248) < v) wi(s + 0x248, v);
    wi(s + 0x244, v);
    u64 sd = rq(s + 0x3D8);
    if (isObj(sd)) wi(sd + 0x1C8, v);
}

static DWORD WINAPI worker(LPVOID p) {
    (void)p;
    while (running) {
        EnterCriticalSection(&cs);
        u64 ds = getDS();
        if (hkAlc.cave) wq(hkAlc.cave + ALC_PLAYER, ds);
        if (lpLock && getSubsys() && ri0(getSubsys() + 0x244) != lpValue) setLP(lpValue);
        if (autoOn && autoN > 0) {
            u64 mgr = getMgr(1);
            u64 hd; i32 hn;
            if (mgr && tarr(mgr + 0x300, &hd, &hn)) {
                for (int i = 0; i < hn; i++) {
                    i32 want = autoIds[i % autoN];
                    u64 t = catLookup(mgr, want);
                    u64 cur = rq(hd + i * 8);
                    if (t && isObj(cur) && cur != t) wq(hd + i * 8, t);
                }
            }
        }
        LeaveCriticalSection(&cs);
        Sleep(400);
    }
    return 0;
}

// ---------------- 介面（Win32 GUI） ----------------
// 執行緒分工：
//   UI 執行緒   ：視窗、每 500ms 更新狀態（用 TryEnterCriticalSection，worker 在掃記憶體時就跳過，不會卡住畫面）
//   init 執行緒 ：等遊戲啟動、AOB、裝掛鉤，完成後啟動 worker
//   action 執行緒：按鈕的動作（可能要掃記憶體好幾秒），一次只跑一個
//   worker      ：原本的 400ms 迴圈（寫玩家 DS、鎖蠟燭、自動手牌）

enum {
    ID_STATUS = 100, ID_ALC_E, ID_ALC_SET, ID_MAX_SET, ID_MODE,
    ID_OPP_E, ID_OPP_SET, ID_LP_E, ID_LP_SET, ID_LP_LOCK,
    ID_COIN_E, ID_COIN_SET, ID_LV_E, ID_LV_SET, ID_XP_E, ID_XP_SET, ID_SUPER_E, ID_SUPER_SET,
    ID_HAND, ID_SWAP_TO, ID_SWAP, ID_FIND, ID_AUTO_LIST, ID_AUTO_ON, ID_MSG
};
#define WM_APP_SAY (WM_APP + 1)
#define TIMER_STATUS 1

static const i32 ALL_IDS[] = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 101, 102, 103, 104, 201, 202, 203, 204 };
#define NALL ((int)(sizeof(ALL_IDS) / sizeof(ALL_IDS[0])))

static HWND hwndMain;
static HFONT hFont;
static int dpi = 96;
static volatile int gameReady;            // 已連上遊戲、掛鉤裝好
static volatile int gameGone;             // 遊戲已關閉
static const char *volatile gameMsg = "等待遊戲啟動…";

static int S(int x) { return MulDiv(x, dpi, 96); }

// UTF-8 → UTF-16（只在 UI 執行緒用，輪流用 8 個緩衝區）
static const wchar_t *W(const char *s) {
    static wchar_t b[8][2048]; static int k;
    wchar_t *o = b[k++ & 7];
    if (!MultiByteToWideChar(CP_UTF8, 0, s, -1, o, 2048)) o[0] = 0;
    return o;
}

// 訊息：寫 log，並顯示在視窗下方（任何執行緒都可以呼叫）
static void say(const char *fmt, ...) {
    char buf[1024];
    va_list ap; va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    SYSTEMTIME t; GetLocalTime(&t);
    printf("[%02d:%02d:%02d] %s\n", t.wHour, t.wMinute, t.wSecond, buf);
    if (hwndMain) {
        int n = MultiByteToWideChar(CP_UTF8, 0, buf, -1, NULL, 0);
        wchar_t *w = (wchar_t *)malloc(sizeof(wchar_t) * (n > 0 ? n : 1));
        if (w) {
            if (!MultiByteToWideChar(CP_UTF8, 0, buf, -1, w, n)) w[0] = 0;
            if (!PostMessageW(hwndMain, WM_APP_SAY, 0, (LPARAM)w)) free(w);
        }
    }
}

static const char *modeName(int m) { return m == 1 ? "只有我" : m == 2 ? "雙方" : "關"; }

// ---------------- 動作（action 執行緒） ----------------
enum { A_SET_ALC = 1, A_SET_MAX, A_MODE, A_SET_OPP, A_SET_LP, A_LP_LOCK, A_LP_UNLOCK,
       A_COIN, A_LEVEL, A_XP, A_SUPER, A_SWAP, A_FIND, A_AUTO_ON, A_AUTO_OFF };
typedef struct { int code; int v, hasV, idx; i32 ids[16]; int n; } Act;
static Act pend;
static volatile LONG busy;
static HANDLE actEv;

static u64 findMgr(void) {
    EnterCriticalSection(&cs);
    u64 m = getMgr(0);
    LeaveCriticalSection(&cs);
    if (m) return m;
    say("搜尋手牌位置中（幾秒鐘）…");
    EnterCriticalSection(&cs);
    mgrLastFail = 0;
    m = getMgr(1);
    LeaveCriticalSection(&cs);
    if (!m) say("找不到手牌。請確認在對決中、手上至少有一張詭計卡。");
    return m;
}

static void doAct(Act *a) {
    u64 ds;
    EnterCriticalSection(&cs); ds = getDS(); LeaveCriticalSection(&cs);
    switch (a->code) {
    case A_SET_ALC: case A_SET_MAX:
        if (!ds) { say("不在對決中"); break; }
        wi(ds + (a->code == A_SET_ALC ? 0x124 : 0x12C), a->v);
        say("%s設成 %d", a->code == A_SET_ALC ? "醉酒值" : "醉酒上限", a->v); break;
    case A_MODE: {
        if (!hkAlc.cave) { say("醉酒值掛鉤沒裝成功，無法使用"); break; }
        unsigned char b = (unsigned char)a->v; wr(hkAlc.cave + ALC_MODE, &b, 1);
        say("不會醉倒：%s", modeName(a->v)); break; }
    case A_SET_OPP: {
        u64 op = getOpp();
        if (!op || op == ds) { say("還沒抓到對手（等對手喝過一杯）"); break; }
        wi(op + 0x124, a->v); say("對手醉酒值設成 %d（對手下次喝酒時才會判定醉倒）", a->v); break; }
    case A_SET_LP:
        if (!getSubsys()) { say("還沒抓到進度資料，到會顯示金幣的畫面再試"); break; }
        EnterCriticalSection(&cs); setLP(a->v); if (lpLock) lpValue = a->v; LeaveCriticalSection(&cs);
        say("蠟燭設成 %d", a->v); break;
    case A_LP_LOCK: {
        u64 s = getSubsys();
        if (!s) { say("還沒抓到進度資料，到會顯示金幣的畫面再試"); break; }
        lpValue = a->hasV ? a->v : ri0(s + 0x244); lpLock = 1;
        say("蠟燭鎖定在 %d 根", lpValue); break; }
    case A_LP_UNLOCK: lpLock = 0; say("蠟燭鎖定：關"); break;
    case A_COIN: {
        u64 s = getSubsys();
        if (!s) { say("還沒抓到進度資料，到會顯示金幣的畫面再試"); break; }
        wi(s + 0x238, a->v);
        u64 sd = rq(s + 0x3D8); if (isObj(sd)) wi(sd + 0x1C4, a->v);
        say("金幣設成 %d", a->v); break; }
    case A_LEVEL: case A_XP: {
        u64 s = getSubsys();
        if (!s) { say("還沒抓到進度資料，到會顯示金幣的畫面再試"); break; }
        int lv = a->code == A_LEVEL;
        wi(s + (lv ? 0x24C : 0x250), a->v);                       // CurrentPlayerLevel / CurrentTotalXP
        u64 sd = rq(s + 0x3D8); if (isObj(sd)) wi(sd + (lv ? 0x1D0 : 0x1D4), a->v);   // SaveData PlayerLevel / TotalXP
        say("%s設成 %d", lv ? "等級" : "XP", a->v); break; }
    case A_SUPER:
        if (!ds) { say("不在對決中"); break; }
        if (hkAlc.cave) { unsigned char b = 0; wr(hkAlc.cave + ALC_MODE, &b, 1); }
        wi(ds + 0x124, ri0(ds + 0x12C) + a->v);
        say("醉酒值 = %d（上限 +%d，不會醉倒已關閉）。再喝一杯讓遊戲判定醉倒。", ri0(ds + 0x124), a->v); break;
    case A_FIND: {
        EnterCriticalSection(&cs); mgrCache = 0; LeaveCriticalSection(&cs);
        u64 m = findMgr(); if (!m) break;
        EnterCriticalSection(&cs);
        rebuildCatalog(m);
        char list[512]; int n = 0; list[0] = 0;
        for (int i = 0; i < catN && n < (int)sizeof(list) - 32; i++)
            n += snprintf(list + n, sizeof(list) - n, "%s%s", i ? "、" : "", cardName(cat[i].id));
        LeaveCriticalSection(&cs);
        say("找到手牌。目前記憶體裡有 %d 種卡：%s", catN, list); break; }
    case A_SWAP: {
        u64 m = findMgr(); if (!m) break;
        EnterCriticalSection(&cs);
        u64 hd; i32 hn;
        if (!validMgr(m, 0) || !tarr(m + 0x300, &hd, &hn)) {
            mgrCache = 0;
            LeaveCriticalSection(&cs);
            say("讀不到手牌（對決可能剛結束），請再試一次"); break;
        }
        u64 t = catLookup(m, a->v);
        if (a->idx < 0 || a->idx >= hn) say("沒有第 %d 張", a->idx);
        else if (!t) say("記憶體裡找不到「%s」，這張卡可能還沒載入", cardName(a->v));
        else {
            i32 old = ri0(rq(hd + a->idx * 8) + 0x34);
            wq(hd + a->idx * 8, t);
            say("第 %d 張：%s → %s。畫面沒變就抽牌或切個畫面。", a->idx, cardName(old), cardName(a->v));
        }
        LeaveCriticalSection(&cs);
        break; }
    case A_AUTO_ON: {
        int n = a->n;
        u64 m = findMgr();
        if (m) {
            // 先確認卡存在，不存在的 ID 會讓 worker 一直重掃記憶體
            EnterCriticalSection(&cs);
            if (!catBuilt || catN == 0) rebuildCatalog(m);
            int k = 0;
            for (int i = 0; i < n; i++) {
                if (catN && !catHas(a->ids[i])) say("記憶體裡沒有「%s」，略過", cardName(a->ids[i]));
                else a->ids[k++] = a->ids[i];
            }
            LeaveCriticalSection(&cs);
            n = k;
            if (n == 0) { say("沒有可用的卡，自動手牌沒有開啟"); break; }
        } else {
            say("（目前找不到手牌，進入對決後會自動套用）");
        }
        EnterCriticalSection(&cs);
        memcpy(autoIds, a->ids, sizeof(i32) * n); autoN = n; autoOn = 1;
        LeaveCriticalSection(&cs);
        say("自動手牌：開（%d 種卡輪流）", n); break; }
    case A_AUTO_OFF: autoOn = 0; say("自動手牌：關"); break;
    }
}

static DWORD WINAPI actThread(LPVOID p) {
    (void)p;
    for (;;) {
        WaitForSingleObject(actEv, INFINITE);
        if (!running) break;
        Act a = pend;
        doAct(&a);
        InterlockedExchange(&busy, 0);
    }
    return 0;
}

static int postAct(Act *a) {
    if (gameGone) { say("遊戲已關閉，請重新開啟修改器"); return 0; }
    if (!gameReady) { say("還沒連上遊戲"); return 0; }
    if (InterlockedCompareExchange(&busy, 1, 0)) { say("上一個動作還在執行，請稍候"); return 0; }
    pend = *a;
    SetEvent(actEv);
    return 1;
}

// ---------------- 連接遊戲（init 執行緒） ----------------
static DWORD WINAPI initThread(LPVOID p) {
    (void)p;
    int r, notReady = 0;
    for (;;) {
        if (!running) return 0;
        r = attach();
        if (r == 1 || r == -1) break;
        if (r == -2 && ++notReady > 30) break;   // 模組清單 30 秒都讀不到才放棄
        if (r == 0) notReady = 0;
        Sleep(1000);
    }
    if (r == -1) {
        gameMsg = "打不開遊戲行程。請對修改器按右鍵 →「以系統管理員身分執行」。";
        say("打不開遊戲行程（錯誤 %lu）", GetLastError()); return 0;
    }
    if (r != 1) {
        gameMsg = "讀不到遊戲的模組資訊。請等遊戲進到主選單後再重開修改器。";
        say("讀不到遊戲的模組資訊（等了 30 秒）"); return 0;
    }
    gameMsg = "已連接遊戲，正在安裝掛鉤…";
    say("已連接遊戲 (PID %lu)", (unsigned long)pid);
    u64 g = aob("48 8B 1D ?? ?? ?? ?? 48 85 ?? 74 ?? 41 B0 01 33 ?? ?? 8B ?? E8");
    if (g) gworldAddr = g + 7 + (i32)ri0(g + 3);
    int okA = installHook(&hkAlc), okS = installHook(&hkSub);
    say("GWorld：%s　醉酒值掛鉤：%s　進度掛鉤：%s", gworldAddr ? "OK" : "找不到",
        okA ? "OK" : "失敗", okS ? "OK" : "失敗");
    if (!gworldAddr || !okA || !okS) say("有功能初始化失敗，遊戲可能改版了。也請確認沒有同時開 CE 表裡的腳本。");
    CreateThread(NULL, 0, worker, NULL, 0, NULL);
    gameReady = 1;
    return 0;
}

// ---------------- 狀態更新（UI 執行緒，計時器） ----------------
static i32 shownHand[64]; static int shownHandN = -2;   // -2 = 還沒顯示過，-1 = 沒有手牌

static void syncCheck(int id, int on) {
    HWND h = GetDlgItem(hwndMain, id);
    if ((SendMessageW(h, BM_GETCHECK, 0, 0) == BST_CHECKED) != !!on)
        SendMessageW(h, BM_SETCHECK, on ? BST_CHECKED : BST_UNCHECKED, 0);
}

static void setTextIfChanged(int id, const wchar_t *s) {
    wchar_t cur[2048];
    HWND h = GetDlgItem(hwndMain, id);
    GetWindowTextW(h, cur, 2048);
    if (wcscmp(cur, s) != 0) SetWindowTextW(h, s);
}

static void refreshStatus(void) {
    if (!gameReady) {
        if (!gameGone) setTextIfChanged(ID_STATUS, W(gameMsg));
        return;
    }
    DWORD code;
    if (!GetExitCodeProcess(hProc, &code) || code != STILL_ACTIVE) {
        gameReady = 0; gameGone = 1;
        setTextIfChanged(ID_STATUS, W("遊戲已關閉。重新開遊戲後，請重新開啟修改器。"));
        say("遊戲已關閉");
        return;
    }
    if (!TryEnterCriticalSection(&cs)) return;    // worker / 動作正在掃記憶體，下次再更新
    char st[2048]; int n = 0;
#define AP(...) do { if (n < (int)sizeof(st)) n += snprintf(st + n, sizeof(st) - n, __VA_ARGS__); } while (0)
    AP("遊戲 PID %lu　GWorld %s　醉酒值掛鉤 %s　進度掛鉤 %s\n", (unsigned long)pid,
       gworldAddr ? "OK" : "✗", hkAlc.cave ? "OK" : "✗", hkSub.cave ? "OK" : "✗");
    u64 ds = getDS();
    if (ds) AP("我的醉酒值：%d / %d\n", ri0(ds + 0x124), ri0(ds + 0x12C));
    else    AP("我的醉酒值：（不在對決中）\n");
    u64 op = getOpp();
    if (op && op != ds) AP("對手醉酒值：%d / %d\n", ri0(op + 0x124), ri0(op + 0x12C));
    else    AP("對手醉酒值：（對手喝過一杯後才抓得到）\n");
    u64 s = getSubsys();
    if (s) AP("蠟燭：%d / %d%s　金幣：%d　等級：%d　XP：%d\n", ri0(s + 0x244), ri0(s + 0x248),
              lpLock ? "（鎖定中）" : "", ri0(s + 0x238), ri0(s + 0x24C), ri0(s + 0x250));
    else   AP("蠟燭/金幣/等級：（到會顯示金幣的畫面讓遊戲讀一次）\n");
    int mode = hkAlc.cave ? (int)rb(hkAlc.cave + ALC_MODE) : 0;
    AP("不會醉倒：%s", hkAlc.cave ? modeName(mode) : "無法使用");
    if (autoOn) {
        AP("　　自動手牌：開（");
        for (int i = 0; i < autoN; i++) AP("%s%s", i ? "、" : "", cardName(autoIds[i]));
        AP("）");
    }
    AP("\n");
#undef AP
    // 手牌
    i32 hand[64]; int hn2 = -1;
    u64 mgr = ds ? getMgr(0) : 0;
    u64 hd; i32 hn;
    if (mgr && tarr(mgr + 0x300, &hd, &hn)) {
        hn2 = hn > 64 ? 64 : hn;
        for (int i = 0; i < hn2; i++) hand[i] = ri0(rq(hd + i * 8) + 0x34);
    }
    LeaveCriticalSection(&cs);

    setTextIfChanged(ID_STATUS, W(st));

    // 手牌清單：內容有變才更新，保留選取
    HWND lb = GetDlgItem(hwndMain, ID_HAND);
    int changed = hn2 != shownHandN;
    for (int i = 0; !changed && i < hn2; i++) if (hand[i] != shownHand[i]) changed = 1;
    if (changed) {
        int sel = (int)SendMessageW(lb, LB_GETCURSEL, 0, 0);
        SendMessageW(lb, LB_RESETCONTENT, 0, 0);
        if (hn2 < 0) {
            SendMessageW(lb, LB_ADDSTRING, 0, (LPARAM)W(ds ? "（還沒找到手牌，按「搜尋手牌」）" : "（不在對決中）"));
        } else {
            for (int i = 0; i < hn2; i++) {
                char line[128];
                snprintf(line, sizeof(line), "[%d] %s (%d)", i, cardName(hand[i]), hand[i]);
                SendMessageW(lb, LB_ADDSTRING, 0, (LPARAM)W(line));
            }
            if (sel >= 0 && sel < hn2) SendMessageW(lb, LB_SETCURSEL, sel, 0);
        }
        memcpy(shownHand, hand, sizeof(i32) * (hn2 > 0 ? hn2 : 0));
        shownHandN = hn2;
    }

    // 勾選框 / 下拉選單跟實際狀態同步（動作執行中先不動，避免閃爍）
    if (!busy) {
        syncCheck(ID_LP_LOCK, lpLock);
        syncCheck(ID_AUTO_ON, autoOn);
        HWND cb = GetDlgItem(hwndMain, ID_MODE);
        if (GetFocus() != cb && !SendMessageW(cb, CB_GETDROPPEDSTATE, 0, 0) &&
            (int)SendMessageW(cb, CB_GETCURSEL, 0, 0) != mode)
            SendMessageW(cb, CB_SETCURSEL, mode, 0);
    }
}

// ---------------- 視窗 ----------------
static HWND mk(const wchar_t *cls, const char *text, DWORD style, int x, int y, int w, int h, int id) {
    DWORD ex = 0;
    if (!wcscmp(cls, L"EDIT")) ex = WS_EX_CLIENTEDGE;
    HWND c = CreateWindowExW(ex, cls, W(text), WS_CHILD | WS_VISIBLE | style,
                             S(x), S(y), S(w), S(h), hwndMain, (HMENU)(INT_PTR)id, GetModuleHandleW(NULL), NULL);
    SendMessageW(c, WM_SETFONT, (WPARAM)hFont, TRUE);
    return c;
}
static void label(const char *t, int x, int y, int w) { mk(L"STATIC", t, SS_LEFT, x, y + 4, w, 20, 0); }
static void button(const char *t, int x, int y, int w, int id) { mk(L"BUTTON", t, BS_PUSHBUTTON | WS_TABSTOP, x, y, w, 26, id); }
static void edit(int x, int y, int w, int id, const char *init) {
    mk(L"EDIT", init, ES_AUTOHSCROLL | WS_TABSTOP, x, y, w, 26, id);
}

static void buildUi(void) {
    mk(L"BUTTON", "狀態", BS_GROUPBOX, 8, 4, 552, 140, 0);
    mk(L"STATIC", "", SS_LEFT | SS_NOPREFIX, 18, 24, 532, 114, ID_STATUS);

    int y = 154, x1 = 104, x2 = 190, x3 = 300;
    label("我的醉酒值", 12, y, 90); edit(x1, y, 78, ID_ALC_E, "");
    button("設定醉酒值", x2, y, 102, ID_ALC_SET); button("設定醉酒上限", x3, y, 110, ID_MAX_SET);
    y += 32;
    label("不會醉倒", 12, y, 90);
    HWND cb = mk(L"COMBOBOX", "", CBS_DROPDOWNLIST | WS_TABSTOP | WS_VSCROLL, x1, y, 188, 200, ID_MODE);
    SendMessageW(cb, CB_ADDSTRING, 0, (LPARAM)W("關"));
    SendMessageW(cb, CB_ADDSTRING, 0, (LPARAM)W("只有我不會醉倒"));
    SendMessageW(cb, CB_ADDSTRING, 0, (LPARAM)W("雙方都不會醉倒"));
    SendMessageW(cb, CB_SETCURSEL, 0, 0);
    y += 32;
    label("對手醉酒值", 12, y, 90); edit(x1, y, 78, ID_OPP_E, ""); button("設定", x2, y, 102, ID_OPP_SET);
    y += 32;
    label("蠟燭", 12, y, 90); edit(x1, y, 78, ID_LP_E, ""); button("設定", x2, y, 102, ID_LP_SET);
    mk(L"BUTTON", "鎖定（用左邊的數字，空白 = 目前數量）", BS_AUTOCHECKBOX | WS_TABSTOP, x3, y + 2, 260, 22, ID_LP_LOCK);
    y += 32;
    label("金幣", 12, y, 90); edit(x1, y, 78, ID_COIN_E, ""); button("設定", x2, y, 102, ID_COIN_SET);
    y += 32;
    label("等級", 12, y, 90); edit(x1, y, 78, ID_LV_E, ""); button("設定", x2, y, 102, ID_LV_SET);
    label("XP", x3, y, 30); edit(x3 + 34, y, 90, ID_XP_E, ""); button("設定", x3 + 130, y, 80, ID_XP_SET);
    y += 32;
    label("超醉 上限 +", 12, y, 90); edit(x1, y, 78, ID_SUPER_E, "15");
    button("套用（隱藏結局用）", x2, y, 160, ID_SUPER_SET);
    y += 40;

    mk(L"BUTTON", "手牌", BS_GROUPBOX, 8, y, 272, 248, 0);
    mk(L"LISTBOX", "", LBS_NOTIFY | WS_VSCROLL | WS_BORDER | WS_TABSTOP, 18, y + 20, 252, 156, ID_HAND);
    label("換成", 18, y + 182, 40);
    HWND sw = mk(L"COMBOBOX", "", CBS_DROPDOWNLIST | WS_TABSTOP | WS_VSCROLL, 60, y + 182, 210, 320, ID_SWAP_TO);
    button("換掉選取的牌", 18, y + 214, 122, ID_SWAP); button("搜尋手牌", 148, y + 214, 122, ID_FIND);

    mk(L"BUTTON", "自動手牌（Ctrl / Shift 可多選）", BS_GROUPBOX, 288, y, 272, 248, 0);
    HWND al = mk(L"LISTBOX", "", LBS_EXTENDEDSEL | LBS_NOTIFY | WS_VSCROLL | WS_BORDER | WS_TABSTOP,
                 298, y + 20, 252, 186, ID_AUTO_LIST);
    mk(L"BUTTON", "開啟自動手牌（選的卡輪流放進手牌）", BS_AUTOCHECKBOX | WS_TABSTOP, 298, y + 214, 252, 24, ID_AUTO_ON);

    for (int i = 0; i < NALL; i++) {
        char t[64]; snprintf(t, sizeof(t), "%s (%d)", cardName(ALL_IDS[i]), ALL_IDS[i]);
        SendMessageW(sw, CB_ADDSTRING, 0, (LPARAM)W(t));
        SendMessageW(al, LB_ADDSTRING, 0, (LPARAM)W(t));
    }
    SendMessageW(sw, CB_SETCURSEL, 0, 0);
    y += 256;
    mk(L"STATIC", "", SS_LEFT | SS_NOPREFIX | SS_ENDELLIPSIS, 12, y, 548, 22, ID_MSG);
}

static int getEditInt(int id, int *out) {
    wchar_t buf[64];
    GetWindowTextW(GetDlgItem(hwndMain, id), buf, 64);
    wchar_t *e; long v = wcstol(buf, &e, 10);
    if (e == buf) return 0;
    *out = (int)v; return 1;
}

static void needNum(int id, int code) {
    Act a; memset(&a, 0, sizeof(a)); a.code = code;
    if (!getEditInt(id, &a.v)) { say("請先在左邊的格子輸入數字"); SetFocus(GetDlgItem(hwndMain, id)); return; }
    postAct(&a);
}

static void onCommand(int id, int notify) {
    Act a; memset(&a, 0, sizeof(a));
    switch (id) {
    case ID_ALC_SET:  needNum(ID_ALC_E, A_SET_ALC); break;
    case ID_MAX_SET:  needNum(ID_ALC_E, A_SET_MAX); break;
    case ID_OPP_SET:  needNum(ID_OPP_E, A_SET_OPP); break;
    case ID_LP_SET:   needNum(ID_LP_E, A_SET_LP); break;
    case ID_COIN_SET: needNum(ID_COIN_E, A_COIN); break;
    case ID_LV_SET:   needNum(ID_LV_E, A_LEVEL); break;
    case ID_XP_SET:   needNum(ID_XP_E, A_XP); break;
    case ID_SUPER_SET: needNum(ID_SUPER_E, A_SUPER); break;
    case ID_MODE:
        if (notify != CBN_SELCHANGE) break;
        a.code = A_MODE; a.v = (int)SendMessageW(GetDlgItem(hwndMain, ID_MODE), CB_GETCURSEL, 0, 0);
        postAct(&a); break;
    case ID_LP_LOCK:
        if (SendMessageW(GetDlgItem(hwndMain, ID_LP_LOCK), BM_GETCHECK, 0, 0) == BST_CHECKED) {
            a.code = A_LP_LOCK; a.hasV = getEditInt(ID_LP_E, &a.v);
        } else a.code = A_LP_UNLOCK;
        postAct(&a); break;
    case ID_FIND: a.code = A_FIND; postAct(&a); break;
    case ID_SWAP: {
        int idx = (int)SendMessageW(GetDlgItem(hwndMain, ID_HAND), LB_GETCURSEL, 0, 0);
        int to = (int)SendMessageW(GetDlgItem(hwndMain, ID_SWAP_TO), CB_GETCURSEL, 0, 0);
        if (shownHandN <= 0 || idx < 0 || idx >= shownHandN) { say("先在手牌清單裡選一張牌"); break; }
        if (to < 0 || to >= NALL) { say("先選要換成哪張卡"); break; }
        a.code = A_SWAP; a.idx = idx; a.v = ALL_IDS[to];
        postAct(&a); break; }
    case ID_AUTO_ON:
        if (SendMessageW(GetDlgItem(hwndMain, ID_AUTO_ON), BM_GETCHECK, 0, 0) == BST_CHECKED) {
            HWND al = GetDlgItem(hwndMain, ID_AUTO_LIST);
            int sel[NALL];
            int n = (int)SendMessageW(al, LB_GETSELITEMS, NALL, (LPARAM)sel);
            if (n <= 0) { say("先在清單裡選要放進手牌的卡"); SendMessageW(GetDlgItem(hwndMain, ID_AUTO_ON), BM_SETCHECK, BST_UNCHECKED, 0); break; }
            a.code = A_AUTO_ON;
            for (int i = 0; i < n && i < 16; i++) a.ids[a.n++] = ALL_IDS[sel[i]];
        } else a.code = A_AUTO_OFF;
        postAct(&a); break;
    }
}

static void shutdownAll(void) {
    running = 0;
    restoreAll();          // 不拿 cs：worker 可能正在掃記憶體；worker 不會寫注入點
    SetEvent(actEv);
    say("已還原遊戲程式碼，修改器結束");
}

static LRESULT CALLBACK wndProc(HWND h, UINT m, WPARAM wp, LPARAM lp) {
    switch (m) {
    case WM_COMMAND: onCommand(LOWORD(wp), HIWORD(wp)); return 0;
    case WM_TIMER: if (wp == TIMER_STATUS) refreshStatus(); return 0;
    case WM_APP_SAY: {
        wchar_t *w = (wchar_t *)lp;
        SetWindowTextW(GetDlgItem(h, ID_MSG), w);
        free(w); return 0; }
    case WM_CTLCOLORSTATIC: {     // 狀態、訊息文字用白底比較好讀
        HDC dc = (HDC)wp; HWND c = (HWND)lp;
        int id = GetDlgCtrlID(c);
        if (id == ID_STATUS || id == ID_MSG) {
            SetBkColor(dc, GetSysColor(COLOR_WINDOW));
            SetTextColor(dc, id == ID_MSG ? RGB(0, 70, 160) : GetSysColor(COLOR_WINDOWTEXT));
            return (LRESULT)GetSysColorBrush(COLOR_WINDOW);
        }
        break; }
    case WM_QUERYENDSESSION: return TRUE;
    case WM_ENDSESSION: if (wp) shutdownAll(); return 0;
    case WM_CLOSE: shutdownAll(); DestroyWindow(h); return 0;
    case WM_DESTROY: PostQuitMessage(0); return 0;
    }
    return DefWindowProcW(h, m, wp, lp);
}

int WINAPI WinMain(HINSTANCE hInst, HINSTANCE hPrev, LPSTR cmd, int show) {
    (void)hPrev; (void)cmd;
    initLog();
    if (logH) printf("\nPUKEY GODDESS SHOT TRICK 修改器（log 模式）\n");
    SetProcessDPIAware();
    InitializeCriticalSection(&cs);
    actEv = CreateEventW(NULL, FALSE, FALSE, NULL);
    if (logIsCon) SetConsoleCtrlHandler(ctrlHandler, TRUE);   // 在 cmd 按 Ctrl+C 也會還原

    HDC sdc = GetDC(NULL); dpi = GetDeviceCaps(sdc, LOGPIXELSY); ReleaseDC(NULL, sdc);
    hFont = CreateFontW(-MulDiv(10, dpi, 72), 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET,
                        OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, DEFAULT_PITCH,
                        L"Microsoft JhengHei UI");

    WNDCLASSW wc; memset(&wc, 0, sizeof(wc));
    wc.lpfnWndProc = wndProc; wc.hInstance = hInst;
    wc.hCursor = LoadCursor(NULL, IDC_ARROW);
    wc.hIcon = LoadIcon(NULL, IDI_APPLICATION);
    wc.hbrBackground = (HBRUSH)(COLOR_BTNFACE + 1);
    wc.lpszClassName = L"PukeyTrainer";
    RegisterClassW(&wc);

    DWORD style = WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX;
    RECT rc = { 0, 0, S(568), S(676) };
    AdjustWindowRect(&rc, style, FALSE);
    hwndMain = CreateWindowExW(0, wc.lpszClassName, W("PUKEY GODDESS SHOT TRICK 修改器"), style,
                               CW_USEDEFAULT, CW_USEDEFAULT, rc.right - rc.left, rc.bottom - rc.top,
                               NULL, NULL, hInst, NULL);
    buildUi();
    say("等待遊戲啟動…（用這個修改器時，請不要同時開 CE 表裡的腳本）");
    ShowWindow(hwndMain, show);
    UpdateWindow(hwndMain);

    CreateThread(NULL, 0, actThread, NULL, 0, NULL);
    CreateThread(NULL, 0, initThread, NULL, 0, NULL);
    SetTimer(hwndMain, TIMER_STATUS, 500, NULL);
    refreshStatus();

    MSG msg;
    while (GetMessageW(&msg, NULL, 0, 0) > 0) {
        if (IsDialogMessageW(hwndMain, &msg)) continue;   // Tab 切換欄位
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
    return 0;
}
