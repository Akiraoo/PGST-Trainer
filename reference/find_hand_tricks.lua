-- ============================================================
-- PUKEY GODDESS SHOT TRICK - 找出「手上的詭計卡」陣列 + 列出所有卡片物件
-- 使用方式:
--   1. CE 附加遊戲，載入 bbfox 的 .CT
--   2. 進入對決，手上要有詭計卡
--   3. 勾選表裡的「Get Player DrinkStatus (during duel)」（需要它註冊的 gworld 符號）
--   4. Ctrl+Alt+L 開 Lua Engine，貼上整段後按 Execute
--   5. 把輸出全部複製貼回給 Claude
-- 只讀取記憶體，不寫入任何東西
-- ============================================================

local OBJ_SCAN_SIZE = 0x800   -- 每個物件掃描的位元組數
local MAX_NODES     = 4000    -- BFS 最多走訪物件數
local MAX_DEPTH     = 3

local function rq(a) if not a or a == 0 then return nil end return readQword(a) end
local function ri(a) if not a or a == 0 then return nil end return readInteger(a) end
local function hex(a) return a and string.format('%X', a) or 'nil' end

local function okPtr(p)
  return p and p > 0x10000 and p < 0x7FFFFFFFFFFF and (p % 8 == 0)
end

-- ---------- 模組範圍（用 vtable 判斷是不是 UObject） ----------
local modBase = getAddressSafe(process)
local modSize = getModuleSize(process)
if not modBase or not modSize then print('找不到遊戲模組，CE 有附加到遊戲嗎？') return end
local function inModule(p) return p and p >= modBase and p < modBase + modSize end
local function isObj(p)
  if not okPtr(p) then return false end
  local vt = rq(p)
  return vt and inModule(vt)
end

-- ---------- 解析玩家指標鏈 ----------
local g = getAddressSafe('gworld_addr_5AAB5F')
if not g then print('沒有 gworld 符號：請先勾選「Get Player DrinkStatus (during duel)」') return end
local world  = rq(g)
local gs     = rq(world + 0x1B0)
local paData = rq(gs + 0x2C0)
local ps     = rq(paData)
local pawn   = rq(ps + 0x320)
local ds     = pawn and rq(pawn + 0x340)
print(string.format('World=%s GameState=%s PlayerState=%s Pawn=%s DrinkerStatus=%s',
  hex(world), hex(gs), hex(ps), hex(pawn), hex(ds)))
if not ds then print('抓不到 DrinkerStatus，確定在對決中嗎？') return end

-- ---------- 讀 FText 名稱（啟發式） ----------
local function cleanStr(s)
  if not s or #s == 0 or #s > 300 then return nil end
  if s:find('[%z\1-\31]') then return nil end
  return s
end
local function tryFString(p)
  local data, n = rq(p), ri(p and p + 8)
  if okPtr(data) and n and n > 1 and n < 150 then
    return cleanStr(readString(data, n * 2, true))
  end
end
local function readFText(addr)
  local td = rq(addr)
  if not okPtr(td) then return nil end
  for off = 0x8, 0x70, 8 do
    local s = tryFString(td + off)              -- 直接內嵌的 FString
    if s then return s end
    local p = rq(td + off)
    if okPtr(p) then
      s = tryFString(p)                          -- 指向 FString 的指標
      if s then return s end
    end
  end
end

-- ---------- 從 DrinkHistory 收集已知詭計卡物件，取得它們的 Class ----------
local skillClass = {}
local knownSkills = {}
local function addKnown(sk)
  if isObj(sk) then
    local cls = rq(sk + 0x10)
    if cls then skillClass[cls] = true; knownSkills[sk] = true end
  end
end
do
  local mapData, mapNum = rq(ds + 0x138), ri(ds + 0x140)
  if mapData and mapNum and mapNum < 200 then
    for i = 0, mapNum - 1 do
      local e = mapData + i * 0x20
      local drinks, dn = rq(e + 0x8), ri(e + 0x10)
      if okPtr(drinks) and dn and dn > 0 and dn < 100 then
        for j = 0, dn - 1 do
          local drink = rq(drinks + j * 8)
          if isObj(drink) then
            local as, an = rq(drink + 0x90), ri(drink + 0x98)
            if okPtr(as) and an and an > 0 and an < 50 then
              for k = 0, an - 1 do addKnown(rq(as + k * 0x10)) end
            end
          end
        end
      end
    end
  end
end

-- 也接受子類別（UStruct::SuperStruct 在 UE5 通常是 +0x40）
local function isSkill(p)
  if not isObj(p) then return false end
  local cls = rq(p + 0x10)
  for _ = 1, 5 do
    if not cls then return false end
    if skillClass[cls] then return true end
    cls = rq(cls + 0x40)
  end
  return false
end

local nClass = 0
for c in pairs(skillClass) do nClass = nClass + 1; print('已知詭計卡 Class: ' .. hex(c)) end
if nClass == 0 then
  print('DrinkHistory 裡找不到任何詭計卡物件 → 先喝一杯有附帶詭計的酒再執行一次')
  return
end

local function cardInfo(sk)
  local id = ri(sk + 0x34) or -1
  local name = readFText(sk + 0x38) or '?'
  local sealed = readBytes(sk + 0x130, 1) or -1
  local facedown = readBytes(sk + 0x131, 1) or -1
  return string.format('ID=%d 名稱=%s 封印=%d 蓋牌=%d @%s', id, name, sealed, facedown, hex(sk))
end

-- ---------- BFS：從玩家相關物件出發找「詭計卡指標陣列」 ----------
local function q8(t, i) -- t 為 1-based byte table, i 為 0-based offset
  local v = 0
  for b = 7, 0, -1 do v = v * 256 + (t[i + b + 1] or 0) end
  return v
end
local function d4(t, i)
  local v = 0
  for b = 3, 0, -1 do v = v * 256 + (t[i + b + 1] or 0) end
  if v >= 0x80000000 then v = v - 0x100000000 end
  return v
end

local visited, queue, head = {}, {}, 1
local function push(p, depth, from)
  if not visited[p] then visited[p] = true; queue[#queue + 1] = { p, depth, from } end
end
push(ds, 0, 'DrinkerStatus'); push(pawn, 0, 'Pawn'); push(ps, 0, 'PlayerState')
push(gs, 0, 'GameState'); push(world, 0, 'World')

local found = {}
local nodes = 0
while head <= #queue and nodes < MAX_NODES do
  local obj, depth, from = queue[head][1], queue[head][2], queue[head][3]
  head = head + 1; nodes = nodes + 1
  local t = readBytes(obj, OBJ_SCAN_SIZE, true)
  if t then
    for off = 0x28, OBJ_SCAN_SIZE - 0x10, 8 do
      local v = q8(t, off)
      -- TArray 偵測：data, num, max
      local num, max = d4(t, off + 8), d4(t, off + 12)
      if okPtr(v) and num >= 1 and num <= max and max <= 256 then
        for _, stride in ipairs({ 8, 0x10 }) do
          local hits, list = 0, {}
          for i = 0, math.min(num, 64) - 1 do
            local el = rq(v + i * stride)
            if isSkill(el) then hits = hits + 1; list[#list + 1] = el end
          end
          if hits > 0 then
            local key = v .. ':' .. stride
            if not found[key] then
              found[key] = true
              print(string.format('\n[候選陣列] 擁有者=%s(%s) 偏移=+%X  陣列=%s  數量=%d/%d  步距=0x%X  命中=%d',
                hex(obj), from, off, hex(v), num, max, stride, hits))
              for idx, el in ipairs(list) do print(string.format('   [%d] %s', idx - 1, cardInfo(el))) end
            end
          end
        end
        -- 物件陣列的元素也往下走（例如 Actor 陣列）
        if depth < MAX_DEPTH then
          for i = 0, math.min(num, 32) - 1 do
            local el = rq(v + i * 8)
            if isObj(el) and not isSkill(el) then push(el, depth + 1, from .. string.format('+%X[%d]', off, i)) end
          end
        end
      end
      if depth < MAX_DEPTH and isObj(v) and not isSkill(v) then
        push(v, depth + 1, from .. string.format('+%X', off))
      end
    end
  end
end
print(string.format('\nBFS 完成，走訪 %d 個物件', nodes))

-- ---------- 列出記憶體中所有詭計卡物件（卡片目錄，之後替換用） ----------
print('\n===== 記憶體中所有詭計卡物件 =====')
local catalog = {}
for cls in pairs(skillClass) do
  local ms = createMemScan()
  ms.firstScan(soExactValue, vtQword, rtTruncated, string.format('%X', cls), '',
    0, 0x7FFFFFFFFFFF, '+W-C', fsmAligned, '8', true, true, false, false)
  ms.waitTillDone()
  local fl = createFoundList(ms)
  fl.initialize()
  for i = 0, fl.Count - 1 do
    local obj = tonumber(fl[i], 16) - 0x10
    if isObj(obj) then
      local id = ri(obj + 0x34) or -1
      catalog[id] = catalog[id] or {}
      table.insert(catalog[id], obj)
    end
  end
  fl.destroy(); ms.destroy()
end
local ids = {}
for id in pairs(catalog) do ids[#ids + 1] = id end
table.sort(ids)
for _, id in ipairs(ids) do
  local objs = catalog[id]
  local addrs = {}
  for i = 1, math.min(#objs, 4) do addrs[#addrs + 1] = hex(objs[i]) end
  print(string.format('ID=%d  名稱=%s  實例數=%d  位址=%s', id,
    readFText(objs[1] + 0x38) or '?', #objs, table.concat(addrs, ', ')))
end
print('\n完成。請把上面全部輸出貼回來。')
