-- Native tower contract. Source: MainImpelDownCtrl/View/Model, DB_Tower and DB_Tower_layer.
local M={}
function M.install(T,dependencies)
 local E=require('original/economy')local X=require('original/exchanges')
 require('db/DB_Tower')require('db/DB_Tower_layer')
 local function number(v)return tonumber(v)or 0 end
 local function config()return DB_Tower.getDataById(1)end
 local function row(id)return DB_Tower_layer.getDataById(id)end
 local total=0 for _,r in pairs(DB_Tower_layer.Tower_layer)do if type(r)=='table'then total=total+1 end end
 local function day()return os.date('!%Y-%m-%d',os.time()+28800)end
 local function prepare(s)
  local g=s.nativeTower
  if not g then
   local old=s.zzTower or {}local current=number(old.layer)if current<1 then current=1 end
   local highest=number(old.max)
   -- Legacy {layer=1,max=1} was the initializer, not a completed battle.
   if current==1 and highest==1 then highest=0 end
   g={cur_level=current,max_level=highest,used_atk_num=0,buy_atk_num=0,used_reset_num=0,overmatch_layer=number(old.overmatch_layer),overmatch_cnt=0,overmatch_buy_cnt=0,sweepInfo={},noGainSweepReward={},date=day()}
   s.nativeTower=g
  end
  if g.date~=day()then g.date=day()g.used_reset_num=0 g.overmatch_cnt=0 g.overmatch_buy_cnt=0 end
  s.zzTower=s.zzTower or {}s.zzTower.layer=g.cur_level s.zzTower.max=g.max_level
  return g
 end
 local function advance(g,id)
  g.max_level=math.max(number(g.max_level),id)g.cur_level=id<total and id+1 or 0
 end
 local function info(g)
  local out={}
  for _,key in ipairs({'cur_level','max_level','used_atk_num','buy_atk_num','used_reset_num','overmatch_layer','overmatch_cnt','overmatch_buy_cnt'})do out[key]=tostring(g[key])end
  out.sweepInfo=E.copy(g.sweepInfo)out.noGainSweepReward=E.copy(g.noGainSweepReward)
  return out
 end
 local function commit(s,changes)
  local g=prepare(s)s.responses['tower.getTowerInfo']={err='ok',ret=info(g)}
  local shop=s.responses['tower.getTowerShopInfo']if shop and shop.ret then shop.ret.max_level=tostring(g.max_level)end
  E.commit(T,s,changes)
 end
 local function reward(layer)
  if number(layer.type)==1 then
   local values={}if number(layer.belly)>0 then values[#values+1]={1,0,number(layer.belly)}end
   if number(layer.prison)>0 then values[#values+1]={21,0,number(layer.prison)}end return values
  end
  local values={}for id,count in tostring(layer.items or ''):gmatch('(%d+)|(%d+)')do values[#values+1]={7,tonumber(id),tonumber(count)}end return values
 end
 local function checked(g,id,kind)
  assert(id==number(g.cur_level)and id>=1 and id<=total,'请按当前推进城进度操作')
  assert(next(g.sweepInfo)==nil and next(g.noGainSweepReward)==nil,'请先完成扫荡并领取奖励')
  local layer=row(id)assert(number(layer.type)==kind,'该层操作类型不匹配')return layer
 end
 local function wrap(name,fn)
  T.handlers[name]=function(args)
   local ok,result=pcall(fn,args)
   if not ok then return {err='local_tower_rejected',notice=tostring(result):match(':%d+: (.*)')or tostring(result)}end
   return {err='ok',ret=result}
  end
 end
 local function finishSweep(g,force)
  local sw=g.sweepInfo
  if next(sw)==nil then return end
  local finish=number(sw.plan_end_lv)
  if not force and os.time()<number(sw.plan_end_time)then
   local elapsed=math.max(0,os.time()-number(sw.start_time))local count=math.floor(elapsed/number(config().wipeCd))
   finish=number(sw.start_lv)-1
   for id=number(sw.start_lv),number(sw.plan_end_lv)do
    if number(row(id).type)==1 then if count<=0 then break end count=count-1 end
    finish=id
   end
  end
  local first=number(sw.start_lv)
  g.sweepInfo={}
  if finish>=first then g.noGainSweepReward={start_lv=first,end_lv=finish}g.cur_level=finish<total and finish+1 or 0 end
  return finish
 end
 wrap('tower.getTowerInfo',function()
  local s=E.copy(T.state)local g=prepare(s)
  if next(g.sweepInfo)~=nil and os.time()>=number(g.sweepInfo.plan_end_time)then finishSweep(g,true)end
  commit(s)return info(g)
 end)
 wrap('tower.defeatMonster',function(args)
  local id=E.int(E.arg(args,1),1,total)local s=E.copy(T.state)local g=prepare(s)local layer=checked(g,id,1)
  local u=s.responses['user.getUser'].ret assert(number(u.level)>=number(layer.needLevel),'等级不足')
  assert(number(g.used_atk_num)<number(config().loseTimes)+number(g.buy_atk_num),'挑战失败次数已用完')
  local packed,won=dependencies.fight(number(layer.stronghold),id)assert(type(packed)=='string','战斗记录生成失败')
  local changes={}
  if won then X.apply(s,reward(layer),1,changes)advance(g,id)else g.used_atk_num=number(g.used_atk_num)+1 end
  commit(s,changes)
  return {fightRet=packed,appraisal=won and 'SSS'or'F',layer=tostring(id)}
 end)
 wrap('tower.obtainBoxReward',function(args)
  local id=E.int(E.arg(args,1),1,total)local s=E.copy(T.state)local g=prepare(s)local layer=checked(g,id,2)local changes={}
  X.apply(s,reward(layer),1,changes)advance(g,id)commit(s,changes)return 'ok'
 end)
 wrap('tower.resetTower',function()
  local s=E.copy(T.state)local g=prepare(s)assert(next(g.sweepInfo)==nil and next(g.noGainSweepReward)==nil,'请先结束扫荡并领取奖励')
  local used=number(g.used_reset_num)assert(used<number(config().times),'今日重置次数已用完')local fees={}
  for n in tostring(config().cost):gmatch('%d+')do fees[#fees+1]=tonumber(n)end
  local fee=assert(fees[used+1],'缺少重置费用原表')local changes={}
  if fee>0 then X.apply(s,{{3,0,fee}},1,changes,true)end
  g.used_reset_num=used+1 g.cur_level=1 g.used_atk_num=0 g.buy_atk_num=0 commit(s,changes)return 'ok'
 end)
 wrap('tower.buyDefeatNum',function()
  local s=E.copy(T.state)local g=prepare(s)local costs={}for n in tostring(config().loseTimeGold):gmatch('%d+')do costs[#costs+1]=tonumber(n)end
  local index=number(g.buy_atk_num)+1 local fee=assert(costs[math.min(index,#costs)],'缺少购买失败次数费用')local changes={}
  X.apply(s,{{3,0,fee}},1,changes,true)g.buy_atk_num=index commit(s,changes)return 'ok'
 end)
 wrap('tower.sweep',function()
  local s=E.copy(T.state)local g=prepare(s)assert(next(g.sweepInfo)==nil and next(g.noGainSweepReward)==nil,'已有扫荡或奖励待处理')
  local first=number(g.cur_level)local last=number(g.max_level)assert(first>=1 and first<=last,'当前没有可扫荡的已通关层')
  local battles=0 for id=first,last do if number(row(id).type)==1 then battles=battles+1 end end
  local now=os.time()g.sweepInfo={start_lv=first,start_time=now,plan_end_lv=last,plan_end_time=now+battles*number(config().wipeCd)}
  local result=E.copy(g.sweepInfo)commit(s)return result
 end)
 wrap('tower.endSweep',function()
  local s=E.copy(T.state)local g=prepare(s)assert(next(g.sweepInfo)~=nil,'当前没有扫荡')local last=finishSweep(g,false)commit(s)return tostring(last)
 end)
 wrap('tower.sweepByGold',function()
  local s=E.copy(T.state)local g=prepare(s)assert(next(g.sweepInfo)~=nil,'当前没有扫荡')
  local cursor=E.copy(g)finishSweep(cursor,false)
  local current=number(cursor.cur_level)if current==0 then current=total end
  require('script/module/impelDown/ImpelDownMainModel')
  local fee=ImpelDownMainModel.getHowManyWarLayerBetweenId(current,number(g.sweepInfo.plan_end_lv))*number(config().wipeCost)
  assert(fee>=0,'扫荡范围不合法')local changes={} 
  if fee>0 then X.apply(s,{{3,0,fee}},1,changes,true)end finishSweep(g,true)commit(s,changes)return 'ok'
 end)
 wrap('tower.obtainSweepReward',function()
  local s=E.copy(T.state)local g=prepare(s)
  if next(g.sweepInfo)~=nil and os.time()>=number(g.sweepInfo.plan_end_time)then finishSweep(g,true)end
  local pending=g.noGainSweepReward assert(next(pending)~=nil,'当前没有待领取扫荡奖励')local changes={}
  for id=number(pending.start_lv),number(pending.end_lv)do X.apply(s,reward(row(id)),1,changes)end
  g.noGainSweepReward={}commit(s,changes)return 'ok'
 end)
 T.nativeTower=M M.total=total
end
return M
