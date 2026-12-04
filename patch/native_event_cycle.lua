-- Rolling, UTC+8 civil dates. The original plan and top-up handlers retain
-- their configuration table by reference, so update that table, not a copy.
local M={}
local SHIFT,DAY=8*3600,86400
local types={happydraw='week',weekSupply2='week',weekSupply3='week',relicExplore='week',
 planPremium1='week',topupFund2='week',sailingGift='half',
 monthSupply1='month',monthSupply2='month',monthSupply3='month'}
function M.window(kind,now)
 local civil=os.date('!*t',now+SHIFT)
 local midnight=math.floor((now+SHIFT)/DAY)*DAY-SHIFT
 if kind=='week'then
  local begin=midnight-((civil.wday+5)%7)*DAY
  return begin,begin+7*DAY-1
 end
 local monthBegin=midnight-(civil.day-1)*DAY
 local leap=civil.year%400==0 or (civil.year%4==0 and civil.year%100~=0)
 local days=({31,leap and 29 or 28,31,30,31,30,31,31,30,31,30,31})[civil.month]
 if kind=='half'then
  if civil.day<=15 then return monthBegin,monthBegin+15*DAY-1 end
  return monthBegin+15*DAY,monthBegin+days*DAY-1
 end
 assert(kind=='month')
 return monthBegin,monthBegin+days*DAY-1
end
-- LevelWelfareService / LevelWelfareView: native config, gold prices and RPC shape.
local function installLevelWelfare(T)
 local E=require('original/economy')
 local X=require('original/exchanges')
 require('db/DB_Level_welfare')
 local db=assert(DB_Level_welfare)
 local rows={}
 for key in pairs(db.Level_welfare)do
  local id=tonumber(tostring(key):match('^id_(%d+)$'))
  if id then
   local r=db.getDataById(id)
   if tonumber(r.lv) and tonumber(r.lv)<=70 then rows[id]=r end
  end
 end
 local function n(v)return tonumber(v)or 0 end
 local function split(v)
  if type(v)=='table'then return v end
  local out={}
  for field in tostring(v or ''):gmatch('[^|]+')do out[#out+1]=field end
  return out
 end
 local function user(s)return s.responses['user.getUser'].ret end
 local function early(s)local lv=n(user(s).level);return lv>=1 and lv<=70 end
 local function initializeStart(s,now)
  if not early(s)then return false end
  local start=n(user(s).create_time)
  if s.localAccountStartsOnLogin~=true and start>0 then
   if g_tbServerInfo then g_tbServerInfo.openDateTime=start end
   return false
  end
  user(s).create_time=tostring(now)
  s.localAccountStartsOnLogin=nil
  s.localSwitchStartDay=math.floor((now+SHIFT)/DAY)
  if g_tbServerInfo then g_tbServerInfo.openDateTime=now end
  return true
 end
 local function civilDay(at)return math.floor((at+SHIFT)/DAY)end
 local function age(s,now)
  local start=n(user(s).create_time)
  return math.max(1,civilDay(now)-(start>0 and civilDay(start)or s.localSwitchStartDay or civilDay(now))+1)
 end
 local function activate(s,now)
  if not early(s)then return false end
  s.nativeLevelWelfare=s.nativeLevelWelfare or {}
  local changed=false
  local day,level=age(s,now),n(user(s).level)
  for id,r in pairs(rows)do
   local key=tostring(id)
   if not s.nativeLevelWelfare[key] and level>=n(r.lv)and day>=n(r.server_day)then
    local duration,picked=n(r.time),0
    for _,v in ipairs(type(r.special_time)=='table'and r.special_time or {})do
     local threshold,seconds=n(v[1]),n(v[2])
     if threshold>picked and day>=threshold and seconds>0 then picked,duration=threshold,seconds end
    end
    if duration>0 then
     s.nativeLevelWelfare[key]={open_time=now,close_time=now+duration,goods_list={},rewarded={}}
     changed=true
    end
   end
  end
  return changed
 end
 function T.installOpeningLevelWelfareHooks()
  local function hook(rpc,kind,measure)
   local prior=rawget(T.handlers,rpc)
   if not prior then return end
   T.handlers[rpc]=function(args,...)
    local before=T.state
    local reply,after=prior(args,...)
    local s,now=T.state,os.time()
    local amount=reply and reply.err=='ok'and measure(reply.ret,s~=before)or 0
    if amount>0 and early(s)then
     activate(s,now)
     local dirty=false
     for id,r in pairs(rows)do
      local entry=s.nativeLevelWelfare[tostring(id)]
      if entry and now<entry.close_time then
       for ix=1,n(r.challenge_num)do
        if n(r['task_type'..ix])==kind then
         local key=tostring(kind)
         entry.progress=entry.progress or {}
         entry.progress[key]=n(entry.progress[key])+amount
         dirty=true
         break
        end
       end
      end
     end
     if dirty then T.save()end
    end
    return reply,after
   end
  end
  local function wins(ret)
   return type(ret)=='table'and ret.stage_complete~=false and n(ret.getscore)>0 and math.max(1,n(ret.sweep_times))or 0
  end
  hook('awakecopy.doBattle',11,wins)
  hook('awakecopy.sweep',11,wins)
  hook('hero.randomFosterAttr',16,function(_,changed)return changed and 1 or 0 end)
 end
 local function stored(s,rpc)
  local response=s.responses[rpc]
  return response and response.ret or {}
 end
 local function rankCount(collection,minimum,read)
  local total=0
  for _,entry in pairs(collection or {})do
   if type(entry)=='table' and read(entry)>=minimum then total=total+1 end
  end
  return total
 end
 local function countGear(s,bagKey,equipKey,field,minimum)
  local count=rankCount(stored(s,'bag.bagInfo')[bagKey],minimum,function(item)
   return n((item.va_item_text or {})[field])
  end)
  for _,h in pairs(stored(s,'hero.getAllHeroes'))do
   count=count+rankCount((h.equip or {})[equipKey],minimum,function(item)
    return n((item.va_item_text or {})[field])
   end)
  end
  return count
 end
 local function pace(s,r,index)
  local kind=n(r['task_type'..index])
  local second=n(split(r['parameter'..index])[2])
  if kind==1 and second>0 then
   return countGear(s,'treas','treasure','treasureLevel',second)
  elseif kind==2 then
   if s.nativeTower then return n(s.nativeTower.max_level)end
   local legacy=s.zzTower or {}
   local highest=n(legacy.max)
   return highest>1 and highest or 0
  elseif kind==3 and second>0 then
   return rankCount(stored(s,'hero.getAllHeroes'),second,function(h)return n(h.level)end)
  elseif kind==4 and second>0 then
   return rankCount(stored(s,'hero.getAllHeroes'),second,function(h)return n(h.evolve_level)end)
  elseif kind==5 and second>0 then
   return countGear(s,'excl','exclusive','exclusiveEvolve',second)
  elseif kind==6 and second>0 then
   return countGear(s,'arm','arming','armEnchantLevel',second)
  elseif kind==7 and second>0 then
   return countGear(s,'treas','treasure','treasureEvolve',second)
  elseif kind==11 or kind==16 then
   local e=(s.nativeLevelWelfare or {})[tostring(r.id)]or {}
   return n((e.progress or {})[tostring(kind)])
  elseif kind==12 and second>0 then
   return rankCount(stored(s,'hero.getAllHeroes'),second,function(h)return n((h.awake_attr or {}).star_lv)end)
  elseif kind==13 and second>0 then
   return rankCount(stored(s,'mainship.getGunBarInfo').gun_bar_info,second,function(bar)return n(bar[1])end)
  elseif (kind==17 or kind==19 or kind==20)and second>0 then
   local field=kind==17 and 'level'or (kind==19 and 'evolve_level'or 'favor_level')
   return rankCount(stored(s,'pet.getAllPet').pet_info,second,function(pet)return n(pet[field])end)
  elseif kind==35 and second>0 then
   return countGear(s,'excl','exclusive','exclusiveDevelop',second)
  elseif kind==21 and second>0 then
   return rankCount(stored(s,'hero.getAllHeroes'),second,function(h)return n(h.rank_num)end)
  end
  return 0
 end
 local function tasks(s,r,entry)
  local out={}
  for i=1,n(r.challenge_num)do
   local key=tostring(i)
   out[key]={pace=tostring(pace(s,r,i)),reward_time=tostring(entry.rewarded[key]or 0)}
  end
  return out
 end
 local function view(s,now)
  local out={}
  for id,r in pairs(rows)do
   local key=tostring(id)
   local entry=(s.nativeLevelWelfare or {})[key]
   if entry then
    local item={open_time=tostring(entry.open_time),close_time=tostring(entry.close_time)}
    if now<entry.close_time then
     item.goods_list=E.copy(entry.goods_list)
     item.task_list=tasks(s,r,entry)
     item.gift_list=E.copy(entry.gifts or {})
    end
    out[key]=item
   else
    out[key]={open_time='0'}
   end
  end
  return out
 end
 local originalSave=T.save
 if initializeStart(T.state,os.time())then originalSave()end
 T.save=function(...)
  activate(T.state,os.time())
  return originalSave(...)
 end
 local function live(args,mutation)
  local id=E.int(E.arg(args,1),1,999999)
  local r=assert(rows[id],'未开放该档冲级福利')
  local s=mutation and E.copy(T.state)or T.state
  local now=os.time()
  if activate(s,now)and not mutation then originalSave()end
  local entry=(s.nativeLevelWelfare or {})[tostring(id)]
  assert(entry and now<entry.close_time,'该档冲级福利尚未开启或已结束')
  return s,r,entry,now
 end
 local function bind(op,handler,mutation)
  local rpc='upgradewelfare.'..op
  local prior=rawget(T.handlers,rpc)
  T.handlers[rpc]=function(args,...)
   if not early(T.state)then
    if prior then return prior(args,...)end
    local captured=T.responses[rpc]
    if not mutation and captured then return E.copy(captured)end
    return {err='local_level_welfare_closed',notice='未开放该档冲级福利'}
   end
   local ok,result,after=pcall(handler,args)
   if not ok then
    return {err='local_level_welfare_rejected',notice=tostring(result):match(':%d+: (.*)')or tostring(result)}
   end
   if mutation then return {err='ok',ret=result},after or function()X.sync(T)end end
   return {err='ok',ret=result}
  end
 end
 bind('getUserInfo',function()
  local now=os.time()
  if activate(T.state,now)then originalSave()end
  return view(T.state,now)
 end)
 bind('getTaskList',function(args)
  local s,r,entry=live(args)
  return tasks(s,r,entry)
 end)
 bind('buyItems',function(args)
  local s,r,entry=live(args,true)
  local ix=E.int(E.arg(args,2),1,n(r.goods_num))
  local count=E.int(E.arg(args,3,1),1,10000)
  local goods=split(r['goods'..ix])
  local key=tostring(ix)
  local bought=n(entry.goods_list[key])
  local limit=E.int(goods[4],1,10000)
  assert(bought+count<=limit,'已达该商品购买上限')
  local gold=E.int(r['price'..ix],1,1000000000)
  local u=user(s)
  assert(n(u.gold_num)>=gold*count,'金币不足')
  local changes={}
  X.apply(s,{{n(goods[1]),n(goods[2]),n(goods[3])}},count,changes)
  user(s).gold_num=tostring(n(user(s).gold_num)-gold*count)
  entry.goods_list[key]=tostring(bought+count)
  X.receipt(s,'upgradewelfare.buyItems',r.id,count)
  E.commit(T,s,changes)
  return 'ok'
 end,true)
 bind('reward',function(args)
  local s,r,entry,now=live(args,true)
  local ix=E.int(E.arg(args,2),1,n(r.challenge_num))
  local key=tostring(ix)
  assert(not entry.rewarded[key],'该奖励已领取')
  local need=E.int(split(r['parameter'..ix])[1],1,1000000000)
  assert(pace(s,r,ix)>=need,'尚未达到领取条件')
  local rewards=X.parse(r['reward'..ix])
  assert(#rewards>0,'原表未配置该项奖励')
  local changes={}
  X.apply(s,rewards,1,changes)
  entry.rewarded[key]=now
  X.receipt(s,'upgradewelfare.reward',r.id,1)
  E.commit(T,s,changes)
  return 'ok'
 end,true)
 local function giftRow(r,id)
  for _,v in ipairs(split(r.gift_bag_id))do
   if n(v)==id then
    require('db/DB_Gift_bag')
    return DB_Gift_bag.getDataById(id)
   end
  end
  error('该档没有此限时礼包')
 end
 local function platform()
  if LevelWelfareModel and LevelWelfareModel.getPlatformIndex then
   return LevelWelfareModel.getPlatformIndex()
  end
  local pl=Platform.getPL()
  return (pl=='appstore'or pl=='appstore2')and 1 or (pl=='yingyongbao'and 3 or 2)
 end
 local function giftCounts(entry,id)
  entry.gifts=entry.gifts or {}
  local key=tostring(id)
  entry.gifts[key]=entry.gifts[key]or {0,0}
  return entry.gifts[key]
 end
 T.getOpeningWelfarePurchase=function(sku)
  if not early(T.state)or not sku then return end
  require('db/DB_Gift_bag')
  local id
  for k,v in pairs(DB_Gift_bag.Gift_bag)do
   if n(v.mapping_id or v[2])==sku then id=tonumber(tostring(k):match('^id_(%d+)$'));break end
  end
  if not id then return end
  local gift=DB_Gift_bag.getDataById(id)
  local price=tonumber(type(gift.gifts_price)=='table'and gift.gifts_price[platform()]or gift.gifts_price)
  assert(price and price>0,'该平台未配置礼包价格')
  for _,r in pairs(rows)do
   for _,v in ipairs(split(r.gift_bag_id))do
    if n(v)==id then return n(r.id),id,price end
   end
  end
 end
 bind('offlineBuyGift',function(args)
  local s,r,entry,now=live(args,true)
  local id=E.int(E.arg(args,2),1,999999)
  local gift=giftRow(r,id)
  local price=E.int(type(gift.gifts_price)=='table'and gift.gifts_price[platform()]or gift.gifts_price,1,1000000)
  assert(now<entry.open_time+n(r.duration_time),'限时礼包购买已结束')
  local counts=giftCounts(entry,id)
  assert(n(counts[1])<n(gift.gifts_num),'该礼包已达购买上限')
  assert(T.__voucher and T.__voucher.purchaseOpeningGift,'航海币购买尚未就绪')
  local description=type(gift.gifts_des)=='table'and gift.gifts_des[platform()]or gift.gifts_des
  local gold,extra=tostring(description or ''):match('可获得(%d+)金币，赠(%d+)金币')
  assert(n(gold)==price and extra,'该礼包原表未确认金币到账明细')
  local changes={}
  T.__voucher.purchaseOpeningGift(T,s,id,price,changes)
  local u=user(s)
  u.gold_num=tostring(n(u.gold_num)+n(gold)+n(extra))
  counts[1]=n(counts[1])+1
  X.receipt(s,'upgradewelfare.offlineBuyGift',id,1)
  E.commit(T,s,changes)
  return {act_id=tostring(r.id),gift_id=tostring(id),amount=price},function()
   T.__voucher.syncOpeningGift(T,price)
   if T.emit then T.emit('push.upgradewelfare.giftCharged',{err='ok',ret={act_id=tostring(r.id),gift_id=tostring(id)}})end
  end
 end,true)
 bind('openGift',function(args)
  local s,r,entry=live(args,true)
  local id=E.int(E.arg(args,2),1,999999)
  local gift=giftRow(r,id)
  local counts=giftCounts(entry,id)
  if n(counts[1])==0 then return 'not_buy' end
  if n(counts[2])>=n(counts[1]) then return 'open' end
  local rewards=X.parse(type(gift.gifts_goods)=='table'and gift.gifts_goods[platform()]or gift.gifts_goods)
  assert(#rewards>0,'该平台未配置礼包奖励')
  local changes={}
  X.apply(s,rewards,1,changes)
  counts[2]=n(counts[2])+1
  X.receipt(s,'upgradewelfare.openGift',id,1)
  E.commit(T,s,changes)
  return 'ok'
 end,true)
end

-- Captured web rows are not new-server settings. Local DB replacements
-- are allowed here only once their complete action handlers are connected.
local function installOpeningWebFilter(T,A)
 local E=require('original/economy')
 local archived={}
 for k in pairs(types)do archived[k]=true end
 archived.actwelfareshop=true
 archived.wealLittle=true
 local function remember(data)
  for k in pairs(type(data)=='table' and data.arrData or {})do archived[k]=true end
 end
 local function filtered(data)
  remember(data)
  local out={}
  for k,v in pairs(data)do
   if k~='arrData'then out[k]=E.copy(v)end
  end
  out.arrData={}
  return out
 end
 local function early()
  local u=T.responses['user.getUser'].ret
  local lv=tonumber(u.level)or 0
  return lv>=1 and lv<=70
 end
 local rpc='activity.getActivityConf'
 local captured=T.responses[rpc]
 remember(captured and captured.ret)
 local prior=rawget(T.handlers,rpc)
 T.handlers[rpc]=function(...)
  local reply,after
  if prior then reply,after=prior(...)else reply=T.responses[rpc]end
  if early()and reply and reply.err=='ok'and type(reply.ret)=='table'then
   return {err=reply.err,ret=filtered(reply.ret)},after
  end
  return reply,after
 end
 local process=A.process
 A.process=function(packet,...)
  if early()and type(packet)=='table'and type(packet.arrData)=='table'then
   packet=filtered(packet)
  end
  return process(packet,...)
 end
 return function(key)
  return early()and archived[tostring(key)]
 end
end

-- OpenServerCtrl/Model (weekweal.*, not the fourteen-day WeekWealRequest).
local function installCarnival(T)
 local E=require('original/economy')
 local X=require('original/exchanges')
 local function n(v)return tonumber(v)or 0 end
 local function ret(s,key)local r=s.responses[key];return r and r.ret or {}end
 local function calendar(s)
  local u=ret(s,'user.getUser')
  local start=n(u.create_time)
  if start<=0 then start=n(g_tbServerInfo and g_tbServerInfo.openDateTime)end
  if start<=0 or n(u.level)<1 or n(u.level)>70 then return end
  local day=math.floor((os.time()+SHIFT)/DAY)-math.floor((start+SHIFT)/DAY)+1
  if day<1 then return end
  return start,day
 end
 local function config(start)
  require('db/DB_Open_server_act')
  require('db/DB_Open_server_reward')
  local ids
  local date=tonumber(os.date('!%Y%m%d',start+SHIFT))
  for cutoff,list in tostring(DB_Open_server_act.getDataById(1).time_change):gmatch('(%d+),([%d|]+)')do
   if date>=tonumber(cutoff)then ids=list end
  end
  assert(ids,'未匹配到七日嘉年华原表版本')
  local rows,tasks={},{}
  for id in ids:gmatch('%d+')do
   local r=DB_Open_server_act.getDataById(tonumber(id))
   rows[n(r.open_day)]=r
   for tab=1,3 do
    local list=r['achieve_'..tab]
    if type(list)=='table'then
     for _,rid in pairs(list)do tasks[n(rid)]=r end
    else
     for rid in tostring(list or ''):gmatch('%d+')do tasks[n(rid)]=r end
    end
   end
  end
  return rows,tasks
 end
 local function stageClear(s,id,difficulty)
  require('db/DB_Copy')
  local rows=DB_Copy.Copy
  if type(rows)~='table'or not rows['id_'..id]then return false end
  local chapter=DB_Copy.getDataById(id)
  local seen=false
  for i=1,30 do
   local bid=chapter['baseid_'..i]
   if bid then
    local stages=(s.zzCopy or {}).stage or {}
    local p=stages[tostring(bid)]or {}
    local current=(p.difficulties or {})[tostring(difficulty)]or (difficulty==1 and p)
    if not current or not current.cleared then return false end
    seen=true
   end
  end
  return seen
 end
 local function participants(s)
  local heroes=ret(s,'hero.getAllHeroes')
  local fmt=ret(s,'formation.getFormation')
  local list,seen={},{}
  for _,id in pairs(fmt.arrHero or fmt)do
   local key=tostring(id)
   if not seen[key]and type(heroes[key])=='table'then
    list[#list+1]=heroes[key];seen[key]=true
   end
  end
  return list
 end
 local function gearValue(item,field)
  if type(item)~='table'then return 0 end
  return n((item.va_item_text or {})[field])
 end
 local function prepared(s,category,field,level,slots)
  local count=0
  for _,h in ipairs(participants(s))do
   local have=0
   for _,v in pairs((h.equip or {})[category]or {})do
    if gearValue(v,field)>=level then have=have+1 end
   end
   if have>=slots then count=count+1 end
  end
  return count
 end
 local function maxGear(s,category,bagCategory,field)
  local value=0
  local function collect(items)
   for _,item in pairs(items or {})do value=math.max(value,gearValue(item,field))end
  end
  collect(ret(s,'bag.bagInfo')[bagCategory])
  for _,h in pairs(ret(s,'hero.getAllHeroes'))do collect((h.equip or {})[category])end
  return value
 end
 local function copyStars(s)
  require('db/DB_Copy')
  local stars=0
  for _,p in pairs((s.zzCopy or {}).stage or {})do
   local any=false
   -- Only main story maps count, not awakening or daily dungeons.
   if type(p)=='table'and n(p.copy)>0 and DB_Copy.Copy['id_'..tostring(p.copy)]then
    if p.difficulties then
     for _,d in pairs(p.difficulties)do if d.cleared then stars=stars+n(d.star);any=true end end
    end
    if not any and p.cleared then stars=stars+n(p.star)end
   end
  end
  return stars
 end
 local function taskProgress(s,row)
  local t,need=n(row.typeId),n(row.data)
  if t==101 then return n(ret(s,'user.getUser').level),need end
  if t==102 or t==123 then return stageClear(s,need,t==102 and 1 or 3)and need or 0,need end
  if t>=103 and t<=105 then return prepared(s,'arming','armReinforceLevel',need,4),t-99 end
  if t==106 then
   local arena=ret(s,'arena.getArenaInfo').res or {}
   local rank=n(arena.min_position)
   return (rank>0 and rank<=need)and need or 0,need
  end
  if t==107 then
   local best=0
   for _,h in pairs(ret(s,'hero.getAllHeroes'))do best=math.max(best,n(h.evolve_level))end
   return best,need
  end
  if t==109 then return prepared(s,'arming','armEnchantLevel',need,4),6 end
  if t==110 then return maxGear(s,'arming','arm','armEnchantLevel'),need end
  if t==111 then
   local maps=(ret(s,'explore.getExploreInfo').va_explore or {}).copy or {}
   local total=maps['-1']or maps[-1]or {}
   return n(total[1]),need
  end
  if t==112 then
   local matching=0
   require('db/DB_Heroes')
   for _,h in ipairs(participants(s))do
    if DB_Heroes.Heroes['id_'..tostring(h.htid)]then
     local template=DB_Heroes.getDataById(n(h.htid))
     if n(template.heroQuality)>=4 and n(h.level)>=need then matching=matching+1 end
    end
   end
   return matching,6
  end
  if t==114 then return prepared(s,'treasure','treasureLevel',need,2),6 end
  if t==115 then return maxGear(s,'treasure','treas','treasureLevel'),need end
  if t==117 then return prepared(s,'treasure','treasureEvolve',need,2),6 end
  if t==118 then return maxGear(s,'treasure','treas','treasureEvolve'),need end
  if t==119 then return n(UserModel and UserModel.getFightForceValue and UserModel.getFightForceValue()),need end
  if t==120 then return n(ret(s,'user.getChargeInfo').real_charge),need end
  if t==121 then return n((s.nativeTower or {}).max_level),need end
  if t==124 then return copyStars(s),need end
  return 0,math.max(1,need)
 end
 local function saved(s)
  s.nativeOpeningCarnival=s.nativeOpeningCarnival or {rewards={},purchases={}}
  return s.nativeOpeningCarnival
 end
 local function status(s,rid,act,day)
  local row=DB_Open_server_reward.getDataById(rid)
  local progress,need=taskProgress(s,row)
  local key=tostring(rid)
  local g=s.nativeOpeningCarnival
  local earned=day>=n(act.open_day)and day<n(act.close_day)and progress>=need
  return {s=g and g.rewards[key] and '2'or (earned and '1'or '0'),fn=tostring(math.min(progress,need))}
 end
 local function purchase(s,act)
  local g=s.nativeOpeningCarnival
  local bought=g and g.purchases[tostring(act.id)]
  return {buyFlag=bought and '1'or '0',remainNum=tostring(math.max(0,n(act.limited_num)-(bought and 1 or 0)))}
 end
 local function bind(op,fn,mutation)
  T.handlers['weekweal.'..op]=function(args)
   local ok,result=pcall(fn,args)
   if not ok then return {err='local_carnival_rejected',notice=tostring(result):match(':%d+: (.*)')or tostring(result)}end
   if mutation then return {err='ok',ret=result},function()X.sync(T)end end
   return {err='ok',ret=result}
  end
 end
 bind('getInfo',function()
  local s=T.state
  local start,day=calendar(s)
  if not start then return {}end
  local rows,tasks=config(start)
  local first=assert(rows[1],'未定位到嘉年华首日')
  if day>=n(first.close_day)then return {}end
  local out={DEADLINE=tostring(first.deadline),CLOSEDAY=tostring(first.close_day),purchase={}}
  for rid,act in pairs(tasks)do out[tostring(rid)]=status(s,rid,act,day)end
  for k,act in pairs(rows)do out.purchase[tostring(k)]=purchase(s,act)end
  return out
 end)
 bind('obtainReward',function(args)
  local s=E.copy(T.state)
  local start,day=calendar(s)
  assert(start,'嘉年华当前未开放')
  local _,tasks=config(start)
  local rid=E.int(E.arg(args,1),1,999999)
  local act=assert(tasks[rid],'该奖励不在本期开服表')
  local info=status(s,rid,act,day)
  assert(info.s=='1','该档未解锁、未达成或已领取')
  local row=DB_Open_server_reward.getDataById(rid)
  local rewards=X.parse(row.reward)
  assert(#rewards>0,'该档缺少原表奖励')
  local changes={}
  X.apply(s,rewards,1,changes)
  saved(s).rewards[tostring(rid)]=os.time()
  X.receipt(s,'weekweal.obtainReward',rid,1)
  E.commit(T,s,changes)
  info.s='2'
  return {[tostring(rid)]=info}
 end,true)
 bind('buy',function(args)
  local s=E.copy(T.state)
  local start,day=calendar(s)
  assert(start,'嘉年华当前未开放')
  local rows=config(start)
  local index=E.int(E.arg(args,1),1,7)
  local r=assert(rows[index],'该天未配置折扣商品')
  assert(day>=n(r.open_day)and day<n(r.deadline),'该商品未解锁或已结束')
  local old=purchase(s,r)
  assert(old.buyFlag=='0'and n(old.remainNum)>0,'该商品已购买或已售完')
  local gold=E.int(r.now_price,1,1000000000)
  local u=ret(s,'user.getUser')
  assert(n(u.gold_num)>=gold,'金币不足')
  local rewards=X.parse(r.goods)
  assert(#rewards>0,'该档缺少原表商品')
  local changes={}
  X.apply(s,rewards,1,changes)
  u.gold_num=tostring(n(u.gold_num)-gold)
  saved(s).purchases[tostring(r.id)]=os.time()
  X.receipt(s,'weekweal.buy',r.id,1)
  E.commit(T,s,changes)
  return purchase(s,r)
 end,true)
end

local function installOpeningShops(T)
 local E=require('original/economy')
 local X=require('original/exchanges')
 local function n(v)return tonumber(v)or 0 end
 local function calendar(s)
  local u=s.responses['user.getUser'].ret
  local start=n(u.create_time)
  if start<=0 then start=n(g_tbServerInfo and g_tbServerInfo.openDateTime)end
  if start<=0 or n(u.level)<1 or n(u.level)>70 then return end
  local zero=math.floor((start+SHIFT)/DAY)*DAY-SHIFT
  local day=math.floor((os.time()-zero)/DAY)+1
  if day>0 and day<=28 then return day,zero end
 end
 local function module(name)
  local result=require('db/DB_'..name)
  return assert(type(result)=='table'and result or _G['DB_'..name],'未找到原表 '..name)
 end
 local function tables()
  require('db/DB_New_opsvr_activity')
  assert(ActivityOpenSvr and ActivityOpenSvr.useNewConfig,'未找到原生开服切表规则')
  local second=ActivityOpenSvr.useNewConfig()
  local prefix=second and 'New2_opsvr_'or 'New_opsvr_'
  return module(prefix..'welfare_shop_kaifu'),module(prefix..'welfare_shop_goods'),
   module(prefix..'challenge_welfare_kaifu'),prefix
 end
 local function between(rows,db,field,day)
  for key in pairs(rows)do
   local id=tonumber(tostring(key):match('^id_(%d+)$'))
   if id then
    local row=db.getDataById(id)
    local first,last=tostring(row[field]or ''):match('^(%d+)|(%d+)$')
    if first and day>=n(first)and day<=n(last)then return row,n(first),n(last)end
   end
  end
 end
 local function state(s)
  s.nativeOpeningStores=s.nativeOpeningStores or {shop={},challenge={},progress={}}
  return s.nativeOpeningStores
 end
 local function selectWindow(s,kind)
  local day,zero=calendar(s)
  if not day then return end
  local shops,goods,challenges,prefix=tables()
  if kind=='shop'then
   local r,a,b=between(shops[prefix..'welfare_shop_kaifu'],shops,'activity_time',day)
   return r,goods,day,a,b,zero
  end
  local r,a,b=between(challenges[prefix..'challenge_welfare_kaifu'],challenges,'time',day)
  return r,challenges,day,a,b,zero
 end
 local function useNativeTables(s)
  if not calendar(s)then return end
  local shops,goods,challenges=tables()
  _G.DB_Welfare_shop_kaifu=shops
  _G.DB_Welfare_shop_goods=goods
  _G.DB_Challenge_welfare_kaifu=challenges
 end
 useNativeTables(T.state)
 local function bind(rpc,fn,mutation,closed)
  local prior=rawget(T.handlers,rpc)
  T.handlers[rpc]=function(args,...)
   if not calendar(T.state)then
    if prior then return prior(args,...)end
    if not mutation then return {err='ok',ret=closed}end
    return {err='local_opening_closed',notice='活动当前未开放'}
   end
   local ok,result=pcall(fn,args)
   if not ok then return {err='local_opening_rejected',notice=tostring(result):match(':%d+: (.*)')or tostring(result)}end
   if mutation then return {err='ok',ret=result},function()X.sync(T)end end
   return {err='ok',ret=result}
  end
 end
 local empty={selfBuy={},globalLimitGoods={}}
 bind('staticwelfareshop.getInfo',function()
  local s=T.state
  local r=selectWindow(s,'shop')
  if not r then return E.copy(empty)end
  local result=(s.nativeOpeningStores or {}).shop
  return E.copy(result and result[tostring(r.id)]or empty)
 end,false,empty)
 bind('staticwelfareshop.buy',function(args)
  local s=E.copy(T.state)
  local r,goods=selectWindow(s,'shop')
  assert(r,'该期开服福利商店未开放')
  local id=E.int(E.arg(args,1),1,999999999)
  local count=E.int(E.arg(args,2,1),1,10000)
  local allowed=false
  for k in tostring(r.goods_list or ''):gmatch('%d+')do
   if n(k)==id then allowed=true;break end
  end
  assert(allowed,'该商品不在当期开服清单')
  local row=goods.getDataById(id)
  local u=s.responses['user.getUser'].ret
  assert(n(u.level)>=n(row.level_limit),'等级不足')
  local root=state(s).shop
  local key=tostring(r.id)
  root[key]=root[key]or E.copy(empty)
  local data=root[key]
  local item=tostring(id)
  local personal,global=n(data.selfBuy[item]),n(data.globalLimitGoods[item])
  local limit,gLimit=n(row.self_limit),n(row.global_limit)
  assert(limit==0 or personal+count<=limit,'已达个人购买上限')
  assert(gLimit==0 or global+count<=gLimit,'该商品已售完')
  local price=E.int(row.current_price,0,1000000000)
  assert(n(u.gold_num)>=price*count,'金币不足')
  local rewards=X.parse(row.items)
  assert(#rewards>0,'原表未配置该商品')
  if n(row.goods_type)==2 then
   rewards={rewards[E.int(E.arg(args,3),1,#rewards)]}
  end
  local changes={}
  X.apply(s,rewards,count,changes)
  u.gold_num=tostring(n(u.gold_num)-price*count)
  data.selfBuy[item]=personal+count
  if gLimit>0 then data.globalLimitGoods[item]=global+count end
  X.receipt(s,'staticwelfareshop.buy',id,count)
  E.commit(T,s,changes)
  return {ret='ok',goodsInfo={selfBuy=personal+count,global=n(data.globalLimitGoods[item])}}
 end,true)
 local function challengeInfo(s,row,day)
  local current=s.nativeOpeningStores
  local typ=tostring(row.type)
  local done=current and current.challenge[tostring(row.id)]or {}
  local p=current and current.progress[tostring(day)]or {}
  local rewarded={}
  for k in pairs(done)do rewarded[#rewarded+1]=tostring(k)end
  table.sort(rewarded)
  return {type=typ,process={[typ]=tostring(n(p[typ]))},rewarded=rewarded}
 end
 local noChallenge={type='0',process={},rewarded={}}
 bind('weallittle.getInfo',function()
  local s=T.state
  local row,_,day=selectWindow(s,'challenge')
  return row and challengeInfo(s,row,day)or E.copy(noChallenge)
 end,false,noChallenge)
 bind('weallittle.receiveReward',function(args)
  local s=E.copy(T.state)
  local r,_,day=selectWindow(s,'challenge')
  assert(r,'挑战福利尚未开启')
  assert(E.int(E.arg(args,1),1,99)==n(r.type),'挑战类型与当期不符')
  local ix=E.int(E.arg(args,2),0,9)
  local need=n(r['require'..(ix+1)])
  local reward=r['reward_id'..(ix+1)]
  assert(need>0 and reward,'原表未配置该档挑战奖励')
  local current=state(s)
  local key=tostring(r.id)
  local got=current.challenge[key]or {}
  assert(not got[tostring(ix)],'该挑战奖励已领取')
  local p=current.progress[tostring(day)]or {}
  assert(n(p[tostring(r.type)])>=need,'挑战次数不足')
  local values=X.parse(reward)
  assert(#values>0,'原表未配置该档奖励')
  local changes={}
  X.apply(s,values,1,changes)
  got[tostring(ix)]=true
  current.challenge[key]=got
  X.receipt(s,'weallittle.receiveReward',ix,1)
  E.commit(T,s,changes)
  return 'ok'
 end,true)
 local function track(typ,count)
  if count<1 then return end
  local day=calendar(T.state)
  if not day then return end
  local progress=state(T.state).progress
  local key=tostring(day)
  progress[key]=progress[key]or {}
  progress[key][typ]=n(progress[key][typ])+count
  T.save()
 end
 local function hook(rpc,typ,amount)
  local old=rawget(T.handlers,rpc)
  if not old then return end
  T.handlers[rpc]=function(args,...)
   local reply,after=old(args,...)
   local result=reply and reply.ret
   if reply and reply.err=='ok'and type(result)=='table'then track(typ,amount(args,result))end
   return reply,after
  end
 end
 function T.installOpeningChallengeHooks()
  for _,rpc in ipairs({'ncopy.doBattle','ncopy.reFight','ncopy.sweep'})do
   hook(rpc,'1',function(a,r)
    local difficulty=n(E.arg(a,3,1))
    return (difficulty==2 or difficulty==3)and r.stage_complete~=false and n(r.getscore)>0 and (n(r.sweep_times)>0 and n(r.sweep_times)or 1)or 0
   end)
  end
  hook('arena.challenge','2',function(_,r)return r.ret=='ok'and type(r.atk)=='table'and #r.atk or 0 end)
  hook('explore.explores','4',function(_,r)
   local total=0
   for _,entry in ipairs(r)do if entry.ret=='ok'then total=total+1 end end
   return total
  end)
 end
end

-- Native rechargegift uses one daily threshold, reward ordinal and round dates.
local function installOpeningRecharge(T)
 local E=require('original/economy')
 local X=require('original/exchanges')
 local function n(v)return tonumber(v)or 0 end
 local function civil(t)return math.floor((t+SHIFT)/DAY)end
 local function timeOffset(parts)
  return (n(parts[1])-1)*DAY+n(parts[2])*3600+n(parts[3])*60+n(parts[4])
 end
 local function find(s)
  local u=s.responses['user.getUser'].ret
  if n(u.level)<1 or n(u.level)>70 then return end
  local start=n(u.create_time)
  if start<=0 then start=n(g_tbServerInfo and g_tbServerInfo.openDateTime)end
  if start<=0 then return end
  local zero=civil(start)*DAY-SHIFT
  local now=os.time()
  if now<zero or now>=zero+28*DAY then return end
  require('db/DB_New_opsvr_activity')
  local id=ActivityOpenSvr.useNewConfig()and 104 or 4
  local act=DB_New_opsvr_activity.getDataById(id)
  local name=act.tablename and act.tablename[1]
  if not name then return end
  for _,period in ipairs(act.server_time or {})do
   local a,b=zero+timeOffset(period[1]),zero+timeOffset(period[2])
   if a<=now and now<=b then
    name=name:sub(1,1):upper()..name:sub(2)
    local loaded=require('db/DB_'..name)
    local db=assert(type(loaded)=='table'and loaded or _G['DB_'..name])
    return db.getDataById(1),a,b,zero
   end
  end
 end
 local function dayCounts(s,r,a,b)
  local byDay={}
  for k,v in pairs(s.nativeOpeningPaidGold or {})do byDay[k]=n(v)end
  for _,q in ipairs((s.localRecharge or {}).orders or {})do
   if q.kind=='gold'and q.currency=='voucher'and n(q.voucherCost)>0 and n(q.time)>0 then
    local key=tostring(civil(n(q.time)))
    if (s.nativeOpeningPaidGold or {})[key]==nil then byDay[key]=n(byDay[key])+n(q.amount)end
   end
  end
  local count,today=0,false
  for date=civil(a),math.min(civil(b),civil(os.time()))do
   if n(byDay[tostring(date)])>=n(r.need_money) and n(r.need_money)>0 then
    count=count+1
    if date==civil(os.time())then today=true end
   end
  end
  return count,today
 end
 local function ledger(s,a)
  s.nativeOpeningRecharge=s.nativeOpeningRecharge or {}
  local key=tostring(a)
  s.nativeOpeningRecharge[key]=s.nativeOpeningRecharge[key]or {daily={}}
  return s.nativeOpeningRecharge[key]
 end
 local function bind(op,fn,mutation)
  local rpc='rechargegift.'..op
  local original=rawget(T.handlers,rpc)
  T.handlers[rpc]=function(args,...)
   local u=T.responses['user.getUser'].ret
   if n(u.level)>70 and original then return original(args,...)end
   local ok,result=pcall(fn,args)
   if not ok then return {err='local_recharge_gift_rejected',notice=tostring(result):match(':%d+: (.*)')or tostring(result)}end
   if mutation then return {err='ok',ret=result},function()X.sync(T)end end
   return {err='ok',ret=result}
  end
 end
 bind('getInfo',function()
  local s=T.state
  local r,a,b=find(s)
  if not r then return {recharge_status='0',total_recharge_day='0',free_reward_status='0',big_reward_status='0',reward_info={}}end
  local count,today=dayCounts(s,r,a,b)
  local claimed=(s.nativeOpeningRecharge or {})[tostring(a)]or {}
  local days={}
  for k in pairs(claimed.daily or {})do days[#days+1]=k end
  table.sort(days)
  return {recharge_status=today and '1'or '0',total_recharge_day=tostring(count),free_reward_status=claimed.free and '1'or '0',
   big_reward_status=claimed.big and '1'or '0',reward_info=days}
 end)
 local function claim(op,mode)
  bind(op,function(args)
   local s=E.copy(T.state)
   local r,a,b=find(s)
   assert(r,'本期开服累充活动未开放')
   local u=s.responses['user.getUser'].ret
   assert(n(u.level)>=n(r.open_level),'活动等级不足')
   local current=ledger(s,a)
   local total=dayCounts(s,r,a,b)
   local index,items
   if mode=='free'then
    assert(not current.free,'免费礼包已领取')
    items=r.freebox_about
    current.free=true
   elseif mode=='big'then
    assert(n(r.bigreward_type)==2,'未接入该期大奖条件')
    assert(n(r.bigreward_need)>0 and total>=n(r.bigreward_need),'累计达标天数不足')
    assert(not current.big,'累计大奖已领取')
    items=r.bigreward_about
    current.big=true
   else
    local list={}
    for group in tostring(r.daybox_about or ''):gmatch('[^;]+')do list[#list+1]=group end
    index=E.int(E.arg(args,1),1,#list)
    assert(total>=index,'累计达标天数不足')
    assert(not current.daily[tostring(index)],'该档累计礼包已领取')
    current.daily[tostring(index)]=true
    items=list[index]
   end
   local values=X.parse(items)
   assert(#values>0,'原表未配置该档奖励')
   local changes={}
   X.apply(s,values,1,changes)
   X.receipt(s,'rechargegift.'..op,index or 1,1)
   E.commit(T,s,changes)
   return {items=items}
  end,true)
 end
 claim('gainFreeReward','free')
 claim('gainAccRechargeReward','daily')
 claim('gainBigReward','big')
 return function(key)
  if key~='rechargegift'then return end
  local r,a,b,zero=find(T.state)
  if not r then return end
  local data={}
  for _,k in ipairs(ActivityConfig.keyConfig.rechargegift or {})do
   if r[k]~=nil then data[k]=tostring(r[k])end
  end
  data.begin_time=ActivityOpenSvr.getTimeConfig(a)
  data.end_time=ActivityOpenSvr.getTimeConfig(b)
  return {start_time=a,end_time=b,need_open_time=zero+DAY,data={data}},n(r.open_level)
 end
end

local function installOpeningLogin(T)
 local E=require('original/economy')
 local X=require('original/exchanges')
 local function interval(s)
  local u=s.responses['user.getUser'].ret
  local lv=tonumber(u.level)or 0
  local date=tonumber(u.create_time)or 0
  if date<=0 then date=tonumber(g_tbServerInfo and g_tbServerInfo.openDateTime)or 0 end
  if lv<1 or lv>70 or date<=0 then return end
  require('db/DB_Total_login')
  local today=tonumber(os.date('!%Y%m%d',os.time()+SHIFT))*1000000+235959
  local selected
  for k in pairs(DB_Total_login.Total_login)do
   local id=tonumber(tostring(k):match('^id_(%d+)$'))
   if id then
    local r=DB_Total_login.getDataById(id)
    if r.open_time<=today and (not selected or r.open_time>selected.open_time)then selected=r end
   end
  end
  if not selected then return end
  local zero=math.floor((date+SHIFT)/DAY)*DAY-SHIFT
  local day=math.floor((os.time()-zero)/DAY)+1
  if day>=1 and day<=tonumber(selected.server_time)then return selected,day,zero end
 end
 local function observe(s,day)
  s.nativeOpeningLogin=s.nativeOpeningLogin or {days={},claimed={}}
  local info=s.nativeOpeningLogin
  local key=tostring(day)
  local dirty=not info.days[key]
  info.days[key]=true
  return info,dirty
 end
 local function list(map)
  local out={}
  for k in pairs(map)do out[#out+1]=tostring(k)end
  table.sort(out,function(a,b)return tonumber(a)<tonumber(b)end)
  return out
 end
 local function bind(rpc,fn,write)
  local old=rawget(T.handlers,rpc)
  T.handlers[rpc]=function(args,...)
   if (tonumber(T.responses['user.getUser'].ret.level)or 0)>70 and old then return old(args,...)end
   local ok,v=pcall(fn,args)
   if not ok then return {err='local_opening_login_rejected',notice=tostring(v):match(':%d+: (.*)')or tostring(v)}end
   if write then return {err='ok',ret=v},function()X.sync(T)end end
   return {err='ok',ret=v}
  end
 end
 local row,today=interval(T.state)
 if row then local _,dirty=observe(T.state,today) if dirty then T.save()end end
 bind('accgift.getAccLoginInfo',function()
  local r,day,zero=interval(T.state)
  if not r then return {start_time='0',end_time='0',va_days={},va_sign={}}end
  local info,dirty=observe(T.state,day)
  if dirty then T.save()end
  return {start_time=tostring(zero),end_time=tostring(zero+tonumber(r.server_time)*DAY-1),
   va_days=list(info.days),va_sign=list(info.claimed)}
 end)
 local function claim(rpc,retrieve)
  bind(rpc,function(args)
   local s=E.copy(T.state)
   local r,day=interval(s)
   assert(r,'开服累计登录活动未开放')
   local index=E.int(E.arg(args,1),1,day)
   local key=tostring(index)
   local info=observe(s,day)
   assert(not info.claimed[key],'该天奖励已领取')
   local u=s.responses['user.getUser'].ret
   local cost=0
   if retrieve then
    assert(index<day and not info.days[key],'只能找回已错过的奖励')
    cost=E.int(r.retrieve_gold,1,1000000000)
    assert((tonumber(u.gold_num)or 0)>=cost,'金币不足')
   else
    assert(info.days[key],'当天没有登录记录')
   end
   local raw=type(r.reward_array)=='table'and r.reward_array[index]
   assert(raw,'原表没有配置该天奖励')
   local rewards=X.parse(raw)
   assert(#rewards>0,'原表没有配置该天奖励')
   if type(r.reward_type)=='table' and tonumber(r.reward_type[index])==2 then
    rewards={rewards[E.int(E.arg(args,2),1,#rewards)]}
   end
   local changes={}
   X.apply(s,rewards,1,changes)
   if cost>0 then u.gold_num=tostring(tonumber(u.gold_num)-cost)end
   info.claimed[key]=true
   X.receipt(s,rpc,index,1)
   E.commit(T,s,changes)
   return retrieve and {need_gold=tostring(cost)}or 'ok'
  end,true)
 end
 claim('accgift.getAccLoginGift',false)
 claim('accgift.retrieve',true)
end

-- Existing transaction handlers for these two activities already read the
-- config at call time. Feed only their matching new-server window.
local function installOpeningDiscounts(T)
 local E=require('original/economy')
 local entries={
  propertyDiscount={id=11,buy='discount.buy'},
  srcexchange={id=17,buy='srcexchange.SrcExchange'},
  oneRecharge={id=12},
  weeklyFund={id=19},
  pandashop={id=7},
  baqiexpress={id=8},
  goldenRoulette={id=20},
  chestfall={id=21},
  badgeExchange={id=23},
 }
 local cache={}
 local function early()
  local u=T.responses['user.getUser'].ret
  local lv=tonumber(u.level)or 0
  return lv>=1 and lv<=70,u
 end
 local function offset(t)
  return (t[1]-1)*DAY+t[2]*3600+t[3]*60+t[4]
 end
 local function resolve(key)
  local spec=entries[key]
  if not spec then return end
  local yes,u=early()
  if not yes then return end
  local start=tonumber(u.create_time)or 0
  if start<=0 then start=tonumber(g_tbServerInfo and g_tbServerInfo.openDateTime)or 0 end
  if start<=0 then return end
  local zero=math.floor((start+SHIFT)/DAY)*DAY-SHIFT
  local now=os.time()
  if now<zero or now>=zero+28*DAY then return end
  local cached=cache[key]
  if cached and cached.zero==zero and cached.now==now then return cached.row end
  local result
  require('db/DB_New_opsvr_activity')
  local new=ActivityOpenSvr.useNewConfig()
  local id=spec.id+(new and 100 or 0)
  local exists=DB_New_opsvr_activity.getArrDataByField('id',id)[1]
  if exists then
   for _,w in ipairs(exists.server_time or {})do
    local first,last=zero+offset(w[1]),zero+offset(w[2])
    if now>=first and now<=last and exists.tablename and exists.tablename[1]then
     local name=exists.tablename[1]
     name=name:sub(1,1):upper()..name:sub(2)
     local loaded=require('db/DB_'..name)
     local native=assert(type(loaded)=='table'and loaded or _G['DB_'..name])
     local list={}
     for k in pairs(native[name])do
      local rid=tonumber(tostring(k):match('^id_(%d+)$'))
      if rid then
       local src=native.getDataById(rid)
       local data={}
       for _,f in ipairs(ActivityConfig.keyConfig[key]or {})do
        if src[f]~=nil then data[f]=tostring(src[f])end
       end
       data.start_time=ActivityOpenSvr.getTimeConfig(first)
       data.end_time=ActivityOpenSvr.getTimeConfig(last)
       if key=='weeklyFund'then
        data.prize_time=data.end_time
        data.end_time=ActivityOpenSvr.getTimeConfig(last-3*DAY)
       end
       if key=='baqiexpress'then data.item_type=src.item_type end
       list[rid]=data
      end
     end
     if next(list)then result={version=first,start_time=first,end_time=last,need_open_time=zero+DAY,data=list}end
     break
    end
   end
  end
  cache[key]={zero=zero,now=now,row=result}
  return result
 end
 local function prefix(args)
  if not args or args:count()==0 then return end
  local object=args:objectAtIndex(0)
  if object and tostring(tolua.type(object)):find('CCString',1,true)then
   return tolua.cast(object,'CCString'):getCString()
  end
 end
 local function closed()
  return {err='local_opening_discount_closed',notice='该期开服活动未开放，未扣款'}
 end
 for key,entry in pairs(entries)do
  local kind=key
  local prior=entry.buy and rawget(T.handlers,entry.buy)
  if prior then T.handlers[entry.buy]=function(args,...)
   if early() and (kind~='propertyDiscount'or prefix(args)==kind)and not resolve(kind)then return closed()end
   return prior(args,...)
  end end
 end
 local read,write=rawget(T.handlers,'srcexchange.getSrcExchangeInfo'),rawget(T.handlers,'srcexchange.SrcExchange')
 if read and write then
  local function useRound()
   local cfg=resolve('srcexchange')
   if not cfg then return end
   local s=T.state
   local tag=tostring(cfg.start_time)
   if s.nativeOpeningResourceRound~=tag then
    s.responses['srcexchange.getSrcExchangeInfo']={err='ok',ret={}}
    s.nativeOpeningResourceRound=tag
    T.save()
   end
   return true
  end
  T.handlers['srcexchange.getSrcExchangeInfo']=function(...)
   if early()and not useRound()then return {err='ok',ret={}}end
   return read(...)
  end
  T.handlers['srcexchange.SrcExchange']=function(...)
   if early()and not useRound()then return closed()end
   return write(...)
  end
 end
 return resolve
end

-- RechargeOnceModel assigns each paid gold order to one eligible tier.
local function installSingleRecharge(T,web)
 local E=require('original/economy')
 local X=require('original/exchanges')
 local function n(v)return tonumber(v)or 0 end
 local function civil(t)return math.floor((t+SHIFT)/DAY)end
 local function resolve(s,starter)
  local u=s.responses['user.getUser'].ret
  if n(u.level)<1 or n(u.level)>70 then return end
  local start=n(u.create_time)
  if start<=0 then start=n(g_tbServerInfo and g_tbServerInfo.openDateTime)end
  if start<=0 then return end
  local now=os.time()
  local day=civil(now)-civil(start)+1
  local zero=civil(start)*DAY-SHIFT
  local rows,first,last={},nil,nil
  if starter then
   require('db/DB_Openserver_single_charge')
   local native=DB_Openserver_single_charge
   local window=native.getDataById(101)
   if day<n(window.open_day)or day>n(window.close_day)then return end
   first,last=zero+(n(window.open_day)-1)*DAY,zero+n(window.close_day)*DAY-1
   for _,kind in ipairs({1,2})do
    local group=native.getArrDataByField('type',kind)
    table.sort(group,function(a,b)return n(a.id or a[1])<n(b.id or b[1])end)
    for _,row in ipairs(group)do rows[#rows+1]=native.getDataById(n(row.id or row[1]))end
   end
  else
   local cfg=web('oneRecharge')
   if not cfg then return end
   first,last=cfg.start_time,cfg.end_time
   for _,v in pairs(cfg.data)do rows[#rows+1]=v end
   table.sort(rows,function(a,b)return n(a.id)<n(b.id)end)
  end
  local buckets
  for _,r in ipairs(rows)do
   local limit=n(r.limit_time)
   if limit>0 and civil(start)>civil(now)+1-limit then return end
   if not buckets and r.activity_id and r.activity_id~=''then
    buckets={}
    for group in tostring(r.activity_id):gmatch('[^,]+')do buckets[#buckets+1]=group end
   end
  end
  if buckets and #buckets>0 then
   local chosen,byId={},{}
   for _,r in ipairs(rows)do byId[n(r.id)]=r end
   local index=math.max(1,math.min(#buckets,civil(now)-civil(first)+1))
   for id in buckets[index]:gmatch('%d+')do
    if byId[n(id)]then chosen[#chosen+1]=byId[n(id)]end
   end
   rows=chosen
  end
  if #rows==0 then return end
  local reset=buckets~=nil
  for _,r in ipairs(rows)do if n(r.is_reset)==1 then reset=true;break end end
  if reset then first=math.max(first,civil(now)*DAY-SHIFT)end
  return rows,first,last,(starter and 'opening:'or 'web:')..first
 end
 local function state(s,starter)
  local rows,a,b,tag=resolve(s,starter)
  if not rows then return end
  local done=(s.nativeOpeningSingleClaimed or {})[tag]or {}
  local assigned={}
  local source=s.nativeOpeningGoldOrders
  if type(source)~='table'then source=(s.localRecharge or {}).orders or {}end
  for _,q in ipairs(source)do
   local t=n(q.time)
   if t>=a and t<=b and q.kind=='gold'and q.currency=='voucher'and n(q.voucherCost)>0 then
    for index=#rows,1,-1 do
     local r=rows[index]
     local key=tostring(r.id)
     if n(q.amount)>=n(r.charge_gold)and n(r.charge_gold)>0 and n(assigned[key])<n(r.num)then
      assigned[key]=n(assigned[key])+1
      break
     end
    end
   end
  end
  local available={}
  for key,total in pairs(assigned)do available[key]=tostring(math.max(0,total-n(done[key])))end
  return {toReward=available,hadReward=E.copy(done)},rows,tag
 end
 for _,ns in ipairs({'onerechargenew','onerecharge'})do
  local starter=ns=='onerechargenew'
  local read=ns..'.getInfo'
  local write=ns..'.gainReward'
  T.handlers[read]=function()
   local ok,info=pcall(state,T.state,starter)
   if not ok then return {err='local_single_recharge_rejected',notice=tostring(info)}end
   if starter and not info then return {err='local_single_recharge_closed',notice='开服单充当前未开放'}end
   return {err='ok',ret=info or {toReward={},hadReward={}}}
  end
  T.handlers[write]=function(args)
   local ok,result=pcall(function()
    local s=E.copy(T.state)
    local info,rows,tag=state(s,starter)
    assert(info,'单充活动当前未开放')
    local id=E.int(E.arg(args,1),1,999999999)
    local key=tostring(id)
    assert(n(info.toReward[key])>0,'没有可领取的单充次数')
    local target
    for _,r in ipairs(rows)do if n(r.id)==id then target=r;break end end
    assert(target,'奖励不在本期配置')
    local rewards=X.parse(target.reward)
    assert(#rewards>0,'该档未配置原表奖励')
    if n(target.type)==2 then rewards={rewards[E.int(E.arg(args,2),1,#rewards)]}end
    local changes={}
    X.apply(s,rewards,1,changes)
    s.nativeOpeningSingleClaimed=s.nativeOpeningSingleClaimed or {}
    info.hadReward[key]=tostring(n(info.hadReward[key])+1)
    s.nativeOpeningSingleClaimed[tag]=info.hadReward
    X.receipt(s,write,id,1)
    E.commit(T,s,changes)
    return 'ok'
   end)
   if not ok then return {err='local_single_recharge_rejected',notice=tostring(result):match(':%d+: (.*)')or tostring(result)}end
   return {err='ok',ret=result},function()X.sync(T)end
  end
 end
end

local function openingActivities(T,web)
 local E=require('original/economy')
 local X=require('original/exchanges')
 local function n(v)return tonumber(v)or 0 end
 local function split(v,sep)
  local result={}
  for item in tostring(v or ''):gmatch('[^'..sep..']+')do result[#result+1]=item end
  return result
 end
 local function list(args,index)
  if not args or args:count()<index then return {}end
  local raw=args:objectAtIndex(index-1)
  assert(raw and tostring(tolua.type(raw)):find('CCArray',1,true),'奖励选择参数无效')
  local array=tolua.cast(raw,'CCArray')
  assert(array:count()<=100,'奖励选择数量无效')
  local values,seen={},{}
  for i=1,array:count()do
   local id=E.int(E.arg(array,i),1,999999)
   assert(not seen[id],'重复选择同一件奖励')
   seen[id]=true;values[#values+1]=id
  end
  return values
 end
 local function choose(rows,kind,choice)
  if n(kind)~=2 then return rows end
  assert(#choice==1 and rows[choice[1]],'请选择一项奖励')
  return {rows[choice[1]]}
 end
 local function ret(s)
  return s.responses['user.getUser'].ret
 end
 local function orders(s,first,last)
  local result={}
  for _,q in ipairs(s.nativeOpeningGoldOrders or (s.localRecharge or {}).orders or {})do
   if q.kind=='gold'and q.currency=='voucher'and n(q.voucherCost)>0 and n(q.time)>=first and n(q.time)<=last then
    result[#result+1]=q
   end
  end
  return result
 end
 local function bind(rpc,f,write)
  local prior=rawget(T.handlers,rpc)
  T.handlers[rpc]=function(args,...)
   if n(ret(T.state).level)>70 and prior then return prior(args,...)end
   local ok,result,after=pcall(f,args)
   if not ok then return {err='local_opening_activity_rejected',notice=tostring(result):match(':%d+: (.*)')or tostring(result)}end
   if write then return {err='ok',ret=result},after or function()X.sync(T)end end
   return {err='ok',ret=result}
  end
 end
 local function goldDebit(s,amount)
  local u=ret(s)
  assert(n(u.gold_num)>=amount,'金币不足')
  u.gold_num=tostring(n(u.gold_num)-amount)
 end
 local function grant(s,rpc,index,rewards,count,changes)
  assert(#rewards>0,'原表未配置奖励')
  changes=changes or {}
  X.apply(s,rewards,count or 1,changes)
  X.receipt(s,rpc,index,count or 1)
  E.commit(T,s,changes)
 end

 local function weekly(s)
  local cfg=web('weeklyFund')
  local row=cfg and cfg.data[1]
  if not row or n(ret(s).level)<n(row.open_lv)then return end
  local day=math.floor((os.time()+SHIFT)/DAY)-math.floor((cfg.start_time+SHIFT)/DAY)+1
  local purchaseEnd=cfg.end_time-3*DAY
  local paid=false
  for _,q in ipairs(orders(s,cfg.start_time,purchaseEnd))do
   if n(q.amount)>=n(row.recharge)and n(row.recharge)>0 then paid=true;break end
  end
  return row,cfg,day,paid
 end
 local function chooseWeekly(rows,count,choice)
  count=E.int(count,1,#rows)
  assert(#choice==count,'所选奖励数量与原表不符')
  local result={}
  for _,k in ipairs(choice)do result[#result+1]=assert(rows[k],'奖励选择超出范围')end
  return result
 end
 local function weekStore(s,cfg,create)
  if not cfg then return {daily={},super=false}end
  if create then s.nativeOpeningWeeklyFund=s.nativeOpeningWeeklyFund or {}end
  local all=s.nativeOpeningWeeklyFund or {}
  local k=tostring(cfg.start_time)
  local found=all[k]or {daily={},super=false}
  if create then all[k]=found end
  return found
 end
 bind('weeklyfund.getInfo',function()
  local _,cfg,day,paid=weekly(T.state)
  local data=weekStore(T.state,cfg)
  local claims={}
  for key in pairs(data.daily)do claims[#claims+1]=key end
  table.sort(claims,function(a,b)return n(a)<n(b)end)
  return {day_index=tostring(day or 0),weeklyfund_status=paid and '1'or '0',
   super_gift_status=data.super and '1'or '0',daily_reward_info=claims}
 end)
 bind('weeklyfund.getDailyReward',function(args)
  local s=E.copy(T.state)
  local row,cfg,day,paid=weekly(s)
  assert(row and paid,'本期周基金未开通')
  local types=split(row.day_gift_type,'|')
  local id=E.int(E.arg(args,1),1,#types)
  assert(id<=day,'尚未到该档领奖日')
  local data=weekStore(s,cfg,true)
  local key=tostring(id)
  assert(not data.daily[key],'当天奖励已领取')
  local items={}
  for _,entry in ipairs(split(row.day_gift,';'))do
   local d,reward=entry:match('^(%d+),(.+)$')
   if n(d)==id then
    for _,v in ipairs(X.parse(reward))do items[#items+1]=v end
   end
  end
  local rewards=chooseWeekly(items,types[id],list(args,2))
  data.daily[key]=true
  grant(s,'weeklyfund.getDailyReward',id,rewards)
  return 'ok'
 end,true)
 bind('weeklyfund.getSuperGift',function(args)
  local s=E.copy(T.state)
  local row,cfg,_,paid=weekly(s)
  assert(row and paid,'本期周基金未开通')
  assert(os.time()>=cfg.end_time-4*DAY,'尚未到大奖领奖日')
  local data=weekStore(s,cfg,true)
  assert(not data.super,'本期大奖已领取')
  local rewards=chooseWeekly(X.parse(row.super_gift),row.super_gift_type,list(args,1))
  data.super=true
  grant(s,'weeklyfund.getSuperGift',1,rewards)
  return 'ok'
 end,true)

 local function panda(s,create)
  local cfg=web('pandashop')
  local row=cfg and cfg.data[1]
  if not row then return end
  if create then s.nativeOpeningPanda=s.nativeOpeningPanda or {}end
  local stores=s.nativeOpeningPanda or {}
  local k=tostring(cfg.start_time)
  local data=stores[k]or {buy={},reward={},payback={},sum=0,score=0}
  if create then stores[k]=data end
  local list=orders(s,cfg.start_time,math.min(cfg.end_time,cfg.start_time+n(row.time_of_duration)+n(row.recharge_time)*3600))
  return data,row,cfg,list
 end
 local function pandaPayback(row,paid,received)
  local status,total={},0
  local available={}
  for i,q in ipairs(paid)do total=total+n(q.amount);available[i]=n(q.amount)end
  for i,value in ipairs(split(row.recharge_reward,','))do
   local money,gold=value:match('^(%d+)|(%d+)$')
   local found
   for j,nGold in ipairs(available)do
    if nGold==n(money)and nGold>0 then found=j;break end
   end
   if found then
    available[found]=0
    status[tostring(i)]={state=received[tostring(i)]and '2'or '1',reward=n(gold)}
   else
    status[tostring(i)]={state='0',reward=n(gold)}
   end
  end
  return status,total
 end
 bind('pandashop.getInfo',function()
  local data,row,cfg,paid=panda(T.state)
  if not data then return {buy={},reward={},payback={},sum='0',score='0',recharge_num='0',finish_time='0'}end
  local payback,total=pandaPayback(row,paid,data.payback)
  local result={}
  for k,v in pairs(payback)do result[k]=v.state end
  local got={}
  for k in pairs(data.reward)do got[#got+1]=k end
  return {buy=E.copy(data.buy),reward=got,payback=result,sum=tostring(data.sum),
   score=tostring(data.score),recharge_num=tostring(total),finish_time=tostring(cfg.end_time),isBuy=data.sum>0 and '1'or '0'}
 end)
 bind('pandashop.buy',function(args)
  local s=E.copy(T.state)
  local data,row,cfg=panda(s,true)
  assert(row and os.time()<cfg.start_time+n(row.time_of_duration),'本期熊猫商店购买已结束')
  local goods,prices,limits,points=split(row.item,','),split(row.current_price,','),split(row.buy_num,','),split(row.score,',')
  local id=E.int(E.arg(args,1),1,#goods)
  local count=E.int(E.arg(args,2,1),1,100)
  local key=tostring(id)
  local nextCount=n(data.buy[key])+count
  assert(n(limits[id])>0 and nextCount<=n(limits[id]),'已达该商品限购次数')
  local charges=X.parse(prices[id])
  assert(#charges>0,'原表未配置此商品价格')
  local changes={}
  for _,v in ipairs(charges)do
   if n(v[1])==3 then goldDebit(s,n(v[3])*count)else X.apply(s,{v},count,changes,true)end
  end
  data.buy[key]=nextCount
  data.sum=n(data.sum)+count
  data.score=n(data.score)+n(points[id])*count
  grant(s,'pandashop.buy',id,X.parse(goods[id]),count,changes)
  return 'ok'
 end,true)
 bind('pandashop.getReward',function(args)
  local s=E.copy(T.state)
  local data,row=panda(s,true)
  assert(row,'本期熊猫商店未开放')
  local amount=E.int(E.arg(args,1),1,1000000000)
  assert(n(data.sum)>=amount,'购买次数未达该档')
  assert(not data.reward[tostring(amount)],'该档奖励已领取')
  local reward
  for _,line in ipairs(split(row.common_reward,','))do
   local prize,threshold=line:match('^(%d+|%d+|%d+)|(%d+)$')
   if n(threshold)==amount then reward=prize;break end
  end
  assert(reward,'未配置该档购买奖励')
  data.reward[tostring(amount)]=true
  grant(s,'pandashop.getReward',amount,X.parse(reward))
  return 'ok'
 end,true)
 bind('pandashop.getPayback',function(args)
  local s=E.copy(T.state)
  local data,row,_,paid=panda(s,true)
  assert(row,'本期熊猫商店未开放')
  local id=E.int(E.arg(args,1),1,999999)
  local key=tostring(id)
  local eligible=pandaPayback(row,paid,data.payback)
  local award=eligible[key]
  local required=n(split(row.score_limit,',')[id])
  assert(award and award.state=='1'and award.reward>0 and required>0 and data.score>=required,'本档充值返还未达成或已领')
  data.payback[key]=true
  grant(s,'pandashop.getPayback',id,{{3,0,award.reward}})
  return 'ok'
 end,true)
 local function badgeStore(s,create)
  local cfg=web('badgeExchange')
  if not cfg then return end
  if create then s.nativeOpeningBadges=s.nativeOpeningBadges or {}end
  local stores=s.nativeOpeningBadges or {}
  local key=tostring(cfg.start_time)
  local data=stores[key]or {owned={},exchanged={},bought=0}
  if create then stores[key]=data end
  return data,cfg
 end
 bind('badgeexchange.getInfo',function()
  local data=badgeStore(T.state)
  local owned,exchanged={},{}
  for id,count in pairs(data and data.owned or {})do owned[#owned+1]={badge_id=id,num=tostring(count)}end
  for id,count in pairs(data and data.exchanged or {})do exchanged[#exchanged+1]={exchange_id=id,num=tostring(count)}end
  return {badge_info=owned,exchange_info=exchanged,buy_num=tostring(data and data.bought or 0)}
 end)
 bind('badgeexchange.buy',function(args)
  local s=E.copy(T.state)
  local data,cfg=badgeStore(s,true)
  local settings=cfg and cfg.data[1]
  assert(settings and os.time()<cfg.end_time-n(settings.buy_time),'徽章购买时段未开放')
  local id=E.int(E.arg(args,1),1,999999999)
  local count=E.int(E.arg(args,2,1),1,100)
  local allowed=false
  for value in tostring(settings.preview_ids or ''):gmatch('%d+')do
   if n(value)==id then allowed=true;break end
  end
  assert(allowed,'该徽章不在本期清单')
  assert(n(settings.buy_times)>0 and data.bought+count<=n(settings.buy_times),'已达本期购买上限')
  require('db/DB_Badge')
  local item=DB_Badge.getDataById(id)
  local a,b,c=tostring(item.cost or ''):match('^(%d+)|(%d+)|?(%d*)$')
  assert(a and (n(c)>0 or n(b)>0),'原表未配置徽章价格')
  local typ,tid,amount=n(a),c~='' and n(b)or 0,c~=''and n(c)or n(b)
  local changes={}
  if typ==3 then goldDebit(s,amount*count)else X.apply(s,{{typ,tid,amount}},count,changes,true)end
  local key=tostring(id)
  data.owned[key]=n(data.owned[key])+count
  data.bought=data.bought+count
  X.receipt(s,'badgeexchange.buy',id,count)
  E.commit(T,s,changes)
  return 'ok'
 end,true)
 bind('badgeexchange.exchange',function(args)
  local s=E.copy(T.state)
  local data,cfg=badgeStore(s,true)
  assert(cfg,'本期徽章兑换未开放')
  local id=E.int(E.arg(args,1),1,999999999)
  local row=assert(cfg.data[id],'兑换项目不在本期清单')
  local key=tostring(id)
  assert(n(row.num)>0 and n(data.exchanged[key])<n(row.num),'已达该档兑换上限')
  local rewards=choose(X.parse(row.rewards),row.type,list(args,2))
  for _,part in ipairs(split(row.badge_ids,','))do
   local badge,amount=part:match('^(%d+)|(%d+)$')
   assert(badge and n(amount)>0,'原表徽章材料配置无效')
   local count=n(data.owned[badge])
   assert(count>=n(amount),'徽章数量不足')
   data.owned[badge]=count-n(amount)
  end
  data.exchanged[key]=n(data.exchanged[key])+1
  grant(s,'badgeexchange.exchange',id,rewards)
  return 'ok'
 end,true)

 local function speed(s,create)
  local cfg=web('baqiexpress')
  local row=cfg and cfg.data[1]
  local level=n(ret(s).level)
  if not row or level<n(row.lv)then return end
  local t=tostring(row.get_times or ''):match('^(%d+)$')
  if not t then return end
  t=string.format('%06d',n(t))
  local limit=n(t:sub(1,2))*3600+n(t:sub(3,4))*60+n(t:sub(5,6))
  local civil=math.floor((os.time()+SHIFT)/DAY)*DAY-SHIFT
  if create then s.nativeOpeningSpeedMail=s.nativeOpeningSpeedMail or {}end
  local stores=s.nativeOpeningSpeedMail or {}
  local key=tostring(cfg.start_time)
  local data=stores[key]or {pick={},roll={},won={},pickTime=0}
  if create then stores[key]=data end
  local pool={}
  for id,v in pairs(cfg.data)do
   local low,high=tostring(v.drop_lv or ''):match('^(%d+)|(%d+)$')
   if low and level>=n(low)and level<=n(high)and n(v.item_weight)>0 and
      n(v.drop_weight)>0 and n(v.item_type)==0 and v.item then pool[#pool+1]=n(id)end
  end
  table.sort(pool)
  return data,cfg,row,pool,civil+limit
 end
 local function speedView(data,pool)
  return {rand=pool or {},pick=E.copy(data and data.pick or {}),roll=E.copy(data and data.roll or {}),pickTime=tostring(data and data.pickTime or 0)}
 end
 bind('baqiexpress.getInfo',function()
  local data,_,_,pool=speed(T.state)
  return speedView(data,pool)
 end)
 bind('baqiexpress.nextRound',function()
  local s=E.copy(T.state)
  local data,cfg,_,pool,ready=speed(s,true)
  assert(cfg and os.time()<cfg.end_time-DAY,'本期速递选奖已结束')
  assert(data.pickTime==0 or data.pickTime<ready and os.time()>=ready,'还未进入下一轮')
  data.pick,data.roll,data.won,data.pickTime={},{},{},0
  E.commit(T,s)
  return speedView(data,pool)
 end,true)
 bind('baqiexpress.pickReward',function(args)
  local s=E.copy(T.state)
  local data,cfg,row,pool,ready=speed(s,true)
  assert(cfg and os.time()<cfg.end_time-DAY,'本期速递选奖已结束')
  assert(data.pickTime==0,'本轮已经选定')
  local selected=list(args,1)
  assert(n(row.choice_num)>0 and #selected==n(row.choice_num),'选奖数量与原表不符')
  local allowed={}
  for _,id in ipairs(pool)do allowed[id]=true end
  for _,id in ipairs(selected)do assert(allowed[id],'奖励不在本轮清单')end
  data.pick,data.pickTime=selected,os.time()
  E.commit(T,s)
  local result=speedView(data,pool)
  result.rand,result.pickTime=pool,tostring(data.pickTime)
  return result
 end,true)
 bind('baqiexpress.rollReward',function(args)
  local s=E.copy(T.state)
  local data,cfg,row,_,ready=speed(s,true)
  assert(cfg and data.pickTime>0,'请先选定本轮速递奖励')
  local claimTime=ready
  if data.pickTime>=ready then claimTime=ready+DAY end
  assert(os.time()>=claimTime,'尚未到本轮领奖时间')
  local index=E.int(E.arg(args,1),1,#data.pick)
  for _,opened in ipairs(data.roll)do assert(n(opened)~=index,'该信封已领取')end
  local maximum=math.min(n(row.rec_num),n(row.free_times)+n(row.pay_times))
  assert(#data.roll<maximum,'本轮领取次数已用完')
  local changes={}
  if #data.roll>=n(row.free_times)then
   local price=split(row.price,',')[#data.roll-n(row.free_times)+1]
   local charges=X.parse(price)
   assert(#charges>0,'原表未配置额外领取价格')
   for _,v in ipairs(charges)do
    if n(v[1])==3 then goldDebit(s,n(v[3]))else X.apply(s,{v},1,changes,true)end
   end
  end
  local options,total={},0
  for _,id in ipairs(data.pick)do
   local v=cfg.data[id]
   if v and not data.won[tostring(id)]and n(v.drop_weight)>0 then
    total=total+n(v.drop_weight)
    options[#options+1]={id=id,weight=n(v.drop_weight),reward=v.item}
   end
  end
  assert(total>0,'本轮没有剩余可领取奖励')
  local ticket=math.random(total)
  local selected
  for _,v in ipairs(options)do ticket=ticket-v.weight if ticket<=0 then selected=v;break end end
  assert(selected,'未取得本轮奖励')
  data.won[tostring(selected.id)]=true
  data.roll[#data.roll+1]=index
  grant(s,'baqiexpress.rollReward',selected.id,X.parse(selected.reward),1,changes)
  return {index=index,reward=selected.reward,guild={}}
 end,true)
 bind('baqiexpress.getGuildInfo',function()return {}end)
 local function localDay(at)return math.floor((at+SHIFT)/DAY)end
 local function rouletteTime(zero,text)
  local a,b=tostring(text or ''):match('^(%d%d%d%d%d%d%d%d)|(%d%d%d%d%d%d%d%d)$')
  local function stamp(t)
   return zero+(n(t:sub(1,2))-1)*DAY+n(t:sub(3,4))*3600+n(t:sub(5,6))*60+n(t:sub(7,8))
  end
  if a then return stamp(a),stamp(b)end
 end
 local function roulette(s,create)
  local cfg=web('goldenRoulette')
  local row=cfg and cfg.data[1]
  if not row or n(ret(s).level)<n(row.lv)then return end
  local u=ret(s)
  local start=n(u.create_time)
  if start<=0 then start=n(g_tbServerInfo and g_tbServerInfo.openDateTime)end
  local zero=localDay(start)*DAY-SHIFT
  local drawA,drawB=rouletteTime(zero,row.time_process)
  local shopA,shopB=rouletteTime(zero,row.time_exchange)
  assert(drawA and shopA,'未定位轮盘原表时段')
  if create then s.nativeOpeningRoulette=s.nativeOpeningRoulette or {}end
  local stores=s.nativeOpeningRoulette or {}
  local key=tostring(cfg.start_time)
  local data=stores[key]or {grid={},task={},shop={},progress={},login={},spent=0,earned=0,gold=0,allGold=0}
  if create then stores[key]=data end
  local today=localDay(os.time())-localDay(drawA)+1
  local paid,threshold=0,n(row.gold_exh)
  if threshold>0 then
   for _,q in ipairs(orders(s,drawA,drawB))do paid=paid+math.floor(n(q.amount)/threshold)end
  end
  local paidCap=math.max(0,n(row.recharge_num))
  return data,row,{drawA=drawA,drawB=drawB,shopA=shopA,shopB=shopB,day=today,paid=math.min(paid,paidCap)}
 end
 local function roulettePositions(r)
  local grid,titles={},{}
  for _,k in ipairs(split(r.ltc_position,'|'))do titles[n(k)]=2 end
  for _,k in ipairs(split(r.rare_position,'|'))do titles[n(k)]=3 end
  local senior,rare=split(r.senior_weight,'|'),split(r.rare_weight,'|')
  local rest,ii,jj,ordinary=10000,0,0,0
  for i=1,n(r.com_num)+n(r.senior_num)+n(r.rare_num)do
   local typ=titles[i]or 1
   local weight=0
   if typ==2 then ii=ii+1;weight=n(senior[ii])
   elseif typ==3 then jj=jj+1;weight=n(rare[jj])
   else ordinary=ordinary+1 end
   rest=rest-weight
   grid[i]={typ=typ,weight=weight,index=typ==1 and ordinary or 0}
  end
  assert(rest>=0 and ordinary>0 and ii==n(r.senior_num)and jj==n(r.rare_num),'轮盘格子原表无效')
  for _,v in ipairs(grid)do if v.typ==1 then v.weight=rest/ordinary end end
  return grid
 end
 local function roulettePool(r,typ)
  return split(r[({'ltc_com','ltc_senior','ltc_rare'})[typ]],';')
 end
 local function rouletteTaskStatus(data,r)
  local kind=n(r.task_type)
  if kind==1 then return data.login[tostring(r.task_value)]and n(r.task_value)or 0 end
  return n(data.progress[tostring(kind)])
 end
 bind('goldenroulette.getInfo',function()
  local s=T.state
  local data,row,window=roulette(s,true)
  if not data then return {gold_finger_num='0',gold_num='0',grid_info={},task_info={},day_login_info={},day_index='0',sum_finger='0',sum_gold_num='0'}end
  local day=tostring(window.day)
  if not data.login[day]then data.login[day]='1';T.save()end
  require('db/DB_Gold_roulette_task')
  local tasks={}
  for _,v in pairs(DB_Gold_roulette_task.Gold_roulette_task)do
   local r=DB_Gold_roulette_task.getDataById(v[1])
   local typ,key=tostring(r.task_type),tostring(r.id)
   local progress=rouletteTaskStatus(data,r)
   tasks[typ]=tasks[typ]or {}
   tasks[typ][key]={finish_num=tostring(progress),status=data.task[key]and '2'or (progress>=n(r.task_value)and '1'or '0')}
  end
  local cells={}
  for index,v in ipairs(roulettePositions(row))do if v.typ~=1 then cells[tostring(index)]=n(data.grid[tostring(index)])end end
  return {gold_finger_num=tostring(math.max(0,window.paid+data.earned-data.spent)),gold_num=tostring(data.gold),
   grid_info=cells,task_info=tasks,day_login_info=E.copy(data.login),day_index=day,sum_finger=tostring(window.paid),sum_gold_num=tostring(data.allGold)}
 end)
 bind('goldenroulette.putItemToGrid',function(args)
  local s=E.copy(T.state)
  local data,row,window=roulette(s,true)
  assert(row and os.time()>=window.drawA and os.time()<window.drawB,'轮盘抽奖阶段未开放')
  local grid=roulettePositions(row)
  local pos=E.int(E.arg(args,1),1,#grid)
  assert(grid[pos].typ~=1,'普通奖励格无需设置')
  local pool=roulettePool(row,grid[pos].typ)
  local id=E.int(E.arg(args,2),1,#pool)
  local key=tostring(pos)
  for other,value in pairs(data.grid)do
   if other~=key and grid[n(other)]and grid[n(other)].typ==grid[pos].typ then assert(n(value)~=id,'同类奖励不能重复摆放')end
  end
  data.grid[key]=id
  E.commit(T,s)
  return 'ok'
 end,true)
 bind('goldenroulette.rouletteDraw',function(args)
  local s=E.copy(T.state)
  local data,row,window=roulette(s,true)
  assert(row and os.time()>=window.drawA and os.time()<window.drawB,'轮盘抽奖阶段未开放')
  local times=E.int(E.arg(args,1),1,100)
  local cost=E.int(row.consume,1,1000000)*times
  assert(window.paid+data.earned-data.spent>=cost,'金手指不足')
  local grid=roulettePositions(row)
  for index,v in ipairs(grid)do
   if v.typ~=1 then
    v.index=n(data.grid[tostring(index)])
    assert(v.index>0 and roulettePool(row,v.typ)[v.index],'请先填满轮盘奖励格')
   end
  end
  local gains=split(row.ltc_gold,'|')
  local details,all,raw={}, {}, {}
  local added=0
  for _=1,times do
   local token=math.random()*10000
   local pos
   for i,v in ipairs(grid)do token=token-v.weight if token<0 then pos=i;break end end
   local cell=assert(grid[pos],'原表轮盘权重无效')
   local item=roulettePool(row,cell.typ)[cell.index]
   local earned=math.max(0,math.min(n(gains[cell.typ]),n(row.gold_max)-data.allGold-added))
   added=added+earned
   for _,v in ipairs(X.parse(item))do all[#all+1]=v end
   raw[#raw+1]=item
   details[#details+1]={pos=tostring(pos),reward=item,gold_num=tostring(earned)}
  end
  data.spent=data.spent+cost
  data.gold=data.gold+added
  data.allGold=data.allGold+added
  grant(s,'goldenroulette.rouletteDraw',times,all)
  return {all_reward=table.concat(raw,','),details_info=details,all_gold_num=added}
 end,true)
 bind('goldenroulette.getTaskReward',function(args)
  local s=E.copy(T.state)
  local data,row,window=roulette(s,true)
  assert(row and os.time()>=window.drawA and os.time()<window.drawB,'轮盘任务阶段未开放')
  require('db/DB_Gold_roulette_task')
  local id=E.int(E.arg(args,1),1,999999999)
  local r=DB_Gold_roulette_task.getDataById(id)
  local key=tostring(id)
  assert(not data.task[key]and rouletteTaskStatus(data,r)>=n(r.task_value),'任务未达成或已领奖')
  local rewards,amount={},0
  for _,v in ipairs(X.parse(r.task_reward))do
   if n(v[1])==69 and n(v[2])==60133 then amount=amount+n(v[3])
   else rewards[#rewards+1]=v end
  end
  assert(amount>0 or #rewards>0,'原表未配置任务奖励')
  local changes={}
  if #rewards>0 then X.apply(s,rewards,1,changes)end
  data.task[key]=true
  data.earned=data.earned+amount
  X.receipt(s,'goldenroulette.getTaskReward',id,1)
  E.commit(T,s,changes)
  return 'ok',function()
   X.sync(T)
   if amount>0 and GoldenRouletteModel and GoldenRouletteModel.addGoldFinger then GoldenRouletteModel.addGoldFinger(amount)end
  end
 end,true)
 bind('goldenroulette.resetTask',function()
  error('当前轮盘原表未开放重置任务')
 end,true)
 bind('goldenroulette.getShopInfo',function()
  local data=roulette(T.state)
  return E.copy(data and data.shop or {})
 end)
 bind('goldenroulette.exchangeItem',function(args)
  local s=E.copy(T.state)
  local data,row,window=roulette(s,true)
  assert(row and os.time()>=window.shopA and os.time()<window.shopB,'轮盘兑换阶段未开放')
  require('db/DB_Gold_roulette_shop')
  local id=E.int(E.arg(args,1),1,999999999)
  local count=E.int(E.arg(args,2,1),1,100)
  local item=DB_Gold_roulette_shop.getDataById(id)
  local items=item.selling_goods
  assert(type(items)=='table'and type(items[2])=='table'and type(items[3])=='table','兑换原表无效')
  local price=E.int(items[2][1],1,1000000)
  local key=tostring(id)
  assert(n(data.shop[key])+count<=n(items[3][1]),'已达兑换上限')
  assert(data.gold>=price*count,'活动黄金不足')
  data.gold=data.gold-price*count
  data.shop[key]=n(data.shop[key])+count
  grant(s,'goldenroulette.exchangeItem',id,X.parse(items[1]),count)
  return 'ok'
 end,true)
 local function hookRoulette(rpc,typ,measure)
  local old=rawget(T.handlers,rpc)
  if not old then return end
  T.handlers[rpc]=function(args,...)
   local reply,after=old(args,...)
   if reply and reply.err=='ok'and type(reply.ret)=='table'then
    local value=measure(reply.ret)
    if value>0 then
     local data,_,window=roulette(T.state,true)
     if data and os.time()>=window.drawA and os.time()<window.drawB then
      local key=tostring(typ)
      data.progress[key]=n(data.progress[key])+value
      T.save()
     end
    end
   end
   return reply,after
  end
 end
 function T.installOpeningRouletteHooks()
  local function main(r)
   return r.stage_complete~=false and n(r.getscore)>0 and math.max(1,n(r.sweep_times))or 0
  end
  for _,rpc in ipairs({'ncopy.doBattle','ncopy.reFight','ncopy.sweep'})do hookRoulette(rpc,3,main)end
  hookRoulette('arena.challenge',2,function(r)return r.ret=='ok'and type(r.atk)=='table'and #r.atk or 0 end)
  hookRoulette('explore.explores',4,function(r)
   local count=0
   for _,v in ipairs(r)do if v.ret=='ok'then count=count+1 end end
   return count
  end)
 end
 -- The published HeavenBox help defines five/six bags and the type weights.
 -- The original reward entries supply all item IDs and amounts.
 local function chest(s,create)
  local cfg=web('chestfall')
  local row=cfg and cfg.data[1]
  local now=os.time()
  if not row or n(ret(s).level)<n(row.level)or now<cfg.start_time+n(row.show_time)then return end
  local day=math.floor((now+SHIFT)/DAY)
  local midnight=day*DAY-SHIFT
  local function seconds(t)
   return n(t:sub(1,2))*3600+n(t:sub(3,4))*60+n(t:sub(5,6))
  end
  local opened=false
  for _,period in ipairs(split(row.reward_time,','))do
   local a,b=period:match('^(%d%d%d%d%d%d)|(%d%d%d%d%d%d)$')
   if a and now>=midnight+seconds(a)and now<=midnight+seconds(b)then opened=true;break end
  end
  if not opened then return end
  local stores=s.nativeOpeningHeavenBox
  if not stores and create then stores={} s.nativeOpeningHeavenBox=stores end
  local tag=tostring(cfg.start_time)..':'..day
  local data=stores and stores[tag]
  if not data and create then
   data={slots={},display={},received=0}
   local weights,total={},0
   for _,part in ipairs(split(row.box_weight,','))do
    local q,w=part:match('^(%d+)|(%d+)$')
    if q and n(w)>0 then weights[#weights+1]={quality=n(q),weight=n(w)} total=total+n(w)end
   end
   assert(total>0,'原表未配置福袋品质权重')
   local count=math.random(5,6)
   for i=1,count do
    local draw=math.random(total)
    local quality
    for _,v in ipairs(weights)do draw=draw-v.weight if draw<=0 then quality=v.quality;break end end
    data.slots[i]={quality=quality,claimed=false}
   end
   stores[tag]=data
   return data,row,true
  end
  return data,row,false
 end
 local function chestAward(r,quality)
  local entry=X.parse(r['box_reward_'..quality])
  local byKind,order={},{}
  for _,v in ipairs(entry)do
   local key=tostring(v[1])..'|'..tostring(v[2])
   if not byKind[key]then byKind[key]={};order[#order+1]=key end
   byKind[key][#byKind[key]+1]=v
  end
  local weights=quality==5 and {23,30,15,15,17}or (quality==6 and {50,50})
  assert(weights and #weights==#order,'福袋奖池与公示类别不一致')
  local token=math.random(100)
  for i,weight in ipairs(weights)do
   token=token-weight
   if token<=0 then
    local pool=byKind[order[i]]
    return pool[math.random(#pool)]
   end
  end
 end
 bind('chestfall.getChestList',function()
  local s=T.state
  local data,_,dirty=chest(s,true)
  if not data then return {list={},rewarded='0'}end
  local result,indexed={},{}
  for i,v in ipairs(data.slots)do
   if not v.claimed then
    indexed[#indexed+1]=i
    result[#result+1]={quality=tostring(v.quality),index=tostring(#indexed)}
   end
  end
  if dirty or table.concat(indexed,',')~=table.concat(data.display,',')then data.display=indexed;T.save()end
  return {list=result,rewarded=tostring(data.received)}
 end)
 bind('chestfall.openChest',function(args)
  local s=E.copy(T.state)
  local data,row=chest(s)
  assert(data and row,'当前没有可领的福袋')
  local index=E.int(E.arg(args,1),1,#data.display)
  local box=assert(data.slots[data.display[index]],'该福袋不在当前列表')
  assert(not box.claimed,'该福袋已领取')
  local award=assert(chestAward(row,box.quality),'原表未配置福袋奖励')
  box.claimed=true
  data.received=data.received+1
  grant(s,'chestfall.openChest',index,{award})
  return {rewarded=tostring(data.received),rewards=table.concat(award,'|')}
 end,true)
end

function M.install(T)
 -- Ensure hero hid allocator stays >= 91000000 (BattleDataUtil.isHero requires hid >= 10000000)
 -- and auto-heal any existing 7-digit hero hids (e.g. 9000010 from fragment synthesis) on boot.
 pcall(function()
  local s=T.state
  local rs=s and s.responses
  local heroes=rs and rs['hero.getAllHeroes'] and rs['hero.getAllHeroes'].ret
  local changed=false
  if s and (tonumber(s.stoneSerial254)or 0)<91000000 then
   s.stoneSerial254=91000000
   changed=true
  end
  if type(heroes)=='table'then
   local remap={}
   local nextId=math.max(91000000,tonumber(s.stoneSerial254)or 91000000)
   for k,h in pairs(heroes)do
    local hidNum=tonumber(k)or (type(h)=='table'and tonumber(h.hid))
    if hidNum and hidNum>0 and hidNum<10000000 then
     repeat nextId=nextId+1 until not heroes[tostring(nextId)]
     remap[tostring(k)]=tostring(nextId)
    end
   end
   if next(remap)then
    for oldId,newId in pairs(remap)do
     local h=heroes[oldId]
     if type(h)=='table'then
      h.hid=newId
      heroes[newId]=h
      heroes[oldId]=nil
     end
    end
    local function patchSlots(arr)
     if type(arr)~='table'then return end
     for k,v in pairs(arr)do
      local mapped=remap[tostring(v)]
      if mapped then arr[k]=mapped end
     end
    end
    for _,fkey in ipairs({'formation.getSquad','formation.getFormation','formation.getBench','formation.getBenchFmt','formation.getExtra'})do
     if rs[fkey] and type(rs[fkey].ret)=='table'then patchSlots(rs[fkey].ret)end
    end
    local assist=rs['formation.getAssistHeros'] and rs['formation.getAssistHeros'].ret
    if type(assist)=='table'then
     for _,slot in pairs(assist)do
      if type(slot)=='table'then
       for _,v in pairs(slot)do
        if type(v)=='table'and v.hid and remap[tostring(v.hid)]then v.hid=remap[tostring(v.hid)]end
       end
      end
     end
    end
    s.stoneSerial254=math.max(tonumber(s.stoneSerial254)or 91000000,nextId)
    changed=true
    if _G.ORIGINAL_LOG then pcall(_G.ORIGINAL_LOG,'HERO_HID_MIGRATE_8DIGIT count='..tostring(nextId-91000000))end
   end
  end
  if changed and T.save then pcall(T.save)end
 end)
 installLevelWelfare(T)
 installCarnival(T)
 local function openingAccountEarly()
  local u=T.responses and T.responses['user.getUser'] and T.responses['user.getUser'].ret
  local lv=tonumber(u and u.level)or 0
  return lv>=1 and lv<=70
 end
 pcall(function()
  local E=require('original/economy')
  require('script/module/newServerReward/OpenServerModel')
  local function feedCarnival()
   local fn=rawget(T.handlers,'weekweal.getInfo')
   local r=fn and fn()
   if r and r.err=='ok'and type(r.ret)=='table'and next(r.ret)and OpenServerModel and OpenServerModel.setStatusData then
    OpenServerModel.setStatusData(E.copy(r.ret))
    return r.ret
   end
  end
  feedCarnival()
  if OpenServerModel and OpenServerModel.isClosed then
   local origIsClosed=OpenServerModel.isClosed
   OpenServerModel.isClosed=function(...)
    if openingAccountEarly()then
     local data=feedCarnival()
     if data then
      local cur=OpenServerModel.getCurDay and tonumber(OpenServerModel.getCurDay())or 1
      local close=tonumber(data.CLOSEDAY)or 9
      if cur>=1 and cur<close then return false end
     end
    end
    return origIsClosed(...)
   end
  end
 end)
 installOpeningShops(T)
 installOpeningLogin(T)
 local A=assert(ActivityConfigUtil)
 local hidden=installOpeningWebFilter(T,A)
 local openingConfig=installOpeningRecharge(T)
 local openingDiscount=installOpeningDiscounts(T)
 installSingleRecharge(T,openingDiscount)
 openingActivities(T,openingDiscount)
 local data,open=A.getDataByKey,A.isActivityOpen
 -- These menus read data directly as well as checking isActivityOpen.
 -- Keep an archived campaign from being used as a purchasable opening offer.
 local openingOnly={propertyDiscount=true,srcexchange=true,rechargegift=true,oneRecharge=true,
  weeklyFund=true,pandashop=true,baqiexpress=true,badgeExchange=true,goldenRoulette=true,chestfall=true,
  monthlyFund=true,navigationFund=true,spend=true,equipmentDiscount=true,conchDiscount=true,
  treasureDiscount=true,exclusiveDiscount=true,limitLegendSwap=true,legendSwap=true}
 local function openingAccount()
  local level=tonumber(T.responses['user.getUser'].ret.level)or 0
  return level>=1 and level<=70
 end
 pcall(function()
  local okL,LS=pcall(require,'original/legendswap')
  if okL and type(LS)=='table'and type(LS.tick)=='function'then
   local origTick=LS.tick
   LS.tick=function(...)
    if openingAccount()then return end
    return origTick(...)
   end
  end
  require('script/module/wonderfulActivity/legendSwap/LegendSwapModel')
  if LegendSwapModel and LegendSwapModel.isActivityOpen then
   local origLegendOpen=LegendSwapModel.isActivityOpen
   LegendSwapModel.isActivityOpen=function(...)
    if openingAccount()then return false end
    return origLegendOpen(...)
   end
  end
 end)
 local function refresh(key,...)
  local fromOpening=openingConfig(key)or openingDiscount(key)
  if fromOpening then return fromOpening end
  if openingOnly[key]and openingAccount()then return {data={}}end
  local row=data(key,...)
  local kind=types[key]
  if kind and not hidden(key)and type(row)=='table'then row.start_time,row.end_time=M.window(kind,os.time())end
  return row
 end
 A.getDataByKey=refresh
 A.isActivityOpen=function(key,...)
  local fromOpening,need=openingConfig(key)
  if not fromOpening then
   fromOpening=openingDiscount(key)
   local row=fromOpening and fromOpening.data[1]or {}
   need=tonumber(row.open_lv or row.level or row.lv)or 0
  end
  if fromOpening then return (tonumber(T.responses['user.getUser'].ret.level)or 0)>=need end
  if hidden(key)or (openingOnly[key]and openingAccount())then return false end
  if not types[key]then return open(key,...)end
  local row=refresh(key,...)
  if type(row)~='table'or type(row.data)~='table'or not next(row.data)then return false end
  local line=row.data[1]or {}
  local need=tonumber(row.open_lv or row.need_level or line.open_lv or line.need_level)or 0
  local u=T.responses['user.getUser'].ret
  return (tonumber(u.level)or 0)>=need
 end
 for key in pairs(types)do refresh(key)end
 local prior=rawget(T.handlers,'topupfund2.getTopupFundInfo')
 if prior then T.handlers['topupfund2.getTopupFundInfo']=function(...)refresh('topupFund2');return prior(...)end end
 pcall(require,'script/module/BountyOrder/BountyOrderDBUtil')
 if BountyOrderDBUtil and BountyOrderDBUtil.getConfig then
  local origGet=BountyOrderDBUtil.getConfig
  local cached
  BountyOrderDBUtil.getConfig=function()
   local ok,res=pcall(origGet)
   if ok and res then return res end
   local s,e=M.window('month',os.time())
   if cached and cached.start_time==s and cached.end_time==e+1 then return cached end
   require('db/DB_Bounty_order')
   local first=DB_Bounty_order.getDataById(1)
   local last=DB_Bounty_order.getDataById(DB_Bounty_order.getTotalNumber())
   cached={
    server_time=last.server_time or first.server_time,
    start_time=s,end_time=e+1,
    lv_exp=last.lv_exp or first.lv_exp,
    count_downtime=last.count_downtime or first.count_downtime,
    buy_exp=last.buy_exp or first.buy_exp,
    reward=last.reward or first.reward,
    premium_award=last.premium_award or first.premium_award,
    display_effects=last.display_effects or first.display_effects,
   }
   local resp=T.responses and T.responses['bountyorder.getInfo']
   if resp and type(resp.ret)=='table'and tonumber(resp.ret.round_start)~=s then
    resp.ret.round_start=tostring(s)
   end
   local m=BountyOrderModel and BountyOrderModel.getData and BountyOrderModel.getData()
   if m and tonumber(m.round_start)~=s and BountyOrderModel.resetData then
    BountyOrderModel.resetData(s)
   end
   return cached
  end
 end
end
return M
