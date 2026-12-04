-- Canonical clocks live with the saved user; the native UI reads the same clocks.
local M={}
local fields={{'execution','execution_time',360},{'stamina','stamina_time',1800}}
function M.advance(value,stamp,cap,interval,now)
 if not stamp or stamp<=0 then return value,now end
 -- Do not turn a backwards clock jump into additional recovery time.
 if value>=cap or cap<=0 or now<=stamp then return value,stamp end
 local ticks=math.min(math.floor((now-stamp)/interval),math.floor(cap-value))
 if ticks<1 then return value,stamp end
 local nextValue=value+ticks
 return nextValue,nextValue>=cap and now or stamp+ticks*interval
end
function M.install(T)
 local User=assert(UserModel)
 local function user()
  local reply=T.responses and T.responses['user.getUser']
  return reply and reply.ret
 end
 local function cap(u,i)
  if i==2 then return tonumber(u.stamina_max_num)or 0 end
  local ok,v=pcall(User.getMaxEnergyNumber)
  return ok and tonumber(v) or 150 -- native UserModel base; optional modifiers may not be initialized at login
 end
 local caps={}
 local last,refreshing={},false
 local save=T.save
 T.save=function(...)
  local u=user()
  if u then
   local now=os.time()
   for i,spec in ipairs(fields)do
    local value=tonumber(u[spec[1]])
    local limit=caps[i] or cap(u,i)
    if value and last[i] and last[i]>=limit and value<limit then u[spec[2]]=tostring(now)end
    last[i]=value
   end
  end
  return save(...)
 end
 local nativeTimer=User.updateInfoData
 local onStamina
 for i=1,40 do
  local name=debug.getupvalue(nativeTimer,i)
  if not name then break end
  if name=='fnStaminaNumberChange'then onStamina=i;break end
 end
 local function sync(u,ui)
  local okLive,live=pcall(User.getUserInfo)
  if not okLive or type(live)~='table'or live.execution==nil then return end
  local before=tonumber(live.stamina)
  for _,spec in ipairs(fields)do
   local value,stamp=tonumber(u[spec[1]]),tonumber(u[spec[2]])
   if value then live[spec[1]]=value end
   if stamp then live[spec[2]]=stamp end
  end
  if ui and T.homeReady then
   if before~=tonumber(live.stamina)and onStamina then
    local _,callback=debug.getupvalue(nativeTimer,onStamina)
    if callback then callback()end
   end
   if updateInfoBar then updateInfoBar()end
  end
 end
 local function refresh(forceSync)
  local u=user()
  if not u or refreshing then return end
  local now=os.time()
  local changed=false
  for i,spec in ipairs(fields)do
   local value=tonumber(u[spec[1]])
   if value then
    local stamp=tonumber(u[spec[2]])
    caps[i]=cap(u,i)
    local nextValue,nextStamp=M.advance(value,stamp,caps[i],spec[3],now)
    if nextValue~=value or nextStamp~=stamp then
     u[spec[1]],u[spec[2]]=tostring(nextValue),tostring(nextStamp)
     changed=true
    end
    last[i]=nextValue
   end
  end
  if changed then save()end
  if changed or forceSync then
   refreshing=true
   local ok,err=pcall(sync,u,changed);refreshing=false
   if not ok then error(err,0)end
  end
 end
 User.updateInfoData=function()refresh()end
 -- The panel's original countdown uses these constants.
 g_energyTime,g_stainTime=360,1800
 local original=T.handlers['user.getUser']
 T.handlers['user.getUser']=function(...)
  refresh()
  if original then return original(...)end
  return T.responses['user.getUser']
 end
 for _,name in ipairs({'ncopy.doBattle','ncopy.reFight','ncopy.sweep','ecopy.doBattle','ecopy.reFight',
  'awakecopy.doBattle','awakecopy.sweep','acopy.reFight','acopy.atkACopy','acopy.atkGoldTree','acopy.atkGoldTreeByGold',
  'acopy.atkExpTreasure','explore.getExploreInfo','explore.explores','explore.doEvent','fragseize.seize',
  'fragseize.rapidSeize','supply.supplyExecution','item.useItem','item.useItems'})do
  local previous=rawget(T.handlers,name)
  if previous then
   T.handlers[name]=function(...)
    refresh(name=='explore.explores') -- original explorer reads UserModel instead of the save
    local reply,after=previous(...)
    if name=='explore.explores'and reply and type(reply.ret)=='table'then
     local stamp=tonumber(user().stamina_time)
     for _,hit in ipairs(reply.ret)do if hit.stamina_time and stamp then hit.stamina_time=stamp end end
     return reply,function()if after then after()end;sync(user(),false)end
    end
    return reply,after
   end
  end
 end
 refresh()
end
return M
