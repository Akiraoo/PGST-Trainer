# PGST-Trainer — PUKEY GODDESS SHOT TRICK 單檔修改器

給 Claude Code 的專案說明。**回覆請一律使用繁體中文。**

## 專案是什麼
單機遊戲《PUKEY GODDESS SHOT TRICK》（中文：酒鬼女神的酒詭，UE5，2026/12/10 發售）的外部修改器。
它是一支 Windows x64 主控台程式，用 `OpenProcess` / `ReadProcessMemory` / `WriteProcessMemory` 操作遊戲，
不注入 DLL。只有兩個功能需要改遊戲程式碼，做法是 code cave 掛鉤。

- 遊戲行程：`PUKEY_GODDESS_SHOT_TRICK-Win64-Shipping.exe`
- 參考來源：bbfox 的 CE 表（`reference/bbfox_table.CT`，2026/12/11 版，CE 7.7，由 UE5CEDumper 產生），
  加上我們在實機上用 CE Lua（`reference/*.lua`）測出來的手牌結構。

## 目錄
```
src/trainer.c     主程式（單檔 C，MinGW 可編）
src/blobs.h       掛鉤機械碼（由 alc.asm / sub.asm 產生，不要手改）
src/alc.asm       醉酒值掛鉤（nasm）
src/sub.asm       進度子系統指標擷取掛鉤（nasm）
reference/        CE 表與實測用 Lua 腳本
build.bat         Windows 編譯腳本
PUKEY_Trainer.exe 目前編好的版本（2026/12/12 用 CodeBlocks 附的 gcc 8.1 編譯；v0.2 + 等級/XP，已實機驗證；GitHub Release 目前是 v0.2）
TESTING.md        實機測試清單
```

## 編譯
- 這台電腦的 gcc 在 `C:\Program Files\CodeBlocks\MinGW\bin`（MinGW-w64 8.1，x86_64，不在 PATH；`build.bat` 會自動補上）
- 需要 MinGW-w64 gcc（例如 MSYS2 的 `mingw-w64-x86_64-gcc`，或 `winget install BrechtSanders.WinLibs.POSIX.UCRT`）
- `build.bat`，或：`gcc -O2 -Wall -static -s -mwindows -o PUKEY_Trainer.exe src/trainer.c`
  （`-mwindows` = GUI 程式，雙擊不會跳出主控台）
- 改了 `.asm` 才需要 nasm：`nasm -f bin alc.asm -o alc.bin`，再重新產生 `blobs.h`。
  產生後要同步更新 `blobs.h` 裡的 `ALC_*` / `SUB_*` 資料槽偏移（看 `nasm -l` 的列表檔）。
- 原始碼是 UTF-8。log 一律走 `uprintf`（`#define printf uprintf`），給使用者看的訊息走 `say()`
  （寫 log + 顯示在視窗下方的訊息列）。Win32 API 一律用 W 版本，字串用 `W()` 轉 UTF-16。

## 介面（Win32 GUI，2026/12/12 從主控台選單改過來）
- 雙擊執行：只有視窗。從 cmd / PowerShell 執行：`initLog()` 會 `AttachConsole` 印 log 到那個視窗；
  輸出被導向（`> log.txt`、`| Out-Host`）時寫 UTF-8 到檔案/管線。
- 執行緒：UI（500ms 計時器更新狀態，用 `TryEnterCriticalSection`，掃記憶體時不會卡畫面）、
  init（等遊戲、AOB、裝掛鉤）、action（按鈕動作，一次一個，`busy` 旗標）、worker（原本的 400ms 迴圈）。
- 勾選框和「不會醉倒」下拉選單會依實際狀態（`lpLock` / `autoOn` / cave 的 mode）自動同步。
- 關視窗、登出/關機、在 cmd 按 Ctrl+C 都會 `restoreAll()`。

## 已知記憶體結構（偏移皆為十六進位）

### 指標鏈：GWorld → 玩家 DrinkerStatus
- GWorld AOB：`48 8B 1D ?? ?? ?? ?? 48 85 ?? 74 ?? 41 B0 01 33 ?? ?? 8B ?? E8`，
  rel32 在 +3，指令長 7，所以 `&GWorld = hit + 7 + rel32`
- `World = [GWorld]` → `GameState = [World+1B0]` → `PlayerArray = [GameState+2C0]` →
  `PlayerState = [PlayerArray+0]` → `Pawn = [PlayerState+320]` → `DrinkerStatus = [Pawn+340]`

### DrinkerStatus（玩家與對手各一個）
| 偏移 | 欄位 |
|---|---|
| 120 | bBusted (byte) |
| 124 | AlcoholCurrent (int) — 醉酒值 |
| 128 | AlcoholPrevious |
| 12C | AlcoholMax — 醉酒上限 |
| 130 | AlcoholCurrentPercent (float) |
| 138 | DrinkHistory (TMap，元素步距 0x20；Value+0 = Drinks TArray<Drink*>) |
| 188 / 18C | Level / LevelUpThreshold |
| 198 | TotalTP |
| 1A0 | AlcoholState |
| 1D0 | DefaultAlcoholMax |

Drink 物件：+34 DrinkID，+4C Alcohol，+5C TP，+90 AdditionalSkills（TArray，步距 0x10，+0 = Skill*，+8 = Weight）

### 詭計卡（Skill 物件，定義和實例是同一個類別）
| 偏移 | 欄位 |
|---|---|
| 10 | ClassPrivate（用來辨識詭計卡） |
| 30 / 31 | bIsEnabled / bIsSpecial |
| 34 | SkillItemID |
| 38 | ItemName (FText，0x18) — String Table 參照，見下方「卡名」 |
| 7C / 80 | RandomDrawRate / HandCountDrawDecay |
| 84 | RequiredAlcohol |
| A3 / A4 | bAutoRemove / AutoRemoveRemainTurn |
| 128 | Source（手牌實例上實測為 0） |
| 130 / 131 | bIsSealed / bIsFaceDown |

遊戲有 18 種詭計卡：1~10、101~104、201~204。**ID 0 不是卡**：那是已經釋放、記憶體被重用的物件，
只是 +10 剛好等於詭計卡 Class，它的 ItemName ITextData vtable 跟真卡不同（`buildCatalog` 用這點排除）。

#### 卡名（2026/12/12 傾印，已寫死在 `cardName()`）
| ID | 中文 | 日文原文 | ID | 中文 | 日文原文 |
|---|---|---|---|---|---|
| 1 | 檢查 | チェック | 6 | 突破 | ブレイクスルー |
| 2 | 雙手 | トゥーハンド | 7 | 禁藥 | ドーピング |
| 3 | 醒酒 | クールダウン | 8 | 天堂地獄 | 天国地獄 |
| 4 | 惡魔的祝福 | 悪魔の祝福 | 9 | 嘔吐之吻 | ピューキーキス |
| 5 | 錯亂之鐘 | 錯乱の鐘 | 10 | 重置槍擊 | リセットショット |
| 101~104 | 惡魔肝臟 Lv. 1/2/3/MAX | 悪魔の肝臓 | 201~204 | 惡醉 Lv. 1/2/3/MAX | 悪酔い |

#### 卡名在記憶體裡怎麼存（要動態讀取時參考，見 `reference/dump_card_names4.lua`）
- `TD = [Skill+38]`：ITextData，vtable = 模組 + 0x6943218（String Table 參照），大小 0x30
- `R = [TD+18]`（TSharedRef，`TD+20` 是控制器）：+08 字串表 FName（0x75D45）、+10 低 32 位元 = Key 索引
- `R+18` 字串表條目、`R+28` 顯示字串快取 —— **只有遊戲用過那段文字才會填，大部分卡是 0，不能靠它**
- 字串表 = `DA_LocalizeTextData_Trick`，Key 名稱 `SYS_00TRK_<ID>_00`（101 以後是 `SYS_00TRK_101_00_01` 這種）
- 翻譯表：元素步距 0x20，`+0` = FTextId qword `(Key<<32)|Namespace`（Namespace 索引 0x179C90），
  `[[元素+8]+8]` = 中文 FString。用 FTextId 在記憶體裡搜尋就能找到。下一個元素通常是卡片說明。
- Key / Namespace 索引是執行期分配的，換一次遊戲啟動可能會變，所以修改器目前用寫死的表

### 卡片管理物件（手牌在這裡）★ 實測確認
- **vtable 偏移 = 模組基址 + 0x790C350**（2026/12/12 實測，遊戲改版就會變）
- `+2F0` TArray<Skill*>：牌組/持有詭計（卡片定義，= 已解鎖的詭計卡；初期 3~4 張，2026/12/12 實測解鎖後 9 張）
- `+300` TArray<Skill*>：**手牌**（實例，ID 欄位不可靠）
- `+470` TArray：部分詭計卡總表
- `[DrinkerStatus+5C8]` 有時剛好會指到它，但這只是記憶體排在隔壁，**不可靠**
- 定位方法：掃描可寫私有記憶體中等於 `modBase+0x790C350` 的 qword，再用 `validMgr(strict)` 驗證
  （+2F0 有 1~32 張（`MAXDECK`；原本 8，解鎖後超過就找不到手牌）且 ID 不全為 0；+300 至少 1 張；兩邊是同一個 Class）
- **換牌做法（實測有效）**：把 `+300` 陣列中某格的指標改成目標 ID 的「卡片定義物件」指標。
  目錄的建法是：掃描記憶體中 `+10 == 詭計卡 Class` 的物件，每個 ID 取一個不在手牌裡的物件，
  優先取 +2F0 裡的那個。
- 已知風險：手牌裡放的是共用的定義物件，遊戲若對它寫入狀態（封印、蓋牌），可能會影響同 ID 的其他卡。
  更安全的作法是複製實例，這部分還沒做。

### PlayerProgressSubsystem（進度/存檔）
抓法：掛鉤讀金幣的函式，擷取 rcx。
- AOB：`?? 03 ?? ?? 89 ?? 20 8B ?? 38 02 00 00 ?? 89 ??`，原始 16 bytes：
  `4C 03 C8 4C 89 4A 20 8B 81 38 02 00 00 41 89 00`（後面接著 C3）
- 欄位：238 CurrentCoins、23C CurrentAlcoholMax、240 PersistentAlcoholMaxBonus、
  **244 CurrentLP（蠟燭 = 醉倒後在廁所復活的次數）**、248 CurrentMaxLP、24C PlayerLevel、
  250 TotalXP、234 BaseHandLimit、26C CurrentRound、278 InitialActiveTrickCount
- `SaveData = [Subsys+3D8]`：1C4 Coins、1C8 LP、1BC AlcoholMax、1D0 PlayerLevel、1D4 TotalXP、1D8 Difficulty、
  A8 CurrentSkillItemIDs、98 UnlockedDrinkIDs、158 AchievedEndingIDs

### 醉酒值計算掛鉤（「不會醉倒」）
- AOB：`?? 8D ?? 28 ?? 8B ?? 85 ?? 0F 4F ?? 8B ?? 2C 01 00 00`，原始 18 bytes：
  `42 8D 0C 28 | 41 8B C6 85 C9 0F 4F C1 8B 8E 2C 01 00 00`
- 這裡 rsi = DrinkerStatus，`lea ecx,[rax+r13]` 算出新的醉酒值。原遊戲**只限制下限為 0，沒有上限**。
- 我們的 cave（alc.asm）有三個資料槽：`playerDS`（修改器每 400ms 寫入玩家 DS）、
  `otherDS`（擷取到的對手 DS）、`mode`（0 關 / 1 只限制玩家 / 2 雙方），限制方式是壓在 Max−1。

### 掛鉤共通作法
- `VirtualAllocEx` 一塊 RWX 當 cave，注入點寫 `FF 25 00000000 <8-byte cave>`，不夠的位元組補 NOP。
  cave 結尾用 `jmp [rel retaddr]` 跳回。
- 注入點的 RVA 記在 `%TEMP%\pukey_trainer_{alc,sub}.txt`。修改器異常結束時（當機、被工作管理員結束），下次啟動會接回原本的 cave。
- 選 0 離開、按 X 關視窗、Ctrl+C、登出/關機都會走 `restoreAll()` 還原注入點（`SetConsoleCtrlHandler`）。
- 離開時只還原原始 bytes，**cave 不釋放**，避免遊戲執行緒剛好跑在裡面。

## 遊戲知識（給功能設計參考）
- 醉酒值超過上限就醉倒，被送去廁所。蠟燭（LP）還有就熄一根、回去繼續；沒了就 Bad End。
- 隱藏結局：醉酒值超過「上限 +10」再醉倒，去廁所吐，回來上樓梯時有機率跌倒。
  修改器選項 10 會把醉酒值墊到上限 +N，並關閉「不會醉倒」。**跌倒機率判定還沒找到。**

## 待辦 / 已知問題（優先順序由上而下）
1. ~~實機驗證~~（2026/12/12 v0.2 全部功能實機驗證通過，見 TESTING.md）
2. ~~顯示卡名~~（2026/12/12 已完成，用寫死的對照表；如果要支援其他語言或改版新增的卡，改成用 FTextId 查翻譯表）
3. vtable 偏移失效時的備援定位：從 DrinkHistory 取得 Skill Class → 找手牌實例 →
   找指向它的陣列槽 → 用值域掃描找 TArray 標頭 → 回推 mgr−0x300（Lua 版 `scanFromSkills` 已有實作可參考）
4. 換牌改成複製實例，不要直接把定義物件放進手牌
5. 找上樓梯跌倒的機率判定，做成 100% 選項
6. ~~GUI~~（2026/12/12 已改成 Win32 GUI。2026/12/12 實機：GWorld、兩個掛鉤、手牌定位（約 3 秒）都 OK）

## 工作守則
- 這是單機遊戲的個人修改工具。任何寫入遊戲記憶體的功能，都要先驗證結構（`isObj` / `validMgr`）再寫。
- 改動 AOB 或偏移時，同步更新本文件的結構表。
- 沒辦法在實機測試的改動，要明確告訴使用者「未實測」，並說明怎麼驗證。
- CE Lua 很適合拿來快速實驗：先寫 Lua 給使用者在 CE 的 Lua Engine 跑，確認可行再搬進 C。
