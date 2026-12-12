-- ============================================================
-- PUKEY GODDESS SHOT TRICK - 傾印詭計卡名稱 第四版（用 FTextId 查表）
-- 第三版確認：ItemName 是 String Table 參照，ITextData+18 = 參照資料 R
--   R+08 = 字串表名稱 (FName)    R+10 低 32 位元 = Key 索引
--   R+18 = 字串表條目（只有被遊戲用過才會有）：條目+10 = 日文原文 FString，條目+20 = FTextId(ns, key)
--   R+28 = 顯示字串快取（只有被用過才有）：快取+8 = 中文 FString
-- 沒被用過的卡快取是 0，所以這版改成：用 FTextId = (Key<<32)|Namespace 在記憶體裡搜尋，
-- 找到字串表條目（日文）和翻譯表的條目（中文），並把周圍結構印出來。
-- 使用方式：同前幾版。結果寫到 D:\PGST-Trainer\reference\card_names_dump4.txt
-- 只讀取記憶體，不寫入任何東西
-- ============================================================

local OUT_FILE   = [[D:\PGST-Trainer\reference\card_names_dump4.txt]]
local MGR_VT_OFF = 0x790C350
local TD_VT_OFF  = 0x6943218          -- String Table 參照文字的 ITextData vtable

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

local function readFString(p)
  local data, n, m = rq(p), ri(p and p + 8), ri(p and p + 12)
  if not (data and data > 0x10000 and data < 0x7FFFFFFFFFFF and data % 2 == 0) then return nil end
  if not (n and m and n >= 2 and n <= 600 and m >= n and m < 8192) then return nil end
  local b = readBytes(data, n * 2, true)
  if not b or #b < n * 2 then return nil end
  local s, i = {}, 0
  while i < n - 1 do
    local c = b[i * 2 + 1] + b[i * 2 + 2] * 256
    if c == 0 then return nil end
    if c == 10 then s[#s + 1] = '\\n' elseif c == 13 then s[#s + 1] = '\\r'
    elseif c < 0x20 then return nil
    else
      local c2 = b[i * 2 + 3] and (b[i * 2 + 3] + b[i * 2 + 4] * 256)
      if c >= 0xD800 and c <= 0xDBFF and c2 and c2 >= 0xDC00 and c2 <= 0xDFFF then
        c = 0x10000 + (c - 0xD800) * 0x400 + (c2 - 0xDC00); i = i + 1
      end
      s[#s + 1] = utf8.char(c)
    end
    i = i + 1
  end
  if b[(n - 1) * 2 + 1] ~= 0 or b[(n - 1) * 2 + 2] ~= 0 then return nil end
  if okPtr(rq(data)) and n <= 5 then return nil end
  return table.concat(s)
end

-- 在 base 周圍（-before ~ +after）找 FString：內嵌、指標→FString、指標→+8 FString
local function probeAround(base, before, after)
  local res = {}
  for off = -before, after - 8, 8 do
    local a = base + off
    local s = readFString(a)
    if s then res[#res + 1] = string.format('%+X:"%s"', off, s) end
    local p = rq(a)
    if okPtr(p) and not inMod(p) then
      for _, o2 in ipairs({ 0, 8, 0x10 }) do
        s = readFString(p + o2)
        if s then res[#res + 1] = string.format('%+X→+%X:"%s"', off, o2, s) end
      end
    end
  end
  return res
end

local function dumpRaw(base, before, after)
  local parts = {}
  for off = -before, after - 8, 8 do
    local v = rq(base + off)
    parts[#parts + 1] = string.format('%+X=%s%s', off, hex(v), inMod(v) and string.format('(mod+%X)', v - modBase) or '')
    if #parts == 4 then out('        %s', table.concat(parts, '  ')); parts = {} end
  end
  if #parts > 0 then out('        %s', table.concat(parts, '  ')) end
end

local function scan(valueHex, vt, align, limit)
  local ms = createMemScan()
  ms.firstScan(soExactValue, vt, rtTruncated, valueHex, '',
    0, 0x7FFFFFFFFFFF, '', fsmAligned, align, true, true, false, false)   -- 包含唯讀記憶體
  ms.waitTillDone()
  local fl = createFoundList(ms); fl.initialize()
  local res = {}
  for i = 0, math.min(fl.Count, limit) - 1 do res[#res + 1] = tonumber(fl[i], 16) end
  local total = fl.Count
  fl.destroy(); ms.destroy()
  return res, total
end

-- ---------- 卡片目錄 ----------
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

local mgr
for _, a in ipairs((scan(string.format('%X', modBase + MGR_VT_OFF), vtQword, '8', 5000))) do
  if validMgr(a) then mgr = a; break end
end
if not mgr then print('找不到卡片管理物件：確認在對決中、手上有詭計卡。') return end
local dd = rq(mgr + 0x2F0)
local cls = rq(rq(dd) + 0x10)

-- 每個 ID 取一個 ItemName 是 String Table 參照的物件
local cards = {}
for _, a in ipairs((scan(string.format('%X', cls), vtQword, '8', 5000))) do
  local o = a - 0x10
  if isObj(o) then
    local id = ri(o + 0x34)
    local td = rq(o + 0x38)
    if id and id >= 0 and id < 1000 and okPtr(td) and rq(td) == modBase + TD_VT_OFF then
      local r = rq(td + 0x18)
      if okPtr(r) and not cards[id] then
        cards[id] = { o = o, td = td, r = r, table = rq(r + 8), key = ri(r + 0x10), entry = rq(r + 0x18), disp = rq(r + 0x28) }
      end
    end
  end
end
local ids = {}
for id in pairs(cards) do ids[#ids + 1] = id end
table.sort(ids)

out('PUKEY 詭計卡名稱傾印 v4  %s', os.date('%Y-%m-%d %H:%M:%S'))
out('modBase=%s  mgr=%s  ID 數=%d', hex(modBase), hex(mgr), #ids)
out('')

-- ---------- 1. 每張卡的參照資料，順便找 Namespace 索引 ----------
local ns
out('==== 參照資料 ====')
for _, id in ipairs(ids) do
  local c = cards[id]
  local src, disp = '-', '-'
  if okPtr(c.entry) then
    src = readFString(c.entry + 0x10) or '?'
    local tid = rq(c.entry + 0x20)
    if tid then
      local n0, k0 = tid & 0xFFFFFFFF, (tid >> 32) & 0xFFFFFFFF
      if k0 == c.key then ns = ns or n0 end
    end
  end
  if okPtr(c.disp) then disp = readFString(c.disp + 8) or '?' end
  out('ID=%-4d table=%s key=%s  快取：原文=%s  中文=%s', id, hex(c.table), hex(c.key), src, disp)
end
out('')
if not ns then
  out('沒有任何一張卡已經被解析過，找不到 Namespace 索引。請在遊戲裡看一下詭計卡說明後再跑一次。')
else
  out('Namespace 索引 = %s', hex(ns))
end
out('')

-- ---------- 2. 用 FTextId 搜尋每張卡 ----------
if ns then
  for _, id in ipairs(ids) do
    local c = cards[id]
    local tid = string.format('%08X%08X', c.key, ns)
    local hits, total = scan(tid, vtQword, '4', 12)
    out('==== ID=%d  FTextId=%s  找到 %d 處 ====', id, tid, total)
    for i, h in ipairs(hits) do
      local strs = probeAround(h, 0x20, 0x40)
      out('  [%d] @%s  %s', i, hex(h), #strs > 0 and table.concat(strs, '  ') or '（附近沒有字串）')
      if id == ids[1] or id == ids[2] then dumpRaw(h, 0x20, 0x40) end   -- 前兩張印原始資料，供分析結構
    end
    out('')
  end
end

local f = io.open(OUT_FILE, 'w')
if f then
  f:write('\239\187\191')
  f:write(table.concat(lines, '\r\n')); f:close()
  print(string.format('完成：%d 種 ID，結果寫到 %s', #ids, OUT_FILE))
else
  for _, l in ipairs(lines) do print(l) end
end
