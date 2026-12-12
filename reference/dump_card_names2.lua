-- ============================================================
-- PUKEY GODDESS SHOT TRICK - 傾印詭計卡名稱 第二版（深層指標搜尋）
-- 第一版發現 ItemName 的 ITextData（vtable mod+6943218）只有 0x30 大小，
-- +18/+20 是 TSharedRef（物件, 控制器），很像 String Table 的文字：
--   ITextData → StringTableReferenceData → StringTableEntry → FString
-- 這版從 ITextData 出發，往下追 4 層指標，把每一層的每個欄位都試成 FString，並印出路徑。
-- 使用方式：同第一版（CE 附加遊戲 → 對決中、手上有詭計卡 → Lua Engine 貼上 → Execute）
-- 結果寫到 D:\PGST-Trainer\reference\card_names_dump2.txt
-- 只讀取記憶體，不寫入任何東西
-- ============================================================

local OUT_FILE   = [[D:\PGST-Trainer\reference\card_names_dump2.txt]]
local MGR_VT_OFF = 0x790C350
local MAX_DEPTH  = 4       -- 從 ITextData 往下追幾層
local NODE_SPAN  = 0x48    -- 每個節點檢查前幾個 byte
local MAX_NODES  = 1500    -- 每張卡最多走訪幾個節點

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
  lines[#lines + 1] = select('#', ...) > 0 and string.format(fmt, ...) or fmt
end

-- FString：+0 wchar_t*，+8 Num（含結尾 0），+C Max
-- 回傳 文字, 碼點, 長度, 是否疑似誤判（資料本身看起來是指標）
local function readFString(p)
  local data, n, m = rq(p), ri(p and p + 8), ri(p and p + 12)
  if not (data and data > 0x10000 and data < 0x7FFFFFFFFFFF and data % 2 == 0) then return nil end
  if not (n and m and n >= 2 and n <= 600 and m >= n and m < 8192) then return nil end
  local b = readBytes(data, n * 2, true)
  if not b or #b < n * 2 then return nil end
  local cps = {}
  for i = 0, n - 1 do cps[#cps + 1] = b[i * 2 + 1] + b[i * 2 + 2] * 256 end
  if cps[n] ~= 0 then return nil end
  local s, codes, i = {}, {}, 1
  while i < n do
    local c = cps[i]
    if c == 0 then return nil end
    if c == 10 then s[#s + 1] = '\\n'
    elseif c == 13 then s[#s + 1] = '\\r'
    elseif c == 9 then s[#s + 1] = '\\t'
    elseif c < 0x20 then return nil
    else
      if c >= 0xD800 and c <= 0xDBFF and cps[i + 1] and cps[i + 1] >= 0xDC00 and cps[i + 1] <= 0xDFFF then
        c = 0x10000 + (c - 0xD800) * 0x400 + (cps[i + 1] - 0xDC00); i = i + 1
      end
      s[#s + 1] = utf8.char(c)
    end
    if #codes < 8 then codes[#codes + 1] = string.format('U+%04X', c) end
    i = i + 1
  end
  local suspect = okPtr(rq(data)) and n <= 5     -- 短、而且內容是指標 → 多半是 TArray 被誤認
  return table.concat(s), table.concat(codes, ' '), n - 1, suspect
end

-- 從 root 開始廣度優先，每個節點的每個 8-byte 欄位：
--   1. 試著當 FString 讀
--   2. 是指標（且不指向模組裡的程式碼/vtable）就加入佇列
local function findStrings(root)
  local seen, queue, head, hits = { [root] = true }, { { root, 'TD', 0 } }, 1, 0
  while head <= #queue and head <= MAX_NODES do
    local node, path, depth = queue[head][1], queue[head][2], queue[head][3]
    head = head + 1
    for off = 0, NODE_SPAN - 8, 8 do
      local s, codes, len, suspect = readFString(node + off)
      if s then
        out('    %s+%X  len=%d  "%s"  (%s)%s', path, off, len, s, codes, suspect and '  ※疑似誤判' or '')
        hits = hits + 1
      end
      if depth < MAX_DEPTH then
        local p = rq(node + off)
        if okPtr(p) and not inMod(p) and not seen[p] then
          seen[p] = true
          queue[#queue + 1] = { p, string.format('%s+%X→', path, off), depth + 1 }
        end
      end
    end
  end
  if hits == 0 then out('    （%d 層內沒有找到字串，走訪 %d 個節點）', MAX_DEPTH, head - 1) end
end

-- ---------- 找卡片管理物件與卡片目錄（同第一版） ----------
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
if not mgr then print('找不到卡片管理物件：確認在對決中、手上有詭計卡。') return end

local dd, dn = tarr(mgr + 0x2F0)
local cls = rq(rq(dd) + 0x10)
local deck = {}
for i = 0, dn - 1 do local c = rq(dd + i * 8); if c then deck[c] = true end end

-- 每個 ID 只取一個物件：牌組定義優先，其次是 ItemName 的 vtable 跟大多數卡一樣的那個
local byId = {}
for _, a in ipairs(scanQ(cls)) do
  local o = a - 0x10
  if isObj(o) then
    local id = ri(o + 0x34)
    if id and id >= 0 and id < 1000 then
      local td = rq(o + 0x38)
      local tdvt = okPtr(td) and rq(td)
      local good = tdvt and inMod(tdvt)
      local cur = byId[id]
      if not cur or deck[o] or (good and not cur.good and not deck[cur.o]) then
        byId[id] = { o = o, good = good, td = td, vt = tdvt }
      end
    end
  end
end
local ids = {}
for id in pairs(byId) do ids[#ids + 1] = id end
table.sort(ids)

out('PUKEY 詭計卡名稱傾印 v2  %s', os.date('%Y-%m-%d %H:%M:%S'))
out('modBase=%s  mgr=%s  SkillClass=%s  ID 數=%d  深度=%d', hex(modBase), hex(mgr), hex(cls), #ids, MAX_DEPTH)
out('')
for _, id in ipairs(ids) do
  local e = byId[id]
  out('==== ID=%d  @%s%s  ITextData=%s vtable=%s ====', id, hex(e.o), deck[e.o] and '（牌組定義）' or '',
    hex(e.td), e.vt and inMod(e.vt) and string.format('mod+%X', e.vt - modBase) or hex(e.vt))
  if okPtr(e.td) then findStrings(e.td) else out('    ITextData 指標無效') end
  out('')
end

local f = io.open(OUT_FILE, 'w')
if f then
  f:write('\239\187\191')
  f:write(table.concat(lines, '\r\n')); f:close()
  print(string.format('完成：%d 種 ID，結果寫到 %s', #ids, OUT_FILE))
else
  for _, l in ipairs(lines) do print(l) end
end
