-- ============================================================
-- PUKEY GODDESS SHOT TRICK - 傾印詭計卡名稱（FText / SkillName）
-- 目的：找出 Skill+38 ItemName (FText) 指向的 ITextData 裡，哪個欄位是顯示用的卡名
-- 使用方式：
--   1. CE 附加遊戲（不需要載入 bbfox 的表）
--   2. 進入對決，手上至少有一張詭計卡
--   3. Ctrl+Alt+L 開 Lua Engine，貼上整段 → Execute
--   4. 結果會寫到 D:\PGST-Trainer\reference\card_names_dump.txt（UTF-8）
--      Claude 會直接讀這個檔，不用複製貼上
-- 只讀取記憶體，不寫入任何東西
-- ============================================================

local OUT_FILE   = [[D:\PGST-Trainer\reference\card_names_dump.txt]]
local MGR_VT_OFF = 0x790C350          -- 卡片管理物件 vtable 偏移（2026/12/12 實測）

local function rq(a) if not a or a < 0x10000 then return nil end return readQword(a) end
local function ri(a) if not a or a < 0x10000 then return nil end return readInteger(a) end
local function hex(a) return a and string.format('%X', a) or 'nil' end
local function okPtr(p) return p and p > 0x10000 and p < 0x7FFFFFFFFFFF and p % 8 == 0 end

local modBase, modSize = getAddressSafe(process), getModuleSize(process)
if not modBase then print('找不到遊戲模組，CE 有附加到遊戲嗎？') return end
local function inMod(p) return p and p >= modBase and p < modBase + modSize end
local function isObj(p) return okPtr(p) and inMod(rq(p)) end

local lines = {}
local function out(fmt, ...)
  local s = select('#', ...) > 0 and string.format(fmt, ...) or fmt
  lines[#lines + 1] = s
end

-- ---------- UTF-16LE → UTF-8，同時回傳碼點 ----------
-- FString：+0 wchar_t* 資料，+8 Num（含結尾 0），+C Max
local function readFString(p)
  local data, n, m = rq(p), ri(p and p + 8), ri(p and p + 12)
  if not (okPtr(data) or (data and data > 0x10000 and data % 2 == 0)) then return nil end
  if not (n and m and n >= 2 and n <= 200 and m >= n and m < 4096) then return nil end
  local b = readBytes(data, n * 2, true)
  if not b or #b < n * 2 then return nil end
  local cps = {}
  for i = 0, n - 1 do cps[#cps + 1] = b[i * 2 + 1] + b[i * 2 + 2] * 256 end
  if cps[n] ~= 0 then return nil end              -- FString 的 Num 一定含結尾的 0
  local s, codes, i = {}, {}, 1
  while i < n do
    local c = cps[i]
    if c < 0x20 then return nil end               -- 有控制字元就不是正常字串
    if c >= 0xD800 and c <= 0xDBFF and cps[i + 1] and cps[i + 1] >= 0xDC00 and cps[i + 1] <= 0xDFFF then
      c = 0x10000 + (c - 0xD800) * 0x400 + (cps[i + 1] - 0xDC00); i = i + 1
    end
    s[#s + 1] = utf8.char(c)
    if #codes < 6 then codes[#codes + 1] = string.format('U+%04X', c) end
    i = i + 1
  end
  return table.concat(s), table.concat(codes, ' '), n - 1
end

-- 把一塊記憶體裡每個 8-byte 欄位都試成「內嵌 FString」和「指向 FString 的指標」
local function probeBlock(base, size, label)
  local found = 0
  for off = 0, size - 8, 8 do
    local s, codes, len = readFString(base + off)
    if s then
      out('    %s+%02X  [內嵌 FString]  len=%d  "%s"  (%s)', label, off, len, s, codes); found = found + 1
    end
    local p = rq(base + off)
    if okPtr(p) then
      s, codes, len = readFString(p)
      if s then
        out('    %s+%02X →[%s] [指向 FString] len=%d  "%s"  (%s)', label, off, hex(p), len, s, codes); found = found + 1
      end
      -- 再深一層：p+off2 指向 FString（TSharedPtr<FString> 包在結構裡的情況）
      for off2 = 0, 0x18, 8 do
        local p2 = rq(p + off2)
        if okPtr(p2) and p2 ~= p then
          s, codes, len = readFString(p2)
          if s then
            out('    %s+%02X →+%02X →[%s] [兩層指標] len=%d  "%s"  (%s)', label, off, off2, hex(p2), len, s, codes)
            found = found + 1
          end
        end
      end
    end
  end
  if found == 0 then out('    %s：沒有找到像 FString 的欄位', label) end
end

local function dumpQwords(base, size, label)
  local parts = {}
  for off = 0, size - 8, 8 do
    local v = rq(base + off)
    local tag = ''
    if inMod(v) then tag = string.format('(mod+%X)', v - modBase) end
    parts[#parts + 1] = string.format('+%02X=%s%s', off, hex(v), tag)
    if #parts == 4 then out('    %s %s', label, table.concat(parts, '  ')); parts = {} end
  end
  if #parts > 0 then out('    %s %s', label, table.concat(parts, '  ')) end
end

-- ---------- 找卡片管理物件（vtable 掃描） ----------
local function tarr(p)
  local d, n, m = rq(p), ri(p + 8), ri(p + 12)
  if n and m and n >= 0 and n <= m and m <= 256 and (n == 0 or okPtr(d)) then return d, n end
end
local function validMgr(m)
  if not isObj(m) then return false end
  local dd, dn = tarr(m + 0x2F0)
  local hd, hn = tarr(m + 0x300)
  if not (dd and hn and dn >= 1 and dn <= 32 and hn >= 1 and hn <= 64) then return false end
  local cls = rq(rq(dd) + 0x10)
  for i = 0, dn - 1 do
    local c = rq(dd + i * 8)
    if not (isObj(c) and rq(c + 0x10) == cls) then return false end
  end
  return true
end
local function scanQ(v)
  local ms = createMemScan()
  ms.firstScan(soExactValue, vtQword, rtTruncated, string.format('%X', v), '',
    0, 0x7FFFFFFFFFFF, '+W-C', fsmAligned, '8', true, true, false, false)
  ms.waitTillDone()
  local fl = createFoundList(ms); fl.initialize()
  local res = {}
  for i = 0, math.min(fl.Count, 5000) - 1 do res[#res + 1] = tonumber(fl[i], 16) end
  fl.destroy(); ms.destroy()
  return res
end

local mgr
for _, a in ipairs(scanQ(modBase + MGR_VT_OFF)) do
  if validMgr(a) then mgr = a; break end
end
if not mgr then
  print('找不到卡片管理物件：確認在對決中、手上有詭計卡。vtable 偏移可能因改版失效。')
  return
end

-- ---------- 卡片目錄：每個 ID 留最多 2 個物件（定義優先） ----------
local dd, dn = tarr(mgr + 0x2F0)
local hd, hn = tarr(mgr + 0x300)
local cls = rq(rq(dd) + 0x10)
local deck, hand = {}, {}
for i = 0, dn - 1 do local c = rq(dd + i * 8); if c then deck[c] = true end end
for i = 0, hn - 1 do local c = rq(hd + i * 8); if c then hand[c] = true end end

local byId, total = {}, 0
for _, a in ipairs(scanQ(cls)) do
  local o = a - 0x10
  if isObj(o) then
    local id = ri(o + 0x34)
    if id and id >= 0 and id < 1000 then
      total = total + 1
      byId[id] = byId[id] or {}
      local t = byId[id]
      if deck[o] then table.insert(t, 1, o) elseif #t < 2 then t[#t + 1] = o end
    end
  end
end
local ids = {}
for id in pairs(byId) do ids[#ids + 1] = id end
table.sort(ids)

out('PUKEY 詭計卡名稱傾印  %s', os.date('%Y-%m-%d %H:%M:%S'))
out('modBase=%s  mgr=%s  SkillClass=%s  卡片物件總數=%d  ID 數=%d', hex(modBase), hex(mgr), hex(cls), total, #ids)
local hs = {}
for i = 0, hn - 1 do local c = rq(hd + i * 8); hs[#hs + 1] = tostring(c and ri(c + 0x34)) end
out('手牌 ID（不一定可靠）：%s', table.concat(hs, ' '))
out('')

for _, id in ipairs(ids) do
  for k, o in ipairs(byId[id]) do
    local tag = deck[o] and '牌組定義' or (hand[o] and '手牌' or '其他')
    out('==== ID=%d  物件#%d @%s（%s） ====', id, k, hex(o), tag)
    -- FText = { ITextData* Object; FReferenceController* Controller; uint32 Flags }
    local ft = o + 0x38
    dumpQwords(ft, 0x18, 'FText ')
    local td = rq(ft)
    if okPtr(td) then
      local vt = rq(td)
      out('    ITextData @%s  vtable=%s', hex(td), inMod(vt) and string.format('mod+%X', vt - modBase) or hex(vt))
      dumpQwords(td, 0x80, 'TD   ')
      probeBlock(td, 0x80, 'TD')
    else
      out('    FText 的資料指標無效')
    end
    -- SkillDataMap (Skill+A8)：TMap，元素 Key(+0) Value(+8)，Value+10 = SkillName
    local md, mn = rq(o + 0xA8), ri(o + 0xB0)
    out('    SkillDataMap data=%s num=%s', hex(md), tostring(mn))
    if okPtr(md) and mn and mn > 0 and mn < 20 then
      dumpQwords(md, 0x40, 'Map[0]')
      probeBlock(md, 0x40, 'Map[0]')
    end
    out('')
  end
end

local f = io.open(OUT_FILE, 'w')
if f then
  f:write('\239\187\191')                          -- UTF-8 BOM，讓記事本正確顯示
  f:write(table.concat(lines, '\r\n')); f:close()
  print(string.format('完成：%d 種 ID，結果寫到 %s', #ids, OUT_FILE))
else
  print('寫檔失敗，改印在這裡：')
  for _, l in ipairs(lines) do print(l) end
end
