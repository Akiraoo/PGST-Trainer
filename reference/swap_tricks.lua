-- ============================================================
-- PUKEY GODDESS SHOT TRICK - 詭計卡查看 / 替換工具
-- 前置：CE 附加遊戲、在對決中、已勾選「Get Player DrinkStatus (during duel)」
-- Ctrl+Alt+L 貼上整段 → Execute 一次（載入函式）
-- 之後在 Lua Engine 下方的輸入框打指令：
--   tricks()                  列出手牌候選陣列 + 所有可用的詭計卡 ID
--   swapTrick(0x2F0, 0, 5)    把 +2F0 陣列第 0 張換成 ID=5
--   swapHand(0, 5)            把手牌第 0 張換成 ID=5（已確認有效的 ptr 模式）
--   swapAll(5)                整手都換成 ID=5
--   refresh()                 換新的一場對決後重建卡片目錄
--   autoHand({4})             自動模式：手牌一直維持 ID=4（死掉重開也有效）
--   stopAuto()                關閉自動模式
--   undoTrick()               還原上一次替換
-- ============================================================

local function rq(a) if not a or a == 0 then return nil end return readQword(a) end
local function ri(a) if not a or a == 0 then return nil end return readInteger(a) end
local function hex(a) return a and string.format('%X', a) or 'nil' end
local function okPtr(p) return p and p > 0x10000 and p < 0x7FFFFFFFFFFF and p % 8 == 0 end

local modBase, modSize = getAddressSafe(process), getModuleSize(process)
local function isObj(p)
  if not okPtr(p) then return false end
  local vt = rq(p)
  return vt and vt >= modBase and vt < modBase + modSize
end

-- 解析 DrinkerStatus → 卡片管理物件 (DrinkerStatus+5C8)
-- ===== 找卡片管理物件（有手牌 +300 / 牌組 +2F0 的那個物件）=====
local function tarr(p)
  local d, n, m = rq(p), ri(p + 8), ri(p + 12)
  if n and m and n >= 0 and n <= m and m <= 256 and (n == 0 or okPtr(d)) then return d, n end
end
-- strict=true 用在「搜尋」：手牌必須有牌、牌組和手牌是同一類別的卡
local function validMgr(m, strict)
  if not isObj(m) then return false end
  local dd, dn = tarr(m + 0x2F0)
  local hd, hn = tarr(m + 0x300)
  if not (dd and hn and dn >= 1 and dn <= 32 and hn <= 64) then return false end
  if strict and hn < 1 then return false end
  local c0 = rq(dd)
  if not isObj(c0) then return false end
  local cls = rq(c0 + 0x10)
  local nonzero = false
  for i = 0, dn - 1 do
    local c = rq(dd + i * 8)
    if not (isObj(c) and rq(c + 0x10) == cls) then return false end
    local id = ri(c + 0x34)
    if not (id and id >= 0 and id < 1000) then return false end
    if id ~= 0 then nonzero = true end
  end
  if strict and not nonzero then return false end
  for i = 0, math.min(hn, 8) - 1 do
    local c = rq(hd + i * 8)
    if not (isObj(c) and rq(c + 0x10) == cls) then return false end
    local id = ri(c + 0x34)
    if not (id and id >= 0 and id < 1000) then return false end
  end
  return true
end

local vtFile = (os.getenv('TEMP') or '.') .. '\\pukey_trick_mgr_vt.txt'
local MGR_VT_OFF = nil
do local f = io.open(vtFile, 'r'); if f then MGR_VT_OFF = tonumber(f:read('*l') or '', 16); f:close() end end
local function rememberVT(m)
  local off = rq(m) - modBase
  if off ~= MGR_VT_OFF then
    MGR_VT_OFF = off
    local f = io.open(vtFile, 'w'); if f then f:write(string.format('%X', off)); f:close() end
  end
end

local function scanByVT()
  if not MGR_VT_OFF then return end
  local ms = createMemScan()
  ms.firstScan(soExactValue, vtQword, rtTruncated, string.format('%X', modBase + MGR_VT_OFF), '',
    0, 0x7FFFFFFFFFFF, '+W-C', fsmAligned, '8', true, true, false, false)
  ms.waitTillDone()
  local fl = createFoundList(ms); fl.initialize()
  local res
  for i = 0, fl.Count - 1 do
    local o = tonumber(fl[i], 16)
    if validMgr(o, true) then res = o; break end
  end
  fl.destroy(); ms.destroy()
  return res
end

local function scanByBFS(roots)
  local visited, queue, head = {}, {}, 1
  for _, r in ipairs(roots) do if r and not visited[r] then visited[r] = true; queue[#queue + 1] = { r, 0 } end end
  local nodes = 0
  while head <= #queue and nodes < 12000 do
    local obj, depth = queue[head][1], queue[head][2]; head = head + 1; nodes = nodes + 1
    if validMgr(obj, true) then return obj end
    if depth < 4 then
      local t = readBytes(obj, 0x800, true)
      if t then
        for off = 0x28, 0x800 - 8, 8 do
          local v = 0
          for b = 7, 0, -1 do v = v * 256 + (t[off + b + 1] or 0) end
          if not visited[v] and isObj(v) then visited[v] = true; queue[#queue + 1] = { v, depth + 1 } end
          -- TArray 裡的物件也走
          local n = 0
          for b = 3, 0, -1 do n = n * 256 + (t[off + 8 + b + 1] or 0) end
          if okPtr(v) and n >= 1 and n <= 64 and not isObj(v) then
            for i = 0, n - 1 do
              local e = rq(v + i * 8)
              if e and not visited[e] and isObj(e) then visited[e] = true; queue[#queue + 1] = { e, depth + 1 } end
            end
          end
        end
      end
    end
  end
end

local catCache = nil
local function scanQ(op, v1, v2)
  local ms = createMemScan()
  ms.firstScan(op, vtQword, rtTruncated, string.format('%X', v1), v2 and string.format('%X', v2) or '',
    0, 0x7FFFFFFFFFFF, '+W-C', fsmAligned, '8', true, true, false, false)
  ms.waitTillDone()
  local fl = createFoundList(ms); fl.initialize()
  local out = {}
  for i = 0, math.min(fl.Count, 2000) - 1 do out[#out + 1] = tonumber(fl[i], 16) end
  fl.destroy(); ms.destroy()
  return out
end

-- 從「喝過的酒附帶的詭計」取得詭計卡類別，再反推手牌陣列
local function scanFromSkills(ds)
  local cls
  local mapData, mapNum = rq(ds + 0x138), ri(ds + 0x140)
  if mapData and mapNum and mapNum > 0 and mapNum < 200 then
    for i = 0, mapNum - 1 do
      local drinks, dn = rq(mapData + i * 0x20 + 0x8), ri(mapData + i * 0x20 + 0x10)
      if okPtr(drinks) and dn and dn > 0 and dn < 100 then
        for j = 0, dn - 1 do
          local drink = rq(drinks + j * 8)
          if isObj(drink) then
            local as, an = rq(drink + 0x90), ri(drink + 0x98)
            if okPtr(as) and an and an > 0 and an < 50 then
              local sk = rq(as)
              if isObj(sk) then cls = rq(sk + 0x10) end
            end
          end
        end
        if cls then break end
      end
    end
  end
  if not cls then print('（還沒喝過附帶詭計的酒，這招用不了）') return end
  local objs = scanQ(soExactValue, cls)
  local tried = 0
  for _, h in ipairs(objs) do
    local card = h - 0x10
    if isObj(card) then
      tried = tried + 1
      if tried > 60 then break end
      for _, slot in ipairs(scanQ(soExactValue, card)) do
        for _, hdr in ipairs(scanQ(soValueBetween, slot - 0x100, slot)) do
          if validMgr(hdr - 0x300, true) then return hdr - 0x300 end
        end
      end
    end
  end
end

local mgrCache, lastFail = nil, -1e9
local function getMgr(quiet)
  local print = quiet and function() end or print
  if mgrCache and validMgr(mgrCache, false) then return mgrCache end
  mgrCache = nil
  if quiet and os.clock() - lastFail < 5 then return end   -- 自動模式失敗時 5 秒才重找一次
  local g = getAddressSafe('gworld_addr_5AAB5F')
  if not g then print('沒有 gworld 符號：請先勾選「Get Player DrinkStatus (during duel)」') return end
  local world = rq(g)
  local gs = world and rq(world + 0x1B0)
  local pa = gs and rq(gs + 0x2C0)
  local ps = pa and rq(pa)
  local pawn = ps and rq(ps + 0x320)
  local ds = pawn and rq(pawn + 0x340)
  local m = ds and rq(ds + 0x5C8)
  if not validMgr(m, true) then
    print('快速路徑失敗，用 vtable 掃描…')
    m = scanByVT()
  end
  if not m then
    print('vtable 掃描沒結果，改用物件搜尋（可能要十幾秒）…')
    m = scanByBFS({ ds, pawn, ps, gs, world })
  end
  if not m and ds then
    print('物件搜尋沒結果，改從詭計卡反推（可能要一兩分鐘）…')
    m = scanFromSkills(ds)
  end
  if not m then
    lastFail = os.clock()
    print('找不到卡片管理物件。確定在對決中、手上有詭計卡嗎？還是不行就重跑 find_hand_tricks.lua 貼給 Claude')
    return
  end
  rememberVT(m)
  if catCache and mgrCache ~= m then catCache = nil end
  mgrCache = m
  print(string.format('卡片管理物件 @%X（vtable 偏移 +%X 已記住）', m, MGR_VT_OFF))
  return m
end

-- 卡片目錄：掃描記憶體中所有「跟手牌同類別」的物件，每個 ID 挑一個定義物件
local function catalog(mgr)
  if catCache then return catCache end
  local hand, hn = rq(mgr + 0x300), ri(mgr + 0x308)
  local inHand, cls = {}, nil
  for i = 0, (hn or 0) - 1 do
    local c = rq(hand + i * 8)
    if isObj(c) then inHand[c] = true; cls = cls or rq(c + 0x10) end
  end
  local pref = {}
  local d, n = rq(mgr + 0x2F0), ri(mgr + 0x2F8)
  for i = 0, (n or 0) - 1 do local c = rq(d + i * 8); if c then pref[c] = true end end
  if not cls then print('手牌是空的，無法建立目錄') return {} end
  local cat = {}
  local ms = createMemScan()
  ms.firstScan(soExactValue, vtQword, rtTruncated, string.format('%X', cls), '',
    0, 0x7FFFFFFFFFFF, '+W-C', fsmAligned, '8', true, true, false, false)
  ms.waitTillDone()
  local fl = createFoundList(ms); fl.initialize()
  for i = 0, fl.Count - 1 do
    local o = tonumber(fl[i], 16) - 0x10
    if isObj(o) and not inHand[o] then
      local id = ri(o + 0x34)
      if id and (not cat[id] or pref[o]) then cat[id] = o end
    end
  end
  fl.destroy(); ms.destroy()
  catCache = cat
  return cat
end

-- 換場對決後位址會變，打 refresh() 重建目錄
function refresh() catCache = nil; print('目錄已清除，下次指令會重新掃描') end

local function dumpArray(mgr, off, label)
  local data, n, max = rq(mgr + off), ri(mgr + off + 8), ri(mgr + off + 12)
  print(string.format('--- +%X %s  數量=%s/%s', off, label, tostring(n), tostring(max)))
  if not (okPtr(data) and n and n >= 0 and n <= 64) then print('   (無效)') return end
  for i = 0, n - 1 do
    local sk = rq(data + i * 8)
    if isObj(sk) then
      local src = rq(sk + 0x128)
      local srcInfo = isObj(src) and string.format('Source→ID=%d @%s', ri(src + 0x34) or -1, hex(src)) or ('Source=' .. hex(src))
      print(string.format('   [%d] ID=%d  %s  @%s', i, ri(sk + 0x34) or -1, srcInfo, hex(sk)))
    else
      print(string.format('   [%d] (不是卡片物件) %s', i, hex(sk)))
    end
  end
end

function tricks()
  local mgr = getMgr()
  if not mgr then return end
  print('卡片管理物件 @' .. hex(mgr))
  dumpArray(mgr, 0x2F0, '牌組/持有詭計（定義）')
  dumpArray(mgr, 0x300, '手牌（卡片實例）')
  local cat = catalog(mgr)
  local ids = {}
  for id in pairs(cat) do ids[#ids + 1] = id end
  table.sort(ids)
  local s = {}
  for _, id in ipairs(ids) do s[#s + 1] = tostring(id) end
  print('可用的詭計卡 ID：' .. table.concat(s, ', '))
end

local lastUndo = nil

function swapTrick(off, index, newID)
  local mgr = getMgr()
  if not mgr then return end
  local data, n = rq(mgr + off), ri(mgr + off + 8)
  if not (okPtr(data) and n and index >= 0 and index < n) then
    print(string.format('索引 %d 超出範圍（這個陣列有 %s 張）', index, tostring(n))) return
  end
  local slot = data + index * 8
  local old = rq(slot)
  if not isObj(old) then print('這個位置不是卡片物件，取消') return end
  local target = catalog(mgr)[newID]
  if not target then print('總表裡沒有 ID=' .. newID .. '，先打 tricks() 看可用 ID') return end
  lastUndo = { slot = slot, old = old }
  writeQword(slot, target)
  print(string.format('+%X [%d]：ID=%d → ID=%d 完成。畫面沒更新的話，抽一張牌或切個畫面看看',
    off, index, ri(old + 0x34) or -1, newID))
end

-- 手牌（+300 卡片實例）替換
-- mode = 'src'（預設）：只改這張卡的 Source(+128) 指向目標卡定義，最溫和
-- mode = 'id'         ：同時把 Source 和自己的 ID(+34) 都改掉
-- mode = 'ptr'        ：整張卡換成目標卡的定義物件（最強硬，前兩種沒效再用）
function swapHand(index, newID, mode)
  mode = mode or 'ptr'
  local mgr = getMgr()
  if not mgr then return end
  local data, n = rq(mgr + 0x300), ri(mgr + 0x308)
  if not (okPtr(data) and n and index >= 0 and index < n) then
    print(string.format('索引 %d 超出範圍（手牌有 %s 張，從 0 開始數）', index, tostring(n))) return
  end
  local target = catalog(mgr)[newID]
  if not target then print('總表裡沒有 ID=' .. newID .. '，先打 tricks() 看可用 ID') return end
  local slot = data + index * 8
  local card = rq(slot)
  if not isObj(card) then print('這個位置不是卡片物件，取消') return end
  if mode == 'ptr' then
    lastUndo = { slot = slot, old = card }
    writeQword(slot, target)
  else
    lastUndo = { card = card, oldSrc = rq(card + 0x128), oldID = ri(card + 0x34) }
    writeQword(card + 0x128, target)
    if mode == 'id' then writeInteger(card + 0x34, newID) end
  end
  print(string.format('手牌 [%d] → ID=%d（模式 %s）完成。畫面沒變就抽牌/切畫面，或換下一個模式試', index, newID, mode))
end

-- 整手換成同一張
function swapAll(newID)
  local mgr = getMgr(); if not mgr then return end
  local n = ri(mgr + 0x308) or 0
  for i = 0, n - 1 do swapHand(i, newID, 'ptr') end
  print('提醒：swapAll 只能用 undoTrick() 還原最後一張')
end

-- ===== 自動模式：每 0.5 秒檢查手牌，自動換成指定的卡 =====
-- autoHand({4})        手牌全部維持 ID=4
-- autoHand({4, 5, 6})  第 0 張=4、第 1 張=5、第 2 張=6、第 3 張又是 4……輪流
-- stopAuto()           關閉
-- 死掉重開、下一場對決都會自動套用，不用重貼
local autoTimer = nil
function stopAuto()
  if autoTimer then autoTimer.destroy(); autoTimer = nil; print('自動模式已關閉') end
end
function autoHand(ids)
  stopAuto()
  if type(ids) ~= 'table' or #ids == 0 then print('用法：autoHand({4}) 或 autoHand({4,5,6})') return end
  autoTimer = createTimer(nil, false)
  autoTimer.Interval = 500
  autoTimer.OnTimer = function()
    local ok, err = pcall(function()
      local mgr = getMgr(true)
      if not mgr then return end
      local hand, n = rq(mgr + 0x300), ri(mgr + 0x308)
      if not (okPtr(hand) and n and n > 0 and n <= 64) then return end
      local cat = catalog(mgr)
      for i = 0, n - 1 do
        local want = ids[(i % #ids) + 1]
        local target = cat[want]
        -- 目錄失效（重開後物件搬家）就重建一次
        if not (isObj(target) and ri(target + 0x34) == want) then
          catCache = nil; cat = catalog(mgr); target = cat[want]
          if not isObj(target) then error('找不到 ID=' .. want .. ' 的卡片') end
        end
        local slot = hand + i * 8
        local cur = rq(slot)
        if isObj(target) and isObj(cur) and cur ~= target then writeQword(slot, target) end
      end
    end)
    if not ok then print('自動模式錯誤：' .. tostring(err)) stopAuto() end
  end
  autoTimer.Enabled = true
  print('自動模式啟動：' .. table.concat(ids, ', '))
end

function undoTrick()
  if lastUndo and lastUndo.card then
    writeQword(lastUndo.card + 0x128, lastUndo.oldSrc)
    writeInteger(lastUndo.card + 0x34, lastUndo.oldID)
    print('已還原'); lastUndo = nil; return
  end
  if not lastUndo then print('沒有可還原的紀錄') return end
  writeQword(lastUndo.slot, lastUndo.old)
  print('已還原')
  lastUndo = nil
end

print('已載入。輸入 tricks() 開始。')
