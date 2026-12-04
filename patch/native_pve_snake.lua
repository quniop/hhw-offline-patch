-- Native giant-snake settlement, scoped to copy 300001. Other daily copies are unchanged.
local M={}
function M.install(T,dependencies)
 local E=require('original/economy')local X=require('original/exchanges')local A=assert(T.__acopyProgress)
 require('db/DB_Activitycopy')require('db/DB_Stronghold')require('db/DB_Level_up_exp')
 local id=300001 local cfg=DB_Activitycopy.getDataById(id)
 local function num(v)return tonumber(v)or 0 end
 local function list(text)local out={}for value in tostring(text):gmatch('[^|]+')do out[#out+1]=assert(tonumber(value))end return out end
 local growth=list(cfg.levelup)local hpup=list(cfg.hpup)
 local scale=assert(tonumber(dependencies.hpScale or 1))assert(scale>0,'巨蛇倍率必须大于零')
 local function hp(value)return math.max(1,math.floor(value*scale))end
 local function snake(state)
  -- Existing user-authored zzSnake remains the authoritative progress, not old captured lv27.
  local prior=tonumber(state.nativeSnakeHpScale)or 1
  if type(state.zzSnake)~='table'or not tonumber(state.zzSnake.level)or not tonumber(state.zzSnake.kills)or not tonumber(state.zzSnake.hp)then
   state.zzSnake={level=1,kills=0,hp=hp(MainCopyModel.getSnakeBaseHp())}
  elseif prior~=scale then
   state.zzSnake.hp=hp(num(state.zzSnake.hp)/prior)
  end
  if scale~=1 or state.nativeSnakeHpScale then state.nativeSnakeHpScale=scale end
  return state.zzSnake
 end
 local function packet(s)return {ack='ok',snake_level=tostring(s.level),sum_killed_times=tostring(s.kills),snake_hp=tostring(s.hp)}end
 local function syncSnake(state)
  local s=snake(state)local entry=A.entry(state,id)entry.va_copy_info=packet(s)entry.va_copy_info.ack=nil
 end
 local function addExp(state,amount)
  local u=state.responses['user.getUser'].ret local cap=math.min(70,assert(tonumber(u.max_level)))local level=num(u.level)local exp=num(u.exp)+amount
  local row=DB_Level_up_exp.getDataById(2)
  while level<cap do local need=assert(tonumber(row['lv_'..(level+1)]),'缺少升级经验原表')if exp<need then break end exp=exp-need level=level+1 end
  if level>=cap then level=cap exp=0 end
  u.level=tostring(level)u.exp=tostring(exp)u.exp_num=tostring(exp)
 end
 local oldEntry=T.handlers['acopy.enterACopy']local oldBattle=T.handlers['acopy.atkACopy']
 local function wrapped(fn)return function(args)local ok,result=pcall(fn,args)if not ok then return {err='local_snake_rejected',notice=tostring(result):match(':%d+: (.*)')or tostring(result)}end return {err='ok',ret=result}end end
 T.handlers['acopy.getSnakeInfo']=wrapped(function()return packet(snake(T.state))end)
 T.handlers['acopy.enterACopy']=function(args)
  if tonumber(E.arg(args,1))~=id then return oldEntry(args)end
  local ok,result=pcall(function()
   assert(tonumber(E.arg(args,2))==1,'巨蛇难度参数不匹配')local state=E.copy(T.state)A.prepare(state)syncSnake(state)
   local u=state.responses['user.getUser'].ret assert(num(u.level)>=assert(tonumber(cfg.limit_lv)),'等级不足')
   E.commit(T,state)return E.copy(A.entry(state,id))
  end)
  if not ok then return {err='local_snake_rejected',notice=tostring(result):match(':%d+: (.*)')or tostring(result)}end
  return {err='ok',ret=result}
 end
 local battle=wrapped(function(args)
  assert(tonumber(E.arg(args,2))==1 and tonumber(E.arg(args,3))==tonumber(DB_Stronghold.getDataById(tonumber(cfg.fort_ids)).army_ids_simple),'巨蛇难度或部队参数不匹配')
  local state=E.copy(T.state)A.prepare(state)local entry=A.entry(state,id)local u=state.responses['user.getUser'].ret
  assert(num(u.level)>=assert(tonumber(cfg.limit_lv)),'等级不足')local energy=assert(tonumber(cfg.attack_energy))assert(num(u.execution)>=energy,'体力不足')
  local remaining=num(cfg.times_num)+num(entry.buy_atknum)-num(entry.atk_num)local changes={}
  local usesItem=remaining<=0
  if usesItem then X.apply(state,{{7,60901,1}},1,changes,true)end
  local s=snake(state)local fort=assert(tonumber(cfg.fort_ids))
  local packed,won,record=dependencies.fight(fort,num(s.hp))
  -- Engine emits capped HP loss, the same quantity native BattleTeamInfo:getHpLost displays.
  local damage=assert(tonumber(record.team2.totalHpCost),'战报缺少实际伤害')assert(damage>=0 and damage<=num(s.hp),'战报伤害与巨蛇血量不符')
  require('script/battle/data/BattleDataUtil')
  local okBelly,belly=pcall(BattleDataUtil.caculateDamgeGetTotalBelly,id,damage)
  if not okBelly or type(belly)~='number' then
   local dpsT,bellyT=list(cfg.dps),list(cfg.belly)
   belly=0
   for i,th in ipairs(dpsT)do if damage>=th and bellyT[i] then belly=bellyT[i] end end
   local unit=num(cfg.belly_attack)
   if belly==0 and unit>0 and damage>0 then belly=math.floor(damage/unit) end
  end
  local exp=0
  if num(u.level)<math.min(70,num(u.max_level))then
   local base=DB_Stronghold.getDataById(fort)
   local okRate,rate=pcall(OutputMultiplyUtil.getDailyCopyRateNum,id)
   local okTree,tree=pcall(GTreeData.getAllActiveTreeSPE,2)
   local okRatio,ratio=pcall(UserModel.getExpRatio)
   exp=math.floor(assert(tonumber(base.exp_simple))*num(u.level)*((okRate and tonumber(rate)) or 10000)/10000*(1+((okTree and tonumber(tree)) or 0))*((okRatio and tonumber(ratio)) or 1))
  end
  X.apply(state,{{4,0,energy}},1,changes,true)
  X.apply(state,{{1,0,belly}},1,changes)
  if usesItem then entry.use_item_num=tostring(num(entry.use_item_num)+1)else entry.atk_num=tostring(num(entry.atk_num)+1)end
  addExp(state,exp)
  if damage>=num(s.hp)then
   s.kills=num(s.kills)+1 local level=1 local cumulative=0
   for index=1,#growth-1 do cumulative=cumulative+growth[index]if s.kills>=cumulative then level=index+1 else break end end
   s.level=math.min(level,assert(tonumber(cfg.levellimit)))local rawHp=MainCopyModel.getSnakeBaseHp()for i=1,s.level do rawHp=rawHp+hpup[i]end s.hp=hp(rawHp)
  end
  syncSnake(state)X.receipt(state,'acopy.atkACopy',id,1)
  state.nativeSnakeLast={damage=damage,belly=belly,exp=exp,hpBefore=tonumber(record.team2.arrHero[1].maxHp),time=os.time(),won=won}
  E.commit(T,state,changes)
  return {fightRet=packed,appraisal=record.appraisal,totalDamage=tostring(damage),reward={exp=tostring(exp),silver=tostring(belly),soul='0',item={},hero={}},extra_reward={}}
 end)
 T.handlers['acopy.atkACopy']=function(args)if tonumber(E.arg(args,1))~=id then return oldBattle(args)end return battle(args)end
end
return M
