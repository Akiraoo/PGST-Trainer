-- ============================================================
-- PUKEY GODDESS SHOT TRICK - 傾印詭計卡名稱 第三版（原始結構比對）
-- 第二版只有 ID=1 找到卡名：TD+18 → +28 → +8 = 「檢查」（FString）
-- 其他 ID 在同樣路徑上沒有字串，所以這版做兩件事：
--   1. 把每張卡從 ITextData 往下 3 層的原始 qword 都印出來，好比對結構差在哪
--   2. 字串搜尋除了 FString，也找「直接指向 UTF-16 字串」的指標（wchar_t*）
-- 使用方式：同前兩版。結果寫到 D:\PGST-Trainer\reference\card_names_dump3.txt
-- 只讀取記憶體，不寫入任何東西
-- ============================================================

local OUT_FILE   = [[D:\PGST-Trainer\reference\card_names_dump3.txt]]
local MGR_VT_OFF = 0x790C350
local TREE_DEPTH = 3       -- 原始結構印幾層
local TREE_SPAN  = 0x40    -- 每個節點印幾個 byte
local STR_DEPTH  = 4       -- 字串搜尋追幾層
local STR_SPAN   = 0x48
local MAX_NODES  = 1500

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

-- UTF-16 碼點陣列 → 文字（遇到控制字元回傳 nil）
local function decode(cps, n)
  local s, codes, i = {}, {}, 1
  while i <= n do
    local c = cps[i]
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
  return table.concat(s), table.concat(codes, ' ')
end

-- FString：+0 wchar_t*，+8 Num（含結尾 0），+C Max
local function readFString(p)
  local data, n, m = rq(p), ri(p and p + 8), ri(p and p + 12)
  if not (data and data > 0x10000 and data < 0x7FFFFFFFFFFF and data % 2 == 0) then return nil end
  if not (n and m and n >= 2 and n <= 600 and m >= n and m < 8192) then return nil end
  local b = readBytes(data, n * 2, true)
  if not b or #b < n * 2 then return nil end
  local cps = {}
  for i = 0, n - 1 do cps[#cps + 1] = b[i * 2 + 1] + b[i * 2 + 2] * 256 end
  if cps[n] ~= 0 then return nil end
  local s, codes = decode(cps, n - 1)
  if not s then return nil end
  local suspect = okPtr(rq(data)) and n <= 5
  return s, codes, n - 1, suspect
end

-- wchar_t*：直接指向以 0 結尾的 UTF-16 字串（至少 2 個字、最多 200 個字）
local function readWStr(p)
  if not (p and p > 0x10000 and p < 0x7FFFFFFFFFFF and p % 2 == 0) then return nil end
  local b = readBytes(p, 402, true)
  if not b then return nil end
  local cps = {}
  for i = 0, 200 do
    local c = (b[i * 2 + 1] or 0) + (b[i * 2 + 2] or 0) * 256
    if c == 0 then break end
    cps[#cps + 1] = c
  end
  if #cps < 2 or #cps >= 200 then return nil end
  -- 要有至少一個「看得懂」的字：ASCII 字母數字、假名、CJK
  local readable = false
  for _, c in ipairs(cps) do
    if (c >= 0x30 and c <= 0x7A) or (c >= 0x3040 and c <= 0x30FF) or (c >= 0x4E00 and c <= 0x9FFF) then readable = true end
    if c >= 0xE000 and c <= 0xF8FF then return nil end   -- 私用區 → 不是文字
  end
  if not readable then return nil end
  local s, codes = decode(cps, #cps)
  if not s then return nil end
  if okPtr(rq(p)) then return nil end                    -- 內容本身是指標 → 誤判
  return s, codes, #cps
end

-- ---------- 1. 原始結構樹 ----------
local function dumpTree(root)
  local seen, queue, head = { [root] = true }, { { root, 'TD', 0 } }, 1
  while head <= #queue and head <= 40 do
    local node, path, depth = queue[head][1], queue[head][2], queue[head][3]
    head = head + 1
    local parts = {}
    for off = 0, TREE_SPAN - 8, 8 do
      local v = rq(node + off)
      local tag = inMod(v) and string.format('(mod+%X)', v - modBase) or ''
      parts[#parts + 1] = string.format('+%02X=%s%s', off, hex(v), tag)
      if depth < TREE_DEPTH and okPtr(v) and not inMod(v) and not seen[v] then
        seen[v] = true
        queue[#queue + 1] = { v, string.format('%s+%X→', path, off), depth + 1 }
      end
    end
    out('    [%s] @%s', path, hex(node))
    out('        %s', table.concat(parts, '  ', 1, 4))
    out('        %s', table.concat(parts, '  ', 5, 8))
  end
end

-- ---------- 2. 字串搜尋（FString + wchar_t*） ----------
local function findStrings(root)
  local seen, queue, head, hits = { [root] = true }, { { root, 'TD', 0 } }, 1, 0
  while head <= #queue and head <= MAX_NODES do
    local node, path, depth = queue[head][1], queue[head][2], queue[head][3]
    head = head + 1
    for off = 0, STR_SPAN - 8, 8 do
      local s, codes, len, suspect = readFString(node + off)
      if s and not suspect then
        out('    %s+%X  [FString] len=%d  "%s"  (%s)', path, off, len, s, codes); hits = hits + 1
      end
      local p = rq(node + off)
      if p and not inMod(p) then
        s, codes, len = readWStr(p)
        if s then out('    %s+%X  [wchar*→%s] len=%d  "%s"  (%s)', path, off, hex(p), len, s, codes); hits = hits + 1 end
      end
      if depth < STR_DEPTH and okPtr(p) and not inMod(p) and not seen[p] then
        seen[p] = true
        queue[#queue + 1] = { p, string.format('%s+%X→', path, off), depth + 1 }
      end
    end
  end
  if hits == 0 then out('    （%d 層內沒有找到字串，走訪 %d 個節點）', STR_DEPTH, head - 1) end
end

-- ---------- 找卡片管理物件與卡片目錄 ----------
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

out('PUKEY 詭計卡名稱傾印 v3  %s', os.date('%Y-%m-%d %H:%M:%S'))
out('modBase=%s  mgr=%s  SkillClass=%s  ID 數=%d', hex(modBase), hex(mgr), hex(cls), #ids)
out('')
for _, id in ipairs(ids) do
  local e = byId[id]
  out('==== ID=%d  @%s%s  ITextData=%s vtable=%s ====', id, hex(e.o), deck[e.o] and '（牌組定義）' or '',
    hex(e.td), e.vt and inMod(e.vt) and string.format('mod+%X', e.vt - modBase) or hex(e.vt))
  if okPtr(e.td) then
    out('  -- 字串 --')
    findStrings(e.td)
    out('  -- 原始結構（%d 層）--', TREE_DEPTH)
    dumpTree(e.td)
  else
    out('    ITextData 指標無效')
  end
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
