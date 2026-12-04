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
function M.install(T)
 local A=assert(ActivityConfigUtil)
 local data,open=A.getDataByKey,A.isActivityOpen
 local function refresh(key,...)
  local row=data(key,...)
  local kind=types[key]
  if kind and type(row)=='table'then row.start_time,row.end_time=M.window(kind,os.time())end
  return row
 end
 A.getDataByKey=refresh
 A.isActivityOpen=function(key,...)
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
