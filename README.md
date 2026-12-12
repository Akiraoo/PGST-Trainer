# PGST-Trainer

《PUKEY GODDESS SHOT TRICK》（酒鬼女神的酒詭）的單機用修改器。Windows x64，單一 exe，Win32 GUI。

> 這是單機遊戲的個人修改工具，請只用在自己的遊戲上。
> 修改器會寫入遊戲記憶體，有讓遊戲當機或存檔異常的風險，使用前請先備份存檔。

## 功能
- 醉酒值 / 醉酒上限 / 對手醉酒值
- 不會醉倒（只有自己，或雙方）
- 蠟燭（LP）設定與鎖定、金幣
- 手牌：顯示卡名、換牌、自動手牌（指定的卡輪流放進手牌）
- 超醉：把醉酒值墊到「上限 + N」（隱藏結局用）

實機驗證進度見 [TESTING.md](TESTING.md)。

## 使用
1. 開遊戲，進到主選單
2. 雙擊 `PUKEY_Trainer.exe`（連不上的話用「以系統管理員身分執行」）
3. 關掉修改器視窗時，會自動還原被修改的遊戲程式碼

請不要同時開 CE 表裡的腳本，兩邊會掛同一個位置。

要 log 的話，從 PowerShell 執行：
```
.\PUKEY_Trainer.exe > log.txt
```

## 編譯
需要 MinGW-w64 gcc（例如 MSYS2 的 `mingw-w64-x86_64-gcc`、WinLibs，或 CodeBlocks 附的 MinGW）。
```
build.bat
```
或
```
gcc -O2 -Wall -static -s -mwindows -o PUKEY_Trainer.exe src/trainer.c
```
改了 `src/*.asm` 才需要 nasm，並重新產生 `src/blobs.h`（做法見 [CLAUDE.md](CLAUDE.md)）。

## 目錄
| 路徑 | 內容 |
|---|---|
| `src/trainer.c` | 主程式（單檔 C） |
| `src/alc.asm`、`src/sub.asm` | 兩個 code cave 掛鉤的組語 |
| `src/blobs.h` | 掛鉤機械碼（由 asm 產生） |
| `reference/*.lua` | 在 Cheat Engine 裡做實驗用的 Lua 腳本（找手牌、傾印卡名等） |
| `CLAUDE.md` | 記憶體結構、AOB、偏移等技術筆記 |
| `TESTING.md` | 實機測試清單 |

## 授權
[MIT License](LICENSE)。只涵蓋本 repo 的程式碼與文件；遊戲本身與 bbfox 的 CE 表不在此授權範圍內。

## 致謝
GWorld 指標鏈、DrinkerStatus / PlayerProgressSubsystem 的結構與兩個掛鉤的 AOB，
參考自 bbfox 製作的 Cheat Engine 表（2026/12/11 版）。該表是 bbfox 的作品，本 repo 不收錄，請到原作者發布處取得。
手牌結構與卡名的讀法是另外用 `reference/` 的 Lua 腳本實測出來的。
