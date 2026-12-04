-- All amounts here are local game items. No platform payment is sent.
local M={}
local CFG={voucherTid=68947,priceScale=1,dailySignGrant=30,
 dailyBoxGrants={15,25,40,70},weekBoxGrants={50,70,80,100}}
local E=require('original/economy')
local X=require('original/exchanges')
local R=require('original/recharge')
local TID=CFG.voucherTid
local sea={}
for _,r in ipairs(require('original/sea_shop_data'))do sea[tonumber(r.id)]=r end
local function num(v)return tonumber(v)or 0 end
local function day()return os.date('!%Y-%m-%d',os.time()+28800)end
local function money(v)
 local n=assert(tonumber(v),'原表价格缺失，未扣航海币')
 assert(n>0,'原表价格无效，未扣航海币')
 return n
end
local function cost(yuan,count)return math.ceil(money(yuan)*(count or 1)*CFG.priceScale)end
local function row(db,id)
 require('db/DB_'..db)
 local r=assert(_G['DB_'..db].getDataById(id),'商品配置不存在')
 assert(tonumber(r.id or r[1])==id,'商品配置不存在')
 return r
end
local function balance(s)
 local total=0
 for _,v in pairs(s.responses['bag.bagInfo'].ret.props or {})do
  if type(v)=='table'and tonumber(v.item_template_id)==TID then total=total+num(v.item_num)end
 end
 return total
end
local function check(s,n)
 local b=balance(s)
 assert(b>=n,string.format('航海币不足（需要 %d，当前 %d）',n,b))
end
function M.grant(s,n,changes)
 if n and n>0 then X.apply(s,{{7,TID,n}},1,changes)end
end
function M.dailyBox(s,i,changes)
 M.grant(s,CFG.dailyBoxGrants[i],changes)
end
function M.weekBox(s,id,changes)
 local n=CFG.weekBoxGrants[id]
 if not n then return end
 local period=assert(s.localWeekActivePeriod)
 local g=s.localWeekVoucherGranted
 if not g or g.period~=period then g={period=period,boxes={}};s.localWeekVoucherGranted=g end
 local key=tostring(id)
 if g.boxes[key]then return end
 M.grant(s,n,changes);g.boxes[key]=true
end
local function paidProgress(T,s,order,changes)
 check(s,order.voucherCost)
 X.apply(s,{{7,TID,order.voucherCost}},1,changes,true)
 local u=s.responses['user.getUser'].ret
 local info=X.read(s,'user.getChargeInfo',{})
 local exp=assert(tonumber(order.amount))
 info.charge_gold=tostring(num(info.charge_gold)+exp)
 if order.id and order.kind=='gold'then
  info.charge_info=info.charge_info or {}
  info.charge_info[tostring(order.id)]=tostring(os.time())
 end
 require('db/DB_Vip')
 local vip=0
 for k,v in pairs(DB_Vip.Vip)do
  local level=tonumber(v.id or v[1])or tonumber(tostring(k):match('id_(%d+)'))
  if level and num(DB_Vip.getDataById(level).rechargeValue)<=num(info.charge_gold)then vip=math.max(vip,level)end
 end
 u.vip=tostring(vip)
 s.localRecharge=s.localRecharge or {orders={},sequence=0,actualPrice=0}
 local ledger=s.localRecharge
 ledger.orders=ledger.orders or {};ledger.sequence=num(ledger.sequence)+1
 order.orderId='local-'..ledger.sequence;order.time=os.time()
 order.price=0;order.actualPrice=0;order.currency='voucher'
 ledger.orders[#ledger.orders+1]=E.copy(order)
 if #ledger.orders>100 then table.remove(ledger.orders,1)end
 if T.trackLimitedGiftRecharge then
  T.trackLimitedGiftRecharge(s,{kind='gold',price=0,amount=exp})
 end
end
local function sync(T,amount)
 local saved=T.responses['user.getUser'].ret
 if UserModel and UserModel.getUserInfo()then
  UserModel.changeUserInfo({gold_num=saved.gold_num,vip=saved.vip})
  X.sync(T,true)
 end
 if IAPData and IAPData.setChargeInfo then IAPData.setChargeInfo(E.copy(T.responses['user.getChargeInfo'].ret))end
 if GlobalNotify then GlobalNotify.postNotify('IAPCHARGEFINISH',amount)end
 if T.refreshLimitedGiftRecharge then T.refreshLimitedGiftRecharge()end
end
local function message(err)return tostring(err):match(':%d+: (.*)')or tostring(err)end
local function fail(err)return {err='local_voucher_rejected',notice=message(err)}end
local function show(text)if ShowNotice then ShowNotice.showShellInfo(text)end end
local function confirm(T,n,desc,fn)
 local ok,err=pcall(check,T.state,n)
 if not ok then show(message(err));return false end
 local fired=false
 LayerManager.addLayout(UIHelper.createCommonDlgNew({
  strText=string.format('消耗 %d 航海币%s？',n,desc),sOkTitle='确认',
  fnConfirmEvent=function(_,event)
   if event~=TOUCH_EVENT_ENDED or fired then return end
   fired=true;LayerManager.removeLayout()
   local done,why=pcall(fn)
   if not done then show(message(why))end
  end}))
 return true
end
local function withCommit(T,match,mutate,fn,...)
 -- A purchase and its voucher debit share the original transaction draft.
 -- Some original handlers also run an unrelated calendar migration first.
 local commit=E.commit
 local committed,stamp
 E.commit=function(owner,s,changes)
  if owner==T and not committed then
   stamp=match(s)
   if stamp then
    changes=changes or {}
    mutate(s,changes,stamp)
    commit(owner,s,changes);committed=true
    return
   end
  end
  return commit(owner,s,changes)
 end
 local ok,a,b=pcall(fn,...)
 E.commit=commit
 return ok,a,b,committed,stamp
end
local function seq(s)return num(s.localExchanges and s.localExchanges.sequence)end
local function receipt(s,operation,after)
 local h=s.localExchanges
 local e=h and h.orders and h.orders[#h.orders]
 return e and e.operation==operation and num(e.sequence)>after and e or nil
end
local function planTerms(plan,kind,id)
 if kind==1 then
  local r=row('Activity_plan_token',plan)
  assert(num(r.token_buy_id)==id,'活动档位不匹配')
  return money(r.buy_price)
 elseif kind==2 then
  return money(row('Activity_plan_buy_gift',id).week_card_price)
 elseif kind==3 then
  local r=row('Activity_plan_gift',id)
  assert(num(r.activity_id)==plan,'活动档位不匹配')
  return money(r.gift_price)
 end
 error('活动档位不匹配')
end
local function offer(rpc,a)
 local id=assert(tonumber(E.arg(a,1)),'缺少商品编号')
 if rpc=='seaemperor.buyGift'then
  local r=assert(sea[id],'礼包不存在')
  return money(r.gift_value),E.int(E.arg(a,2,1),1,100),id
 elseif rpc=='sailinggift.offlinePass'then
  local r=assert(ActivityConfigUtil.getDataByKey('sailingGift').data[1])
  assert(num(r.bounty_id)==id,'航海赠礼档位不匹配')
  return money(r.bounty_price),1,id
 elseif rpc=='relicexplore.offlineGift'then
  return money(row('Relic_exploration_gift',id).gift_cost),1,id
 elseif rpc=='planactivity.offlinePurchase'then
  return planTerms(id,tonumber(E.arg(a,2)),assert(tonumber(E.arg(a,3)))),1,id
 end
 local code=id
 local group=math.floor(code/10)
 assert((group==1 or group==2)and code%10>=1 and code%10<=5,'补给类型不正确')
 local key=(group==1 and 'monthSupply'or'weekSupply')..code%10
 assert(ActivityConfigUtil.isActivityOpen(key),'此补给活动已结束')
 local gift=assert(tonumber(E.arg(a,2)),'缺少补给商品')
 for _,r in pairs(ActivityConfigUtil.getDataByKey(key).data)do
  if num(r.id)==gift then return money(r.true_price),1,gift end
 end
 error('补给商品不存在')
end
local function paidHandler(T,rpc)
 local prior=assert(rawget(T.handlers,rpc),'缺少原购买接口 '..rpc)
 T.handlers[rpc]=function(args,...)
  local ok,yuan,count,id=pcall(offer,rpc,args)
  if not ok then return fail(yuan)end
  local n=cost(yuan,count)
  local exists,reason=pcall(check,T.state,n)
  if not exists then return fail(reason)end
  local start=seq(T.state)
  local order={kind='gift',operation=rpc,id=id,amount=math.floor(yuan*count*10+.5),voucherCost=n}
  local ran,ret,after,paid=withCommit(T,function(s)return receipt(s,rpc,start)end,function(s,c,entry)
   order.id=entry.id
   paidProgress(T,s,order,c)
   entry.actualPrice=0;entry.voucherCost=n;entry.vipExperience=order.amount
  end,prior,args,...)
  if not ran then return fail(ret)end
  if not paid then
   if type(ret)=='table'and ret.err~='ok'then return ret,after end
   return fail('原交易未结算，未扣航海币')
  end
  if type(ret.ret)=='table'then ret.ret.voucherCost=n end
  return ret,function()
   if after then after()end
   sync(T,order.amount)
  end
 end
end
local function legacyHandler(T,rpc,kind)
 T.handlers[rpc]=function(args)
  local ok,reply,amount=pcall(function()
   local id=E.int(E.arg(args,1),1,99999999)
   local r,yuan,reward,key
   local s=E.copy(T.state)
   if kind=='limited'then
    r=row('Timelimit_gift_level',id)
    assert(num(s.responses['user.getUser'].ret.level)>=num(r.need_level),'等级未达到礼包要求')
    local saved=X.read(s,'timelimitgift.getInfo',{})
    local expiry=num(saved.end_time or saved.expire_time)
    assert(expiry>os.time(),'礼包当前未开放')
    yuan,reward,key=money(r.rmb),r.reward,'limited:'..id
   elseif kind=='week'then
    require('db/DB_Activity_plan_buy_gift')
    for _,v in pairs(DB_Activity_plan_buy_gift.Activity_plan_buy_gift)do
     if type(v)=='table'and (num(v[1])==id or num(v[2])==id)then
      return T.__voucherPlanPurchase(1001,num(v[1]),2)
     end
    end
    error('没有这张本期计划活动周卡')
   else
    r=row('Activity_plan_gift',id)
    return T.__voucherPlanPurchase(r.activity_id,id)
   end
   s.localVoucherLegacy=s.localVoucherLegacy or {}
   assert(not s.localVoucherLegacy[key],'该商品已购买')
   local n=cost(yuan)
   local order={kind='gift',operation=rpc,id=id,amount=yuan*10,voucherCost=n}
   local c={}
   paidProgress(T,s,order,c);X.apply(s,reward,1,c)
   s.localVoucherLegacy[key]=true
   X.receipt(s,rpc,id,1);s.localExchanges.orders[#s.localExchanges.orders].voucherCost=n
   E.commit(T,s,c)
   return 'ok',order.amount
  end)
  if not ok then return fail(reply)end
  if type(reply)=='table'then return reply,amount end
  return {err='ok',ret=reply},function()sync(T,amount)end
 end
end
local function bindSign(T)
 local rpc='sign.gainNormalSignReward'
 local prior=assert(rawget(T.handlers,rpc))
 local function rewarded(state,id)
  local resp=state.responses['sign.getNormalInfo']
  local detail=resp and resp.ret.va_normalsign
  for _,value in pairs(detail and detail.rewarded or {})do
   if tonumber(value)==id then return true end
  end
  return false
 end
 T.handlers[rpc]=function(args,...)
  local id=tonumber(E.arg(args,1))
  local now=day()
  if not id or rewarded(T.state,id)or T.state.localSignVoucherDate==now then return prior(args,...)end
  local ran,resp,after,granted=withCommit(T,function(s)
   return rewarded(s,id)and not rewarded(T.state,id)and s.localSignVoucherDate~=now
  end,function(s,c)M.grant(s,CFG.dailySignGrant,c);s.localSignVoucherDate=now end,prior,args,...)
  if not ran then return fail(resp)end
  if not granted then return resp,after end
  return resp,function()if after then after()end;show('签到额外获得 '..CFG.dailySignGrant..' 航海币')end
 end
end
function M.rewardSlot(level,uid,current)
 local rows=DB_Sign_charge
 if not rows then require('db/DB_Sign_charge');rows=DB_Sign_charge end
 local valid,total={},0
 for _,raw in pairs(rows.Sign_charge)do
  local id=type(raw)=='table'and tonumber(raw[1])
  if id then
   local r=rows.getDataById(id)
   if level>=num(r.lv_min)and level<=num(r.lv_max)and num(r.charge)==60 and num(r.weight)>0 then
    if id==tonumber(current)then return tostring(id)end
    valid[#valid+1]={id,num(r.weight)};total=total+num(r.weight)
   end
  end
 end
 if total==0 then return nil end
 table.sort(valid,function(a,b)return a[1]<b[1]end)
 local cursor=(num(day():gsub('-',''))*1019+num(uid)*7919)%total
 for _,v in ipairs(valid)do
  if cursor<v[2]then return tostring(v[1])end
  cursor=cursor-v[2]
 end
end
local function bindRecharge(T)
 local oldQuote=R.quote
 R.quote=function(kind,id)
  assert(kind=='gold','航海币通过每日签到与每日／周常活跃宝箱免费获取')
  local q=oldQuote(kind,id)
  local product=row('Pay_list',tonumber(id))
  q.voucherCost=cost(product.consume_money or q.amount/10);q.currency='voucher'
  return q
 end
 local function finish(order)
  local worked,err=pcall(sync,T,order.amount)
  if not worked and ORIGINAL_LOG then ORIGINAL_LOG('航海币到账界面同步：'..tostring(err))end
  return order
 end
 local function applyGold(q,afterDebit)
  local s=E.copy(T.state)
  local changes={}
  paidProgress(T,s,q,changes)
  local u=s.responses['user.getUser'].ret
  u.gold_num=tostring(num(u.gold_num)+q.total)
  if afterDebit then afterDebit(s,u)end
  E.commit(T,s,changes)
  return finish(q)
 end
 R.purchase=function(kind,id)
  local q=R.quote(kind,id)
  q.operation='user.addGoldByVoucher'
  return applyGold(q)
 end
 R.confirm=function(kind,product)
  if kind=='voucher'then
   show('航海币通过每日签到与每日／周常活跃宝箱免费获取')
   return false
  end
  if not product or product.bVipCard or product.is_elf or product.is_item then
   show('该礼包未配置离线航海币商品');return false
  end
  local quoted,q=pcall(R.quote,kind,product.id)
  if not quoted then show(message(q));return false end
  return confirm(T,q.voucherCost,string.format('兑换 %d 金币',q.total),function()
   local order=R.purchase('gold',product.id)
   show(string.format('%d 金币已到账',order.total))
  end)
 end
 require('script/module/wonderfulActivity/everydaybox/EverydayboxConst')
 require('script/module/wonderfulActivity/everydaybox/EverydayboxCtrl')
 local byGold,products={},{}
 for i,ids in ipairs(EverydayboxConst._tChargeInfo)do
  local r=row('Pay_list',ids[1])
  byGold[num(r.consume_grade)]=i
  products[i]=r
 end
 local function buyBox(index)
  local product=assert(products[index],'每日宝箱充值档位不存在')
  local cfg=row('Everyday_box',1)
  local u=T.responses['user.getUser'].ret
  local level=num(u.level)
  local tier=({'a','b','c'})[index]
  assert(level>=math.max(num(cfg.open_level),num(cfg[tier..'_level'])),'等级未达到宝箱要求')
  local info=T.handlers['everydaybox.getInfo']().ret[tostring(index)]or {}
  assert(num(info.num)==0,'该档每日宝箱已领取')
  assert(num(info.canGet)==0,'该档宝箱已经可领取')
  if index==3 then assert(info.id,'缺少当前等级的宝箱奖励')end
  local amount=num(product.consume_grade)
  local q={kind='gold',id=product.id,amount=amount,total=amount+num(product.gold_num),
   voucherCost=cost(product.consume_money),operation='everydaybox.purchase',everydayTier=index}
  return applyGold(q,function(s,user)
   if index==3 then
    local saved=X.read(s,'everydaybox.getInfo',{})
    saved['3']=saved['3']or {}
    saved['3'].id=info.id
   end
   X.receipt(s,q.operation,index,1)
   s.localExchanges.orders[#s.localExchanges.orders].voucherCost=q.voucherCost
  end)
 end
 T.handlers['everydaybox.purchase']=function(args)
  local ok,order=pcall(buyBox,tonumber(E.arg(args,1)))
  if not ok then return fail(order)end
  return {err='ok',ret={gold=order.total,voucherCost=order.voucherCost,boxId=order.everydayTier}}
 end
 -- Native controller supplies credited gold (10/30/60). Its product ID is
 -- the generic "00", so routing on that ID alone would capture other IAPs.
 local function payDailyBox(gold)
  local i=byGold[tonumber(gold)]
  local r=i and products[i]
  if not r then show('每日宝箱充值档位不存在');return false end
  return confirm(T,cost(r.consume_money),'购买该档每日宝箱',function()
   local order=buyBox(i)
   if EverydayboxCtrl.resetAllInfo then EverydayboxCtrl.resetAllInfo()end
   show(string.format('%d 金币已到账，宝箱可领取',order.total))
  end)
 end
 EverydayboxCtrl.pay=payDailyBox
 local getInfo=assert(rawget(T.handlers,'everydaybox.getInfo'))
 T.handlers['everydaybox.getInfo']=function(...)
  -- The original activities unload their controller when leaving the page.
  if EverydayboxCtrl then EverydayboxCtrl.pay=payDailyBox end
  return getInfo(...)
 end
end
local function installViews(T)
 local originalRewards=require('original/local_rewards2')
 local patchSea=originalRewards.patchUI
 local priorPay,payWrapper
 local function seaUI()
  priorPay=Platform.pay
  payWrapper=function(amount,id,...)
   local row=sea[tonumber(id)]
   if not row then return priorPay(amount,id,...)end
   return confirm(T,cost(row.gift_value),'购买该海皇礼包',function()
    local gift=tonumber(id)
    Network.rpc(function(_,reply,ok)
     if ok then
      SeaEmperorModel.setBaseInfo(E.copy(T.responses['seaemperor.getInfo'].ret))
      GlobalNotify.postNotify(SeaEmperorConst.MSG.BUY_GIFT,gift)
     end
    end,'seaemperor.buyGift','seaemperor.buyGift',Network.argsHandlerOfTable({gift,1}),true)
   end)
  end
  Platform.pay=payWrapper
  if SeaEmperorModel and SeaEmperorModel.getGiftInfo then
   local old=SeaEmperorModel.getGiftInfo
   SeaEmperorModel.getGiftInfo=function(tab)
    local rows=old(tab)
    for _,r in pairs(rows)do
     local original=sea[tonumber(r.id)]
     if original then r.gift_value=cost(original.gift_value)end
    end
    return rows
   end
   T.dailyUiIdentity=SeaEmperorModel.getGiftInfo
  end
 end
 seaUI()
 originalRewards.patchUI=function(...)
  if Platform.pay==payWrapper then Platform.pay=priorPay end
  local result=patchSea(...)
  seaUI()
  return result
 end
 local supplies=require('original/supplies')
 local buy=supplies.buyAndShow
 supplies.buyAndShow=function(typ,index,id)
  local cfg=ActivityConfigUtil.getDataByKey(typ..index)
  for _,row in pairs(cfg and cfg.data or {})do
   if num(row.id)==id then
    return confirm(T,cost(row.true_price),'购买该补给礼包',function()buy(typ,index,id)end)
   end
  end
  show('补给商品不存在')
 end
 local function sailingPrice()return cost(ActivityConfigUtil.getDataByKey('sailingGift').data[1].bounty_price)end
 if SailingGiftCtrl and SailingGiftCtrl.buyPassRMB then
  local buyPass=SailingGiftCtrl.buyPassRMB
  SailingGiftCtrl.buyPassRMB=function()
   return confirm(T,sailingPrice(),'解锁航海赠礼通行证',buyPass)
  end
 end
 if SailingGiftBuyView and SailingGiftBuyView.addBtnEvent then
  local prior=SailingGiftBuyView.addBtnEvent
  SailingGiftBuyView.addBtnEvent=function(self,...)
   prior(self,...)
   UIHelper.titleShadow(self._mainLayer.BTN_BUY,sailingPrice()..' 航海币')
  end
 end
 if SailingGiftView and SailingGiftView.loadCouponUI then
  local prior=SailingGiftView.loadCouponUI
  SailingGiftView.loadCouponUI=function(self,...)
   prior(self,...)
   self._mainLayer.img_price_bg.tfd_desc:setText(sailingPrice()..' 航海币')
  end
 end
 if RelicExplorationChargeCtrl and RelicExplorationChargeCtrl.onCharge then
  local buyRelic=RelicExplorationChargeCtrl.onCharge
  RelicExplorationChargeCtrl.onCharge=function(data)
   return confirm(T,cost(row('Relic_exploration_gift',tonumber(data.db.id)).gift_cost),'购买该探宝礼包',function()buyRelic(data)end)
  end
 end
 if RelicExplorationChargeView and RelicExplorationChargeView.cellAtIndex then
  local prior=RelicExplorationChargeView.cellAtIndex
  RelicExplorationChargeView.cellAtIndex=function(self,lsv,idx)
   prior(self,lsv,idx)
   local button=lsv:getItem(idx).item.BTN_BUY
   -- The exact cost is shown on the confirmation, not inferred from list position.
   UIHelper.titleShadow(button,'航海币购买')
  end
 end
 if PlanActivityDBUtil then PlanActivityDBUtil._offlinePlanPrice302=true end
 if PlanActivityBattlePassBuyView then PlanActivityBattlePassBuyView._offlinePlanPrice302=true end
 local prior=T.handlers['planactivity.getInfo']
 T.handlers['planactivity.getInfo']=function(args,...)
  local r,after=prior(args,...)
  local plan=tonumber(E.arg(args,1))
  if type(r)=='table'and r.err=='ok'and type(r.ret)=='table'and r.ret.bounty_info and plan then
   local function wrap(ctrl,key,kind,getId)
    if not ctrl or type(ctrl[key])~='function'then return end
    local buy=ctrl[key]
    ctrl[key]=function(v)
     local n=cost(planTerms(plan,kind,tonumber(getId(v))))
     return confirm(T,n,'购买这项计划活动商品',function()buy(v)end)
    end
   end
   wrap(PlanActivityBattlePassCtrl,'buyPassRMB',1,function(v)return v.token_buy_id end)
   wrap(PlanActivityWeekCardCtrl,'buyCard',2,function(v)return v.id end)
   wrap(PlanActivityGiftCtrl,'buyGift',3,function(v)return v.db.id end)
  end
  return r,after
 end
end
local function grantNotice(T,rpc)
 local prior=assert(rawget(T.handlers,rpc))
 T.handlers[rpc]=function(...)
  local before=balance(T.state)
  local reply,after=prior(...)
  local received=reply and reply.err=='ok' and balance(T.state)-before or 0
  if received<=0 then return reply,after end
  return reply,function()
   if after then after()end
   show('活跃宝箱获得 '..received..' 航海币')
  end
 end
end
function M.install(T)
 T.__voucher=M
 for _,rpc in ipairs({'active.getPrize','active.getAllReward','weekactive.getScoreReward'})do grantNotice(T,rpc)end
 for _,rpc in ipairs({'seaemperor.buyGift','sailinggift.offlinePass','relicexplore.offlineGift','planactivity.offlinePurchase','weekmonthsupply.buyItem'})do
  paidHandler(T,rpc)
 end
 T.__voucherPlanPurchase=function(plan,id,kind)
  return T.handlers['planactivity.offlinePurchase'](Network.argsHandlerOfTable({plan,kind or 3,id}))
 end
 for _,name in ipairs({'timelimitgift.buyGift','timelimitgift.fetchGift','pay.buyGoods','charge.buyGoods'})do legacyHandler(T,name,'limited')end
 for _,name in ipairs({'activityplan.buyGift','activityplan.fetchGift'})do legacyHandler(T,name,'plan')end
 legacyHandler(T,'weekcard.buy','week')
 bindSign(T);bindRecharge(T);installViews(T)
end
return M
