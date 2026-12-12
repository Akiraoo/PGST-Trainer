# 給 Claude Code 的起手提示詞

在 `D:\PGST-Trainer` 開 Claude Code，把下面其中一段貼進去。

---

## 1. 第一次接手（先驗證）

```
請先讀 CLAUDE.md 了解這個專案。接著：
1. 在這台電腦上把 src/trainer.c 編譯成 PUKEY_Trainer.exe（沒有 MinGW 就幫我裝）。
2. 讀過 trainer.c，檢查掛鉤、記憶體掃描、手牌定位的邏輯有沒有 bug，特別是：
   - installHook 的 patch 和 cave 跳回位址
   - scanMem 的區段篩選和效能
   - worker 執行緒和主選單之間的鎖
3. 列出你發現的問題，先別大改。
4. 給我一份實機測試清單：我開著遊戲依序操作，每一步該看到什麼結果。
遊戲現在開著，行程是 PUKEY_GODDESS_SHOT_TRICK-Win64-Shipping.exe。
```

## 2. 讓介面顯示卡名

```
讀 CLAUDE.md。我要讓手牌顯示卡名，不要只顯示 ID。
Skill 物件 +38 是 UE5 的 FText（大小 0x18）。請先寫一段 CE Lua 腳本，
在 FText 指到的 ITextData 結構裡找出顯示用的 FString，並印出所有 19 種 ID 的卡名。
我跑完貼結果給你，確認讀法正確後再搬進 trainer.c。
```

## 3. 更安全的換牌（複製實例）

```
讀 CLAUDE.md。目前換牌是直接把「卡片定義物件」的指標塞進手牌 +300 陣列，
有污染共用定義的風險。請研究改成「複製一份實例」的方法，例如找遊戲產生手牌實例的函式
（StaticDuplicateObject / NewObject 的呼叫點），或者分配記憶體自己複製物件。
評估可行性和風險，先用 CE Lua 驗證。
```

## 4. 隱藏結局：上樓梯跌倒 100%

```
讀 CLAUDE.md。隱藏結局需要「醉酒值超過上限+10 → 廁所吐 → 上樓梯有機率跌倒」。
請幫我找跌倒的機率判定。建議作法：在那段劇情前後，用 CE 對 AlcoholCurrent / AlcoholMax
下存取斷點（Find out what accesses this address），找出讀取它們、並和 +10 比較或做亂數判定的程式碼。
告訴我每一步在 CE 要怎麼操作；找到之後把 AOB 和掛鉤做進 trainer.c 當成新選項。
```

## 5. 遊戲更新後修復

```
讀 CLAUDE.md。遊戲更新了，修改器顯示（貼上啟動訊息）。
reference/ 裡是舊的 CE 表；如果 bbfox 出了新版表，我會放在 reference/new.CT。
請比對 AOB 和偏移，更新 trainer.c 和 CLAUDE.md。
手牌管理物件的 vtable 偏移需要重新測，請給我一段 CE Lua 腳本來測。
```
