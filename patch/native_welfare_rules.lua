-- Native offline rules for welfare & daily claim systems:
--   supply (厨房体力), vipbonus (VIP福利), growup (成长计划),
--   levelfund (等级基金/等级礼包), weekactive (周任务领奖),
--   mail (邮件箱空壳防报错).
local M = {}

local function num(v) return tonumber(v) or 0 end

local function todayKey()
  return os.date('%Y-%m-%d', os.time())
end

local function weekKey()
  return os.date('%Y-%W', os.time())
end

local function inList(arr, target)
  if type(arr) ~= 'table' then return false end
  local t = tostring(target)
  for _, v in ipairs(arr) do
    if tostring(v) == t then return true end
  end
  return false
end

local function makeCleanHero(hid, htid)
  local hs = tostring(htid)
  return {
    hid = tostring(hid),
    htid = hs,
    skin = hs,
    level = '1',
    exp = '0',
    soul = '0',
    star = '1',
    evolve_level = '0',
    rank_num = '0',
    break_num = '0',
    lock_status = '0',
    gnosis_level = '0',
    transcend_lv = '0',
    physique_lv = '0',
    belief_lv = '0',
    assist_lv = '0',
    brave_lv = '0',
    will_level = '0',
    life_card = '0',
    shells_research = '0',
    super_skill_star_lv = '0',
    super_skill_stage_lv = '0',
    grid = {},
    herotitle = {},
    arrogance = {},
    associated = {},
    shells = {},
    support_hero = { ['1'] = '0' },
    support_hero_show = {},
    potential = { advance = '0', group = {}, effect = {}, level = '0', breakNum = '0' },
    perception = { awake_info = {}, awake_lock = '0', skill_list = {} },
    awake_attr = { star_lv = '0', level = '0', awake_item = {} },
    twining = {
      left = { upgrade = '0', advance = '0' },
      right = { upgrade = '0', advance = '0' },
      eyebrow = { upgrade = '0', advance = '0' },
    },
    equip = {
      arming = {}, treasure = {}, exclusive = {}, conch = {}, emblem = {},
      posture = {}, talisman = {}, succinite = {}, totem = {}, practiceScroll = {},
      ddmushi = {}, foodCard = {}, deviceCard = {}, daimonApple = {}, wuzhuang = {},
      runeStones = {},
    },
  }
end

local function grantHero(s, E, htid, count, addedHeroes)
  local heroes = s.responses['hero.getAllHeroes'].ret
  local book = s.responses['hero.getHeroBook'] and s.responses['hero.getHeroBook'].ret
  if num(s.stoneSerial254) < 91000000 then s.stoneSerial254 = 91000000 end
  for _ = 1, math.max(1, count) do
    local id = E.nextId(s)
    if id < 10000000 then id = 91000000 + (id % 1000000) end
    while heroes[tostring(id)] do id = id + 1 end
    s.stoneSerial254 = math.max(num(s.stoneSerial254), id)
    local hid = tostring(id)
    local h = makeCleanHero(hid, htid)
    heroes[hid] = h
    addedHeroes[#addedHeroes + 1] = h
    if type(book) == 'table' and not inList(book, htid) then
      book[#book + 1] = tostring(htid)
    end
  end
end

local function applyReward(s, E, X, typ, tid, amount, changes, addedHeroes)
  typ = num(typ)
  tid = num(tid)
  amount = num(amount)
  if amount <= 0 then return end
  if typ == 42 then
    local u = s.responses['user.getUser'].ret
    u.active_coin = tostring(num(u.active_coin) + amount)
  elseif typ == 13 then
    grantHero(s, E, tid, amount, addedHeroes)
  else
    X.apply(s, { { typ, tid, amount } }, 1, changes)
  end
end

local function syncClient(T, E, X, addedHeroes)
  X.sync(T)
  local saved = T.responses['user.getUser'].ret
  local live = UserModel and UserModel.getUserInfo and UserModel.getUserInfo()
  if live and saved then
    for _, f in ipairs({ 'execution', 'stamina', 'silver_num', 'gold_num', 'active_coin' }) do
      if saved[f] ~= nil then live[f] = saved[f] end
    end
  end
  if addedHeroes and #addedHeroes > 0 and HeroModel and HeroModel.addHeroWithHid then
    for _, h in ipairs(addedHeroes) do
      pcall(HeroModel.addHeroWithHid, h.hid, E.copy(h))
    end
  end
  if updateInfoBar then pcall(updateInfoBar) end
end

local function parseTriples(str)
  local out = {}
  for entry in tostring(str or ''):gmatch('[^,]+') do
    local a, b, c = entry:match('^(%d+)|(%d+)|(%d+)$')
    if a then out[#out + 1] = { tonumber(a), tonumber(b), tonumber(c) } end
  end
  return out
end

function M.install(T)
  local E = require('original/economy')
  local X = require('original/exchanges')

  local function bind(rpc, fn, after)
    T.handlers[rpc] = function(args)
      local ok, ret, addedHeroes = pcall(fn, args)
      if not ok then
        local msg = tostring(ret):match(':%d+: (.*)') or tostring(ret)
        return { err = 'local_welfare_rejected', notice = msg }
      end
      return { err = 'ok', ret = ret }, function()
        syncClient(T, E, X, addedHeroes)
        if after then after() end
      end
    end
  end

  -- FirstGift.lua sends platform and the original table's recharge tier.
  -- Credit comes from funded voucher-to-gold purchases, not from VIP XP.
  bind('user.getFirstPayReward',function(args)
    require('script/module/wonderfulActivity/firstGift/FirstGiftUtil')
    require('script/module/wonderfulActivity/firstGift/FirstGiftData')
    local platform=E.int(E.arg(args,1),1,3)
    assert(platform==FirstGiftData.getPlatformType(),'首充礼包平台不符')
    local tier=E.int(E.arg(args,2),1,1000000000)
    FirstGiftData.initData()
    local reward
    for index=1,4 do
      if tonumber(FirstGiftData.getKeyByIndex(index))==tier then
        reward=FirstGiftData.gettStrRewardsByIndex(index)
        break
      end
    end
    assert(reward,'原表未配置该首充档位')
    local s=E.copy(T.state)
    local info=X.read(s,'user.getChargeInfo',{charge_gold='0',real_charge='0',charge_info={},first_reward_info={}})
    assert(num(info.real_charge)>=tier,'航海币兑换金币累计未达该档')
    local claimed=info.first_reward_info or {}
    assert(not claimed[tostring(tier)] and not claimed[tier],'该档首充礼包已领取')
    local rows=X.parse(reward)
    assert(#rows>0,'原表未配置该档奖励')
    local changes,heroes={},{}
    for _,v in ipairs(rows)do applyReward(s,E,X,v[1],v[2],v[3],changes,heroes)end
    claimed[tostring(tier)]=tostring(os.time())
    info.first_reward_info=claimed
    X.receipt(s,'user.getFirstPayReward',tier,1)
    E.commit(T,s,changes)
    return 'ok',heroes
  end,function()
    if IAPData and IAPData.setChargeInfo then IAPData.setChargeInfo(E.copy(T.responses['user.getChargeInfo'].ret))end
  end)

  -- ===== 1. 厨房体力 (supply) =====
  local function ensureSupply(s)
    s.zzWelfareReset = s.zzWelfareReset or {}
    local info = X.read(s, 'supply.getSupplyInfo', {
      supply_time_arr = { ['1'] = '0', ['2'] = '0', ['3'] = '0' },
      last_supply_time = '0',
      no_gold_num = '0',
    })
    if type(info.supply_time_arr) ~= 'table' then
      info.supply_time_arr = { ['1'] = '0', ['2'] = '0', ['3'] = '0' }
    end
    local today = todayKey()
    if s.zzWelfareReset.supplyDay ~= today then
      info.supply_time_arr = { ['1'] = '0', ['2'] = '0', ['3'] = '0' }
      info.no_gold_num = '0'
      s.zzWelfareReset.supplyDay = today
    end
    return info
  end

  T.handlers['supply.getSupplyInfo'] = function()
    local s = E.copy(T.state)
    local info = ensureSupply(s)
    return { err = 'ok', ret = E.copy(info) }
  end

  bind('supply.supplyExecution', function(args)
    local s = E.copy(T.state)
    local info = ensureSupply(s)
    local req = args and E.arg(args, 1)
    local slot
    if req ~= nil then
      local nreq = tonumber(req)
      assert(nreq and nreq == math.floor(nreq) and nreq >= 1 and nreq <= 3, '厨房补给时段无效')
      slot = tostring(nreq)
      assert(num(info.supply_time_arr[slot]) == 0, '该时段体力补给已领取')
    else
      for _, k in ipairs({ '1', '2', '3' }) do
        if num(info.supply_time_arr[k]) == 0 then
          slot = k
          break
        end
      end
      assert(slot, '今天的厨房补给已全部领取')
    end
    local now = tostring(os.time())
    info.supply_time_arr[slot] = now
    info.last_supply_time = now
    local u = s.responses['user.getUser'].ret
    u.execution = tostring(num(u.execution) + 50)
    X.receipt(s, 'supply.supplyExecution', tonumber(slot), 50)
    E.commit(T, s)
    return {supply_num='50',extra_gold='0'}
  end)

  local function syncShop()
    if DataCache and DataCache.setShopCache then
      DataCache.setShopCache(E.copy(T.responses['shop.getShopInfo'].ret))
    end
  end

  bind('shop.buyVipGift',function(args)
    local id=E.int(E.arg(args,1),1,116)
    require('db/DB_New_vip_gifts')
    require('script/module/wonderfulActivity/vipGift/VipGiftResetModel')
    local row=assert(DB_New_vip_gifts.getDataById(id),'礼包配置不存在')
    local state=E.copy(T.state)
    local u=state.responses['user.getUser'].ret
    assert(num(u.vip)>=assert(tonumber(row.level)),'VIP等级不足')
    local shop=assert(state.responses['shop.getShopInfo']).ret
    shop.va_shop=shop.va_shop or {}
    shop.va_shop.vip_gift=shop.va_shop.vip_gift or {}
    local purchased=shop.va_shop.vip_gift
    local key=tostring(id)
    assert(tonumber(purchased[key])~=1,'该礼包已购买')
    local reward=assert(VipGiftResetModel.getRewardStrByVip(id),'礼包奖励缺失')
    local price=VipGiftResetModel.getRewardPriceByVip(id)
    local cost=assert(tonumber(tostring(price):match('^%d+|(%d+)$')),'礼包价格缺失')
    local entries=X.parse(reward)
    assert(#entries>0,'礼包奖励为空')
    local changes,heroes={},{}
    if cost>0 then X.apply(state,{{3,0,cost}},1,changes,true)end
    for _,v in ipairs(entries)do applyReward(state,E,X,v[1],v[2],v[3],changes,heroes)end
    purchased[key]='1'
    X.receipt(state,'shop.buyVipGift',id,1)
    E.commit(T,state,changes)
    return 'ok',heroes
  end,syncShop)

  local originalBuy=assert(T.handlers['shop.buyGoods'])
  local function quickBuy(args,id)
    local count=E.int(E.arg(args,2),1,9999)
    require('db/DB_Goods')
    require('script/module/shop/ShopUtil')
    local g=DB_Goods.getDataById(id)
    local s=E.copy(T.state)
    local u=s.responses['user.getUser'].ret
    assert(num(u.vip)>=num(g.vip_needed),'VIP等级不足')
    assert(num(u.level)>=num(g.user_lv_needed),'角色等级不足')
    local shop=s.responses['shop.getShopInfo'].ret
    shop.goods=shop.goods or {}
    local key=tostring(id)
    local last=shop.goods[key]
    local now=os.time()
    local bought=last and num(last.time)>0 and os.date('%Y-%m-%d',num(last.time))==todayKey() and num(last.num)or 0
    local limit=ShopUtil.getAddBuyTimeBy(num(u.vip),id)
    assert(limit<=0 or bought+count<=limit,'今日可购买次数不足')
    local cost=E.int(ShopUtil.getNeedGoldByMoreGoods(id,bought+1,count),0,1000000000)
    local changes={}
    if cost>0 then X.apply(s,{{3,0,cost}},1,changes,true)end
    local ret='ok'
    if id==11 then
      local perLevel,perPurchase,bonusCap=ShopUtil.getBuySiliverProperty()
      perLevel,perPurchase,bonusCap=assert(tonumber(perLevel)),assert(tonumber(perPurchase)),assert(tonumber(bonusCap))
      local base=assert(tonumber(g.buy_siliver_num))
      local cap,multipliers=0,{}
      for multiple,threshold in tostring(g.belly_critical):gmatch('(%d+)|(%d+)')do
        multiple,threshold=tonumber(multiple),tonumber(threshold)
        multipliers[#multipliers+1]={multiple,threshold}
        if multiple==1 then cap=threshold end
      end
      assert(cap>0 and #multipliers>0,'缺少贝里暴击配置')
      local guaranteedAt,guaranteedMultiplier=tostring(g.belly_critical_must or ''):match('^(%d+)|(%d+)$')
      guaranteedAt,guaranteedMultiplier=tonumber(guaranteedAt),tonumber(guaranteedMultiplier)
      local crit,total={},0
      for i=1,count do
        local roll=math.random(1,cap)
        local multiple=1
        for _,v in ipairs(multipliers)do if roll<=v[2] then multiple=math.max(multiple,v[1])end end
        local ordinal=bought+i
        if ordinal==guaranteedAt then multiple=math.max(multiple,guaranteedMultiplier)end
        crit[i]=multiple
        -- ShopCtrl uses the purchase count before this draw, capped by factor[3].
        total=total+(base+num(u.level)*perLevel+math.min(ordinal-1,bonusCap)*perPurchase)*multiple
      end
      X.apply(s,{{1,0,total}},1,changes)
      ret={crit=crit}
    else
      X.apply(s,{{7,assert(tonumber(g.item_id)),count}},1,changes)
    end
    shop.goods[key]={num=tostring(bought+count),time=tostring(now)..'.000000'}
    X.receipt(s,'shop.buyGoods',id,count)
    E.commit(T,s,changes)
    return {err='ok',ret=ret},function()syncClient(T,E,X);syncShop()end
  end
  T.handlers['shop.buyGoods']=function(args)
    local id=E.arg(args,1)
    if id~=7 and id~=9 and id~=11 then return originalBuy(args)end
    local ok,reply,after=pcall(quickBuy,args,id)
    if not ok then return {err='local_shop_rejected',notice=tostring(reply):match(':%d+: (.*)')or tostring(reply)}end
    return reply,after
  end

  -- ===== 2. VIP 福利 (vipbonus) =====
  local function ensureVipBonus(s)
    s.zzWelfareReset = s.zzWelfareReset or {}
    local info = X.read(s, 'vipbonus.getInfo', { bonus = '0', gift = {} })
    if type(info.gift) ~= 'table' then info.gift = {} end
    local today = todayKey()
    if s.zzWelfareReset.vipBonusDay ~= today then
      info.bonus = '0'
      s.zzWelfareReset.vipBonusDay = today
    end
    local wk = weekKey()
    if s.zzWelfareReset.vipGiftWeek ~= wk then
      info.gift = {}
      s.zzWelfareReset.vipGiftWeek = wk
    end
    return info
  end

  T.handlers['vipbonus.getInfo'] = function()
    local s = E.copy(T.state)
    local info = ensureVipBonus(s)
    return { err = 'ok', ret = E.copy(info) }
  end

  bind('vipbonus.recBonus', function()
    require('db/DB_Vipsalary')
    local s = E.copy(T.state)
    local info = ensureVipBonus(s)
    local vip = num(s.responses['user.getUser'].ret.vip)
    assert(vip >= 1, 'VIP等级不足')
    assert(num(info.bonus) == 0, '今日VIP福利已领取')
    local row = assert(DB_Vipsalary.getDataById(vip), '缺少对应VIP等级福利配置')
    local changes, added = {}, {}
    for _, r in ipairs(parseTriples(row.reward)) do
      applyReward(s, E, X, r[1], r[2], r[3], changes, added)
    end
    info.bonus = '1'
    X.receipt(s, 'vipbonus.recBonus', vip, 1)
    E.commit(T, s, changes)
    return 'ok', added
  end)

  bind('vipbonus.buyWeekGift', function(args)
    require('db/DB_Vip')
    local vipLv = E.int(E.arg(args, 1), 1, 16)
    local s = E.copy(T.state)
    local info = ensureVipBonus(s)
    local curVip = num(s.responses['user.getUser'].ret.vip)
    assert(vipLv <= curVip, 'VIP等级不足')
    assert(not inList(info.gift, vipLv), '本周该VIP礼包已购买')
    local row = assert(DB_Vip.getDataById(vipLv), '没有该VIP周礼包配置')
    local _, saleStr = tostring(row.vip_week_gift_ids or ''):match('^(%d+)|(%d+)$')
    local price = tonumber(saleStr)
    assert(price and price >= 0, 'VIP周礼包价格配置无效')
    local goods = parseTriples(row.vip_week_goods)
    assert(#goods > 0, 'VIP周礼包商品配置无效')
    local changes, added = {}, {}
    if price > 0 then
      X.apply(s, { { 3, 0, price } }, 1, changes, true)
    end
    for _, r in ipairs(goods) do
      applyReward(s, E, X, r[1], r[2], r[3], changes, added)
    end
    info.gift[#info.gift + 1] = tostring(vipLv)
    X.receipt(s, 'vipbonus.buyWeekGift', vipLv, 1)
    E.commit(T, s, changes)
    return 'ok', added
  end)

  -- ===== 3. 成长计划 (growup) =====
  local function ensureGrowup(s)
    local info = X.read(s, 'growup.getInfo', {
      growup = { buy_time = '0', prized = {} },
      welfare = { num = '0', received = {} },
    })
    if type(info.growup) ~= 'table' then info.growup = { buy_time = '0', prized = {} } end
    if type(info.growup.prized) ~= 'table' then info.growup.prized = {} end
    if type(info.welfare) ~= 'table' then info.welfare = { num = '0', received = {} } end
    if type(info.welfare.received) ~= 'table' then info.welfare.received = {} end
    return info
  end

  T.handlers['growup.getInfo'] = function()
    local s = E.copy(T.state)
    return { err = 'ok', ret = E.copy(ensureGrowup(s)) }
  end

  local function buyGrowup()
    require('db/DB_Growth_fund')
    local row = assert(DB_Growth_fund.getDataById(1), '缺少成长计划配置')
    local s = E.copy(T.state)
    local info = ensureGrowup(s)
    assert(num(info.growup.buy_time) == 0, '已购买成长计划')
    local u = s.responses['user.getUser'].ret
    assert(num(u.vip) >= num(row.need_vip), 'VIP等级不足，无法购买成长计划')
    local cost = E.int(row.need_gold, 0, 1000000000)
    local changes = {}
    assert(num(u.gold_num) >= cost, '金币不足')
    u.gold_num = tostring(num(u.gold_num) - cost)
    info.growup.buy_time = tostring(os.time())
    info.welfare.num = tostring(num(info.welfare.num) + 1)
    X.receipt(s, 'growup.buy', 1, 1)
    E.commit(T, s, changes)
    return 'ok'
  end
  bind('growup.buy', buyGrowup)
  bind('growup.activation', buyGrowup)

  bind('growup.fetchPrize', function(args)
    require('db/DB_Growth_fund')
    local row = assert(DB_Growth_fund.getDataById(1), '缺少成长计划配置')
    local idx = E.int(E.arg(args, 1), 0, 50)
    local tiers = {}
    for entry in tostring(row.golds_array or ''):gmatch('[^,]+') do
      local lv, gold = entry:match('^(%d+)|(%d+)$')
      if lv then tiers[#tiers + 1] = { lv = tonumber(lv), gold = tonumber(gold) } end
    end
    local tier = assert(tiers[idx + 1], '没有该档成长计划奖励')
    local s = E.copy(T.state)
    local info = ensureGrowup(s)
    assert(num(info.growup.buy_time) > 0, '请先购买成长计划')
    assert(not inList(info.growup.prized, idx), '该档成长计划奖励已领取')
    local lv = num(s.responses['user.getUser'].ret.level)
    assert(lv >= tier.lv, '船长等级尚未达到该档要求')
    local changes = {}
    X.apply(s, { { 3, 0, tier.gold } }, 1, changes)
    info.growup.prized[#info.growup.prized + 1] = tostring(idx)
    X.receipt(s, 'growup.fetchPrize', idx, tier.gold)
    E.commit(T, s, changes)
    return 'ok'
  end)

  bind('growup.receive', function(args)
    require('db/DB_Growth_fund')
    local row = assert(DB_Growth_fund.getDataById(1), '缺少成长计划配置')
    local idx = E.int(E.arg(args, 1), 0, 50)
    local tiers = {}
    for entry in tostring(row.reward or ''):gmatch('[^,]+') do
      local need, typ, tid, cnt = entry:match('^(%d+)|(%d+)|(%d+)|(%d+)$')
      if need then
        tiers[#tiers + 1] = { need = tonumber(need), typ = tonumber(typ), tid = tonumber(tid), cnt = tonumber(cnt) }
      end
    end
    local tier = assert(tiers[idx + 1], '没有该档全民福利奖励')
    local s = E.copy(T.state)
    local info = ensureGrowup(s)
    assert(not inList(info.welfare.received, idx), '该档全民福利已领取')
    assert(num(info.welfare.num) >= tier.need, '全服购买人数尚未达到该档要求')
    local changes, added = {}, {}
    applyReward(s, E, X, tier.typ, tier.tid, tier.cnt, changes, added)
    info.welfare.received[#info.welfare.received + 1] = tostring(idx)
    X.receipt(s, 'growup.receive', idx, 1)
    E.commit(T, s, changes)
    return 'ok', added
  end)

  -- ===== 4. 等级基金 / 等级礼包 (levelfund) =====
  local function ensureLevelFund(s)
    local resp = s.responses['levelfund.getLevelfundInfo']
    if not resp or type(resp.ret) ~= 'table' then
      resp = { err = 'ok', ret = {} }
      s.responses['levelfund.getLevelfundInfo'] = resp
    end
    return resp.ret
  end

  T.handlers['levelfund.getLevelfundInfo'] = function()
    local s = E.copy(T.state)
    return { err = 'ok', ret = E.copy(ensureLevelFund(s)) }
  end

  local function claimLevelFund(args)
    require('db/DB_Level_reward')
    local id = E.int(E.arg(args, 1), 1, 200)
    local okRow, row = pcall(DB_Level_reward.getDataById, id)
    assert(okRow and row, '没有该档等级礼包')
    local s = E.copy(T.state)
    local claimed = ensureLevelFund(s)
    assert(not inList(claimed, id), '该档等级礼包已领取')
    local lv = num(s.responses['user.getUser'].ret.level)
    assert(lv >= num(row.level), '船长等级尚未达到领取条件')
    local changes, added = {}, {}
    local count = math.min(8, math.max(1, num(row.reward_num)))
    for i = 1, count do
      local rt = num(row['reward_type' .. i])
      local raw = tostring(row['reward_values' .. i] or '')
      if rt > 0 and raw ~= '' then
        if rt == 1 or rt == 3 or rt == 4 or rt == 5 then
          applyReward(s, E, X, rt, 0, num(raw), changes, added)
        else
          local tid, cnt = raw:match('^(%d+)|(%d+)$')
          assert(tid and cnt, '等级礼包奖励配置格式异常')
          applyReward(s, E, X, rt, tonumber(tid), tonumber(cnt), changes, added)
        end
      end
    end
    claimed[#claimed + 1] = tostring(id)
    X.receipt(s, 'levelfund.gainLevelfundPrize', id, 1)
    E.commit(T, s, changes)
    return 'ok', added
  end
  bind('levelfund.gainLevelfundPrize', claimLevelFund)
  bind('levelfund.getLevelfundPrize', claimLevelFund)

  -- ===== 5. 周任务领奖 (weekactive) =====
  local function weekActivePeriod()
    -- UTC+8 Monday start, without resetting twice across a calendar year.
    return math.floor((os.time()+3*86400+8*3600)/604800)
  end
  local function ensureWeekActive(s)
    local ret = X.read(s, 'weekactive.getWeekActiveInfo', {
      score = '0', info = { task = {}, activereward = {}, scorereward = {} },
    })
    local period=weekActivePeriod()
    local changed=s.localWeekActivePeriod~=period
    if changed then
      ret.score='0'
      ret.info={task={},activereward={},scorereward={}}
      s.localWeekActivePeriod=period
    end
    if type(ret.info) ~= 'table' then ret.info = {};changed=true end
    if type(ret.info.task) ~= 'table' then ret.info.task = {};changed=true end
    if type(ret.info.activereward) ~= 'table' then ret.info.activereward = {};changed=true end
    if type(ret.info.scorereward) ~= 'table' then ret.info.scorereward = {};changed=true end
    if ret.score == nil then ret.score = '0';changed=true end
    return ret,changed
  end

  local weekly
  local function openTask(row,lv)
    return lv>=num(row.need_lv)and (not row.switch_id or T.localSwitchOpen(row.switch_id,lv))
  end
  T.__weekProgress={record=function(s,typ,count)
    if not weekly then
      require('db/DB_Week_task')
      weekly={}
      for id,raw in pairs(DB_Week_task.Week_task)do
        local k=tonumber(raw[1])or tonumber(tostring(id):match('id_(%d+)'))
        if k then
          local row=DB_Week_task.getDataById(k)
          local key=tonumber(row.type)
          weekly[key]=weekly[key]or {};weekly[key][#weekly[key]+1]=row
        end
      end
    end
    local rows=weekly[typ]
    if not rows then return false end
    local ret,changed=ensureWeekActive(s)
    local level=num(s.responses['user.getUser'].ret.level)
    for _,row in ipairs(rows)do
      if openTask(row,level)then
        local key=tostring(row.id)
        ret.info.task[key]=tostring(num(ret.info.task[key])+count)
        changed=true
      end
    end
    return changed
  end}
  T.handlers['weekactive.getWeekActiveInfo'] = function()
    local s = E.copy(T.state)
    local ret,changed=ensureWeekActive(s)
    if changed then E.commit(T,s)end
    return { err = 'ok', ret = E.copy(ret) }
  end

  bind('weekactive.getActiveReward', function(args)
    require('db/DB_Week_task')
    local taskId = E.int(E.arg(args, 1), 1, 500)
    local okRow, row = pcall(DB_Week_task.getDataById, taskId)
    assert(okRow and row, '没有该项周任务')
    local s = E.copy(T.state)
    local ret = ensureWeekActive(s)
    local lv = num(s.responses['user.getUser'].ret.level)
    assert(openTask(row,lv), '该周任务尚未解锁')
    assert(not inList(ret.info.activereward, taskId), '该周任务奖励已领取')
    local cur = num(ret.info.task[tostring(taskId)])
    assert(cur >= num(row.need_num), '周任务进度尚未达标')
    local changes, added = {}, {}
    local rw = row.reward
    if type(rw) == 'table' then
      if type(rw[1]) == 'table' then
        for _, item in ipairs(rw) do
          applyReward(s, E, X, item[1], item[2], item[3], changes, added)
        end
      else
        applyReward(s, E, X, rw[1], rw[2], rw[3], changes, added)
      end
    end
    ret.score = tostring(num(ret.score) + num(row.active_score))
    ret.info.activereward[#ret.info.activereward + 1] = tostring(taskId)
    X.receipt(s, 'weekactive.getActiveReward', taskId, 1)
    E.commit(T, s, changes)
    return 'ok', added
  end)

  bind('weekactive.getScoreReward', function(args)
    require('db/DB_Week_task_reward')
    local boxId = E.int(E.arg(args, 1), 1, 20)
    local idx = E.int(E.arg(args, 2), 1, 20)
    local okRow, row = pcall(DB_Week_task_reward.getDataById, boxId)
    assert(okRow and row, '没有该档周活跃宝箱')
    local s = E.copy(T.state)
    local ret = ensureWeekActive(s)
    local u = s.responses['user.getUser'].ret
    local lv = num(u.level)
    local vip = num(u.vip)
    assert(lv >= num(row.need_lv), '船长等级尚未解锁该周活跃宝箱')
    assert(num(ret.score) >= num(row.need_score), '本周活跃积分不足')
    local rlist = row.reward_list
    local item = assert(type(rlist) == 'table' and rlist[idx], '该档宝箱奖励索引无效')
    if type(row.vip_lv) == 'table' and row.vip_lv[idx] then
      assert(vip >= num(row.vip_lv[idx]), 'VIP等级不足，无法领取该格奖励')
    end
    if type(row.reward_need_lv) == 'table' and row.reward_need_lv[idx] then
      assert(lv >= num(row.reward_need_lv[idx]), '船长等级不足，无法领取该格奖励')
    end
    local bKey = tostring(boxId)
    ret.info.scorereward[bKey] = ret.info.scorereward[bKey] or {}
    assert(not inList(ret.info.scorereward[bKey], idx), '该档宝箱奖励已领取')
    local changes, added = {}, {}
    applyReward(s, E, X, item[1], item[2], item[3], changes, added)
    if T.__voucher then T.__voucher.weekBox(s,boxId,changes)end
    ret.info.scorereward[bKey][#ret.info.scorereward[bKey] + 1] = tostring(idx)
    X.receipt(s, 'weekactive.getScoreReward', boxId * 100 + idx, 1)
    E.commit(T, s, changes)
    return 'ok', added
  end)

  -- ===== 6. 邮件箱只读空壳（避免点开邮件报错） =====
  local function emptyMail()
    return { err = 'ok', ret = { lifetime = '1209600', list = {}, mail_number = '0' } }
  end
  for _, rpc in ipairs({
    'mail.getMailBoxList', 'mail.getSysMailList',
    'mail.getBattleMailList', 'mail.getSysItemMailList',
  }) do
    if not T.handlers[rpc] then
      T.handlers[rpc] = emptyMail
    end
  end
end

local function installProgressRules(T, deps)
  local E=require('original/economy')
  local X=require('original/exchanges')
  local formation={
    {'formation.getSquad','openNumByLv','setSquad',6},
    {'formation.getBench','openBenchByLv','setBench',3},
    {'formation.getExtra','openFriendByLv','setExtra',20},
  }
  local function opened(level,field,cap)
    require('db/DB_Formation')
    local row=DB_Formation.getDataById(1)
    local count=0
    for gate,n in tostring(row[field]or ''):gmatch('(%d+)|(%d+)')do
      if level>=tonumber(gate)then count=math.max(count,tonumber(n))end
    end
    return math.min(count,cap)
  end
  local function slotKey(slots,pos)
    local zero=rawget(slots,0)~=nil or rawget(slots,'0')~=nil
    local key=zero and pos or pos+1
    if rawget(slots,key)~=nil then return key end
    if rawget(slots,tostring(key))~=nil or (rawget(slots,1)==nil and rawget(slots,0)==nil and next(slots)~=nil)then return tostring(key)end
    return key
  end
  local function syncFormationSlots(state)
    local rs=state.responses
    local level=num(rs['user.getUser'].ret.level)
    local changed={}
    for _,spec in ipairs(formation)do
      local reply=rs[spec[1]]
      local slots=reply and reply.ret
      if type(slots)=='table'then
        for pos=0,opened(level,spec[2],spec[4])-1 do
          local key=slotKey(slots,pos)
          if tonumber(slots[key])==-1 then slots[key]='0';changed[spec[3]]=slots end
        end
      end
    end
    return changed
  end
  local function refreshFormation(changed)
    if not T.homeReady or not DataCache then return end
    for setter,slots in pairs(changed)do
      if type(DataCache[setter])=='function'then DataCache[setter](E.copy(slots))end
    end
  end
  local function listSwitches(state,initial)
    local list=deps.switches(state)
    local old=state.responses['switch.getSwitchList']
    local have={}
    for _,id in ipairs(old and old.ret or {})do have[tonumber(id)]=true end
    local update,openedIds={},{}
    -- Keep already-opened nodes in the same save. Initial migration removes
    -- retired switches and filters the level-265 capture.
    local final={}
    for _,id in ipairs(list)do
      local n=tonumber(id)
      if n then
        final[n]=true;update[#update+1]=id
        if not initial and not have[n]then openedIds[#openedIds+1]=n end
      end
    end
    if not initial then
      local level=num(state.responses['user.getUser'].ret.level)
      for _,id in ipairs(old and old.ret or {})do
        local n=tonumber(id)
        if n and not final[n] and T.localSwitchOpen(n,level)then update[#update+1]=id end
      end
    end
    state.responses['switch.getSwitchList']={err='ok',ret=update}
    return openedIds
  end
  local function notify(ids)
    if not T.homeReady then return end
    for _,id in ipairs(ids)do
      if not (SwitchModel and SwitchModel.getSwitchOpenState and SwitchModel.getSwitchOpenState(id))then
        if T.push and T.push['push.switch.newSwitch'] then
          T.emit('push.switch.newSwitch',{err='ok',ret={newSwitchId=tostring(id)}})
        elseif SwitchModel and SwitchModel.addNewSwitchNode then
          SwitchModel.addNewSwitchNode(id)
        end
      end
    end
  end
  local function dayKey(now)return math.floor(((now or os.time())+8*3600)/86400)end
  local function vipSend(state)
    local current=dayKey()
    local user=state.responses['user.getUser'].ret
    local data=state.localVipSend
    local saved=state.responses['vipsend.getVipSendInfo'] and state.responses['vipsend.getVipSendInfo'].ret
    local changed=false
    if not data or data.uid~=tostring(user.uid)or type(saved)~='table'then
      -- Trust existing offline progress only if previously written by this rule.
      -- The captured level-265 record contains thousands of unrelated logins.
      data={uid=tostring(user.uid),day=current}
      saved={uid=data.uid,login_day='1',check_time=tostring(os.time()),va_info={reward={}}}
      state.localVipSend=data
      state.responses['vipsend.getVipSendInfo']={err='ok',ret=saved}
      changed=true
    elseif current>num(data.day)then
      saved.login_day=tostring(num(saved.login_day)+1)
      saved.check_time=tostring(os.time());data.day=current
      changed=true
    end
    return saved,changed
  end
  local function gainVip(s,exp)
    local info=X.read(s,'user.getChargeInfo',{})
    info.charge_gold=tostring(num(info.charge_gold)+exp)
    require('db/DB_Vip')
    local user=s.responses['user.getUser'].ret
    local vip=num(user.vip)
    for k,raw in pairs(DB_Vip.Vip)do
      local id=tonumber(raw[1])or tonumber(tostring(k):match('id_(%d+)'))
      if id and num(DB_Vip.getDataById(id).rechargeValue)<=num(info.charge_gold)then vip=math.max(vip,id)end
    end
    user.vip=tostring(vip)
  end
  T.handlers['vipsend.getVipSendInfo']=function()
    local old=T.state.localVipSend
    if old and num(old.day)>=dayKey()and T.responses['vipsend.getVipSendInfo']then return E.copy(T.responses['vipsend.getVipSendInfo'])end
    local s=E.copy(T.state);local _,changed=vipSend(s)
    if changed then E.commit(T,s)end
    return E.copy(T.responses['vipsend.getVipSendInfo'])
  end
  local function claimVipSend(args)
    local ok,err=pcall(function()
      local id=E.int(deps.arg(args,1),1,100000)
      require('db/DB_Vip_exp')
      local row=DB_Vip_exp.getDataById(id)
      assert(row and num(row.id)==id,'该登录奖励不存在')
      local s=E.copy(T.state);local info=vipSend(s)
      assert(num(info.login_day)>=num(row.vipexp_day),'累计登录天数不足')
      local key=tostring(id)
      assert(num(info.va_info.reward[key])~=1,'该登录奖励已领取')
      local changes,exp={},0
      for _,v in ipairs(X.parse(row.vipexp_reward))do
        if tonumber(v[1])==24 then exp=exp+num(v[3])
        else X.apply(s,{v},1,changes)end
      end
      if exp>0 then gainVip(s,exp)end
      info.va_info.reward[key]='1'
      X.receipt(s,'vipsend.fetchVipSendReward',id,1);E.commit(T,s,changes)
    end)
    if not ok then return {err='local_vipsend_rejected',notice=tostring(err):match(':%d+: (.*)')or tostring(err)}end
    return {err='ok',ret='ok'},function()
      if IAPData and IAPData.setChargeInfo then IAPData.setChargeInfo(E.copy(T.responses['user.getChargeInfo'].ret))end
      if UserModel and UserModel.getUserInfo()then UserModel.changeUserInfo({vip=T.responses['user.getUser'].ret.vip})end
      X.sync(T,true)
    end
  end
  T.handlers['vipsend.fetchVipSendReward']=claimVipSend
  T.handlers['vipsend.recVipSendReward']=claimVipSend
  local function extra(args,remove)
    local ok,value=pcall(function()
      local hid=remove and 0 or E.int(deps.arg(args,1),1,9007199254740991)
      local pos=E.int(deps.arg(args,remove and 1 or 2),0,19)
      local s=E.copy(T.state);local rs=s.responses
      syncFormationSlots(s)
      local slots=rs['formation.getExtra'].ret;local key=slotKey(slots,pos)
      assert(pos<opened(num(rs['user.getUser'].ret.level),'openFriendByLv',20)and num(slots[key])>=0,'小伙伴阵位尚未开放')
      if remove then assert(num(slots[key])>0,'阵位已为空')else
        local heroes=rs['hero.getAllHeroes'].ret
        require('db/DB_Heroes')
        local function identity(id)
          local h=heroes[tostring(id)]or heroes[tonumber(id)]
          if h then
            local row=DB_Heroes.getDataById(num(h.htid))
            return tonumber(row.model_id)or tonumber(h.htid)
          end
        end
        local who=assert(identity(hid),'找不到这位伙伴')
        for _,rpc in ipairs({'formation.getSquad','formation.getBench','formation.getExtra'})do
          for k,id in pairs(rs[rpc].ret)do
            if rpc~='formation.getExtra'or k~=key then
              assert(tonumber(id)~=hid and identity(id)~=who,'同一角色已上阵')
            end
          end
        end
      end
      slots[key]=tostring(hid)
      X.receipt(s,remove and 'formation.delExtra'or'formation.addExtra',hid,1)
      E.commit(T,s);return E.copy(slots)
    end)
    if not ok then return {err='local_formation_rejected',notice=tostring(value):match(':%d+: (.*)')or tostring(value)}end
    return {err='ok',ret='ok'},function()refreshFormation({setExtra=value})end
  end
  if not rawget(T.handlers,'formation.addExtra')then T.handlers['formation.addExtra']=function(args)return extra(args,false)end end
  if not rawget(T.handlers,'formation.delExtra')then T.handlers['formation.delExtra']=function(args)return extra(args,true)end end
  local onlineCursor=os.time()
  local function onlineInfo(s,tick)
    local uid=tostring(s.responses['user.getUser'].ret.uid)
    local metadata=s.localOnlineReward
    local info
    if not metadata or metadata.uid~=uid then
      s.localOnlineReward={uid=uid}
      info={accumulate_time='0',step='0',uid=uid}
      s.responses['online.getOnlineInfo']={err='ok',ret=info}
    else
      info=X.read(s,'online.getOnlineInfo',{accumulate_time='0',step='0',uid=uid})
    end
    if tick then
      local now=os.time()
      if now>onlineCursor then
        info.accumulate_time=tostring(num(info.accumulate_time)+now-onlineCursor)
        onlineCursor=now
      end
    end
    return info
  end
  local function onlineRow(step)
    require('db/DB_Online_reward')
    local row=DB_Online_reward.getDataById(step)
    assert(row and tonumber(row.id or row[1])==step,'在线礼包已经领完')
    local function field(names)
      for _,name in ipairs(names)do if row[name]~=nil then return row[name]end end
    end
    local need=tonumber(field({'need_time','online_time','total_time','accumulate_time','time','time_limit','duration','onlineTime'}))
    local rewards=field({'reward','rewards','online_reward','reward_info','reward_detail','gift','gift_reward','prize','reward_item'})
    if not need or not rewards then
      -- Match only explicit time/reward schema names. Unknown layouts fail
      -- closed instead of guessing which numeric column contains seconds.
      for _,name in ipairs(DB_Online_reward.keys or {})do
        local lower=tostring(name):lower()
        if not need and lower:find('time',1,true)then need=tonumber(row[name])end
        if not rewards and (lower:find('reward',1,true)or lower:find('gift',1,true))and
            (type(row[name])=='table'or tostring(row[name]):find('|',1,true))then rewards=row[name]end
      end
    end
    assert(need and need>0 and rewards,'未找到该档在线时长或奖励的原表字段')
    return need,rewards
  end
  T.handlers['online.getOnlineInfo']=function()
    local info=onlineInfo(T.state,true)
    T.save()
    return {err='ok',ret=E.copy(info)}
  end
  T.handlers['online.gainGift']=function(args)
    local ok,notice=pcall(function()
      -- Account for elapsed time on the active state before drafting a claim;
      -- a rejected trial does not discard live time or advance the step.
      onlineInfo(T.state,true)
      local s=E.copy(T.state)
      local info=onlineInfo(s,false)
      local step=num(info.step)+1
      local requested=tonumber(deps.arg(args,1,step))
      assert(requested==step,'该档已领取或尚未开放')
      local need,rewards=onlineRow(step)
      assert(num(info.accumulate_time)>=need,'累计在线时长不足')
      local changes={}
      local vals=X.parse(rewards);assert(#vals>0,'该在线礼包未配置奖励')
      for _,row in ipairs(vals)do applyReward(s,E,X,row[1],row[2],row[3],changes,{})end
      info.step=tostring(step)
      X.receipt(s,'online.gainGift',step,1);E.commit(T,s,changes)
    end)
    if not ok then return {err='local_online_reward_rejected',notice=tostring(notice):match(':%d+: (.*)')or tostring(notice)}end
    return {err='ok',ret='ok'},function()X.sync(T,true)end
  end

  local savedSwitches=T.state.responses['switch.getSwitchList']
  local function initialize()
    syncFormationSlots(T.state)
    listSwitches(T.state,not savedSwitches)
    vipSend(T.state)
    onlineInfo(T.state,false)
    T.save()
  end
  initialize()
  local before=T.save
  T.save=function(...)
    onlineInfo(T.state,true)
    local changed=syncFormationSlots(T.state)
    local ids=listSwitches(T.state,false)
    local result=before(...)
    refreshFormation(changed)
    notify(ids)
    return result
  end
  local function switches()
    return E.copy(T.responses['switch.getSwitchList'])
  end
  T.handlers['switch.getSwitchList']=switches
  T.handlers['user.getSwitchInfo']=switches
end
M.installProgressRules=installProgressRules

return M
