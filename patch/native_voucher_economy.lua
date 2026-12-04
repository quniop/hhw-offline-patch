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
  info.real_charge=tostring(num(info.real_charge)+exp)
  local dayKey=tostring(math.floor((os.time()+28800)/86400))
  s.nativeOpeningPaidGold=s.nativeOpeningPaidGold or {}
  local previous=s.nativeOpeningPaidGold[dayKey]
  if previous==nil then
   previous=0
   for _,q in ipairs((s.localRecharge or {}).orders or {})do
    if q.kind=='gold'and q.currency=='voucher'and num(q.voucherCost)>0 and
        tostring(math.floor((num(q.time)+28800)/86400))==dayKey then
     previous=previous+num(q.amount)
    end
   end
  end
  s.nativeOpeningPaidGold[dayKey]=num(previous)+exp
  if not s.nativeOpeningGoldOrders then
   s.nativeOpeningGoldOrders={}
   for _,old in ipairs((s.localRecharge or {}).orders or {})do
    if old.kind=='gold'and old.currency=='voucher'and num(old.voucherCost)>0 then
     s.nativeOpeningGoldOrders[#s.nativeOpeningGoldOrders+1]={kind='gold',currency='voucher',voucherCost=old.voucherCost,amount=old.amount,time=old.time}
    end
   end
  end
  local orders=s.nativeOpeningGoldOrders
  local oldest=os.time()-28*86400
  while #orders>0 and num(orders[1].time)<oldest do table.remove(orders,1)end
  orders[#orders+1]={kind='gold',currency='voucher',voucherCost=order.voucherCost,amount=exp,time=os.time()}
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
function M.purchaseOpeningGift(T,s,id,price,changes)
 local order={kind='gift',id=id,amount=price,voucherCost=cost(price/10),operation='upgradewelfare.offlineBuyGift'}
 -- Buying a gift is separate from a gold pack and does not advance first charge.
 paidProgress(T,s,order,changes)
end
M.syncOpeningGift=sync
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
  local delegate=Platform.pay
  priorPay=delegate
  payWrapper=function(amount,id,...)
   local row=sea[tonumber(id)]
   if not row then return delegate(amount,id,...)end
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
   local gift=self._datas and self._datas[idx+1]
   local price=gift and gift.db and tonumber(gift.db.gift_cost)
   UIHelper.titleShadow(button,price and price>0 and (cost(price)..'航海币')or '航海币购买')
  end
 end
 local function hookModule(modName,patchFn)
  local prev=package.preload[modName]
  if prev then
   package.preload[modName]=function(...)
    local res=prev(...)
    pcall(patchFn)
    return res
   end
  end
  if package.loaded[modName]then pcall(patchFn)end
 end
 local function patchWeekMonthSupplyView()
  if not WeekMonthSupplyView or WeekMonthSupplyView._voucherPriceUI then return end
  WeekMonthSupplyView._voucherPriceUI=true
  local oldTab=WeekMonthSupplyView.cellAtTabIndex
  WeekMonthSupplyView.cellAtTabIndex=function(self,lsv,idx)
   oldTab(self,lsv,idx)
   local index=idx+1
   local list=self.configDB and self.configDB.data
   if list and index<=table.count(list)then
    local db=list[index]
    local p=db and tonumber(db.true_price)
    if p and p>0 then UIHelper.titleShadow(lsv:getItem(idx).item.BTN_TAB1,cost(p)..'币')end
   end
  end
  local oldRefresh=WeekMonthSupplyView.refreshUI
  WeekMonthSupplyView.refreshUI=function(self,...)
   oldRefresh(self,...)
   local list=self.configDB and self.configDB.data
   if list and self.tabIndex and self.phaseNum and self.tabIndex<=self.phaseNum then
    local db=list[self.tabIndex]
    local p=db and tonumber(db.true_price)
    if p and p>0 then
     UIHelper.titleShadow(self._mainLayer.BTN_BUY,cost(p)..'航海币')
     local orig=tonumber(db.normal_price)or p
     self._mainLayer.TFD_NUM:setText('原价'..tostring(orig)..'元')
    end
   end
  end
 end
 local function patchIAPView()
  if not IAPView or IAPView._voucherPriceUI then return end
  IAPView._voucherPriceUI=true
  local oldInitIAP=IAPView.initIAP
  IAPView.initIAP=function(self,...)
   oldInitIAP(self,...)
   local chargeLSV=self._mainLayer and self._mainLayer.LSV_RECHARGE
   if not chargeLSV then return end
   local monthCell=chargeLSV:getItem(0)
   if monthCell then
    for _,key in ipairs({'LAY_MONTH_CARD_30','LAY_MONTH_CARD_90','LAY_MONTH_CARD_BAG'})do
     local item=monthCell[key]
     local btn=item and item.BTN_RECHARGE
     local v=btn and btn.tData
     if v then
      if v.bVipCard then
       local p=tonumber(v.consume_money)or num(row('Vip_card',1).rmb)
       UIHelper.titleShadow(btn,cost(p)..'航海币')
      elseif num(v.is_elf)>0 then
       UIHelper.titleShadow(btn,'暂未开放')
      elseif tonumber(v.consume_money)and tonumber(v.consume_money)>0 then
       UIHelper.titleShadow(btn,cost(v.consume_money)..'航海币')
      end
     end
    end
   end
   local rows=math.ceil(#(self.chargeList or {})/3)
   for i=1,rows do
    local cell=chargeLSV:getItem(i)
    if cell then
     for m=1,3 do
      local item=cell['LAY_MONTH_CARD'..m]
      local btn=item and item.BTN_RECHARGE
      local d=btn and btn.tData
      if d then
       if num(d.is_item)>0 or d.is_item==true then
        UIHelper.titleShadow(btn,'暂未开放')
       elseif tonumber(d.consume_money)and tonumber(d.consume_money)>0 then
        UIHelper.titleShadow(btn,cost(d.consume_money)..'航海币')
       end
      end
     end
    end
   end
  end
  local oldVoucher=IAPView.initVoucherList
  IAPView.initVoucherList=function(self,...)
   oldVoucher(self,...)
   local lsv=self._mainLayer and self._mainLayer.LSV_NAVIGATION_CURRENCY
   local tData=IAPData and IAPData.getVoucherList and IAPData.getVoucherList()or {}
   local cellCount=math.ceil(#tData/3)
   for i=0,cellCount-1 do
    local cell=lsv and lsv:getItem(i)
    if cell then
     for j=1,3 do
      local item=cell['LAY_NAVIGATION_CURRENCY'..j]
      if item and item.BTN_RECHARGE then UIHelper.titleShadow(item.BTN_RECHARGE,'活动获取')end
     end
    end
   end
  end
 end
 local function patchDailyMallView()
  if not DailyMallView or DailyMallView._voucherPriceUI then return end
  DailyMallView._voucherPriceUI=true
  local oldReload=DailyMallView.reload
  DailyMallView.reload=function(self,...)
   local reload=UIHelper.reloadListView
   local target=self._mainLayer and self._mainLayer.LSV_MAIN
   local datas=DailyMallModel and DailyMallModel.getDatas and DailyMallModel.getDatas(self._tab)or {}
   UIHelper.reloadListView=function(lsv,count,update,...)
    if lsv==target and type(update)=='function'then
     local base=update
     update=function(inner,idx,...)
      base(inner,idx,...)
      local entry=datas[idx+1]
      local db=entry and entry.data
      local p=db and tonumber(db.price)
      if p and p>0 then
       local cell=inner:getItem(idx)
       cell=cell and cell.item
       if cell and cell.BTN_BUY_CHARGE then
        cell.BTN_BUY_CHARGE:setTitleText(cost(p)..'航海币')
        UIHelper.titleShadow(cell.BTN_BUY_CHARGE)
       end
      end
     end
    end
    return reload(lsv,count,update,...)
   end
   local ok,err=pcall(oldReload,self,...)
   UIHelper.reloadListView=reload
   if not ok then error(err,0)end
  end
 end
 hookModule('script/module/wonderfulActivity/weekMonthSupply/WeekMonthSupplyView',patchWeekMonthSupplyView)
 hookModule('script/module/IAP/IAPView',patchIAPView)
 hookModule('script/module/SpecialMall/DailyMall/DailyMallView',patchDailyMallView)
 if DailyMallCtrl and DailyMallCtrl.onBuy and not DailyMallCtrl._voucherConfirm then
  DailyMallCtrl._voucherConfirm=true
  local oldDailyBuy=DailyMallCtrl.onBuy
  DailyMallCtrl.onBuy=function(data)
   local p=data and data.data and tonumber(data.data.price)
   if p and p>0 then
    return confirm(T,cost(p),'购买该日常礼包',function()oldDailyBuy(data)end)
   end
   return oldDailyBuy(data)
  end
 end
 if FesRevelView and FesRevelView.showOneCharge and not FesRevelView._voucherPriceUI then
  FesRevelView._voucherPriceUI=true
  local oldOneCharge=FesRevelView.showOneCharge
  FesRevelView.showOneCharge=function(self,...)
   local reload=UIHelper.reloadListView
   UIHelper.reloadListView=function(list,count,update,...)
    if self.layMain and list==self.layMain.LSV_MAIN and type(update)=='function'then
     local base=update
     update=function(inner,idx,...)
      base(inner,idx,...)
      local cell=inner:getItem(idx)
      cell=cell and cell.item
      if cell then
       if cell.TFD_CELL_2 then cell.TFD_CELL_2:setText('已下架')end
       if cell.BTN_GET_REWARD then UIHelper.titleShadow(cell.BTN_GET_REWARD,'已下架')end
      end
     end
    end
    return reload(list,count,update,...)
   end
   local ok,err=pcall(oldOneCharge,self,...)
   UIHelper.reloadListView=reload
   if not ok then error(err,0)end
  end
 end
 if FesRevelCtrl then
  FesRevelCtrl.onRecharge=function(_,event)
   if event==TOUCH_EVENT_ENDED then show('旧节日直购已下架')end
  end
 end
 local function patchPlanPriceUI()
  if PlanActivityDBUtil then PlanActivityDBUtil._offlinePlanPrice302=true end
  if PlanActivityBattlePassBuyView then
   PlanActivityBattlePassBuyView._offlinePlanPrice302=true
   if not PlanActivityBattlePassBuyView._voucherPriceUI and type(PlanActivityBattlePassBuyView.addBtnEvent)=='function'then
    PlanActivityBattlePassBuyView._voucherPriceUI=true
    local base=PlanActivityBattlePassBuyView.addBtnEvent
    PlanActivityBattlePassBuyView.addBtnEvent=function(view,...)
     base(view,...)
     local btn=view._mainLayer and view._mainLayer.BTN_BUY
     local p=view._passDb and tonumber(view._passDb.buy_price)
     if btn and p and p>0 then
      if btn.img_buy_num then btn.img_buy_num:setEnabled(false)end
      btn:setTitleText(cost(p)..'航海币')
      UIHelper.titleShadow(btn)
     end
    end
   end
  end
 end
 patchPlanPriceUI()
 local prior=T.handlers['planactivity.getInfo']
 T.handlers['planactivity.getInfo']=function(args,...)
  patchPlanPriceUI()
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
-- Native paid edges not covered by the normal visible gold SKU.
local BOUNTY_GOLD,BOUNTY_SKU=980,352 -- BountyOrderSeniorBuy.onBuyOrder -> Platform.pay
local function bindPaidEdges(T)
 local function newOrder(name,id,yuan,amount)
  return {kind='gift',id=id,amount=amount or (yuan*10),operation=name,voucherCost=cost(yuan)}
 end
 local function purchase(name,operation)
  T.handlers[name]=function(args)
   local ok,out,amount,refresh=pcall(operation,args)
   if not ok then return fail(out)end
   return {err='ok',ret=out},function()
    sync(T,amount)
    if refresh then refresh()end
   end
  end
 end
 local function transact(order,action)
  local s=E.copy(T.state);local changes={}
  paidProgress(T,s,order,changes)
  local ret,refresh=action(s,changes)
  X.receipt(s,order.operation,order.id,1)
  local entry=s.localExchanges.orders[#s.localExchanges.orders]
  entry.voucherCost=order.voucherCost;entry.actualPrice=0;entry.vipExperience=order.amount
  E.commit(T,s,changes)
  return ret,order.amount,refresh
 end
 local function cardRow()return row('Vip_card',1)end
 local function refreshCard()
  if VipCardModel and VipCardModel.setVipCardPersonalInfo then
   VipCardModel.setVipCardPersonalInfo(E.copy(T.responses['monthcard.getInfo'].ret))
  end
 end
 purchase('monthcard.buy',function()
  local cfg=cardRow()
  local now=os.time()
  return transact(newOrder('monthcard.buy',num(cfg.itemId),money(cfg.rmb),num(cfg.gold)),function(s,c)
   local m=X.read(s,'monthcard.getInfo',{})
   if num(m.due_time)>now then assert(num(cfg.can_rebuy)==1,'月卡仍然生效')end
   local days=E.int(cfg.continueTime,1,366)
   m.due_time=tostring(math.max(now,num(m.due_time))+days*86400)
   m.buy_time=tostring(now);m.uid=s.responses['user.getUser'].ret.uid
   m.prize_num=m.prize_num or '0'
   m.reward_time=m.reward_time or '0'
   m.reward_num=tostring(num(m.reward_num)+days)
   X.apply(s,{{3,0,num(cfg.gold)}},1,c) -- IAPView shows this as the one-time gift
   return E.copy(m),refreshCard
  end)
 end)
 local function claimCard()
  local ok,res=pcall(function()
   local s=E.copy(T.state);local m=X.read(s,'monthcard.getInfo',{})
   local now=os.time()
   assert(num(m.buy_time)>0 and num(m.due_time)>now and num(m.reward_num)>0,'月卡未开通或已到期')
   assert(os.date('!%Y-%m-%d',num(m.reward_time)+28800)~=day(),'今天已经领取过了')
   local cfg=cardRow();local c={};local reward=X.parse(cfg.cardReward)
   X.apply(s,reward,1,c)
   local gold=0
   for _,v in ipairs(reward)do if v[1]==3 then gold=gold+v[3]end end
   m.reward_time=tostring(now);m.reward_num=tostring(num(m.reward_num)-1)
   m.prize_num=tostring(num(m.prize_num)+1)
   X.receipt(s,'monthcard.getPrize',num(cfg.itemId),1);E.commit(T,s,c)
   return {err='ok',reward={exp='0',silver='0',soul='0',gold=tostring(gold),item={},hero={}},info=E.copy(m)}
  end)
  if not ok then return fail(res)end
  return {err='ok',ret=res},function()X.sync(T,true);refreshCard()end
 end
 T.handlers['monthcard.getPrize']=claimCard
 T.handlers['monthcard.getReward']=claimCard
 local function bountyPaid(s,info)
  return num(info.round_start)>0 and tostring(info.round_start)==s.localVoucherBountyRound
 end
 local function bountyAvailable()
  local ok,open=pcall(function()return BountyOrderDBUtil.isOpen()end)
  assert(ok and open,'本期赏金令未开放')
 end
 purchase('bountyorder.buyadvance',function()
  bountyAvailable()
  local info=T.responses['bountyorder.getInfo'].ret
  assert(num(info.round_start)>0 and not bountyPaid(T.state,info),'本期高级赏金令已开通或无有效期数')
  return transact(newOrder('bountyorder.buyadvance',BOUNTY_SKU,BOUNTY_GOLD/10,BOUNTY_GOLD),function(s)
   local m=X.read(s,'bountyorder.getInfo',{})
   s.localVoucherBountyRound=tostring(m.round_start);m.buy_advance='1'
   return 'ok',function()
    if BountyOrderRequest and BountyOrderRequest.getInfo then BountyOrderRequest.getInfo(function()end)end
   end
  end)
 end)
 T.handlers['bountyorder.getInfo']=function()
  local info=E.copy(T.responses['bountyorder.getInfo'])
  info.ret.buy_advance=bountyPaid(T.state,info.ret)and '1'or '0'
  return info
 end
 T.handlers['bountyorder.getStageReward']=function(args)
  local ok,err=pcall(function()
   bountyAvailable()
   local id=E.int(E.arg(args,1),1,1000)
   local schedule=BountyOrderDBUtil.getSchedule()
   assert(schedule[id],'赏金令档位不存在')
   local s=E.copy(T.state);local info=X.read(s,'bountyorder.getInfo',{})
   assert(num(info.exp)>=num(schedule[id][1]),'赏金积分尚未达标')
   info.reward=info.reward or {}
   local key=tostring(id+1);local got=num(info.reward[key]);local premium=bountyPaid(s,info)
   assert(got<2 and (got==0 or premium),'该档奖励已领或需要开通高级赏金令')
   local rewards=BountyOrderDBUtil.getRewardTransition()
   local changes={}
   if got==0 then for _,entry in ipairs(rewards.reward[id]or {})do X.apply(s,{entry},1,changes)end end
   if premium then
    for _,entry in ipairs(rewards.premiumReward[id]or {})do X.apply(s,{entry},1,changes)end
   end
   info.reward[key]=premium and '2'or '1'
   X.receipt(s,'bountyorder.getStageReward',id,1);E.commit(T,s,changes)
  end)
  if not ok then return fail(err)end
  return {err='ok',ret='ok'},function()X.sync(T,true)end
 end
 T.handlers['bountyorder.buyExp']=function()return fail('离线版不出售赏金积分，请通过任务获得')end
 local function submit(name,args)
  Network.rpc(function(_,reply,ok)if ok then show('兑换成功')end end,
   name,name,args,true)
 end
 local baseConfirm=R.confirm
 R.confirm=function(kind,product)
  if kind=='gold'and product then
   if product.bVipCard then
    local cfg=cardRow()
    return confirm(T,cost(cfg.rmb),'兑换月卡',function()submit('monthcard.buy')end)
   end
   if num(product.is_elf)>0 then show('该精灵直购不在离线版开放，未扣航海币');return false end
   if num(product.is_item)>0 or product.is_item==true then show('该充值页道具不在本期离线商品列表，未扣航海币');return false end
  end
  return baseConfirm(kind,product)
 end
 local prepay=Platform.pay
 Platform.pay=function(amount,id,...)
  if T.getOpeningWelfarePurchase then
   local ok,act,gift,price=pcall(T.getOpeningWelfarePurchase,tonumber(id))
   if not ok then show(message(act));return false end
   if act then
    if tonumber(amount)~=price then show('礼包价格与原表不一致');return false end
    return confirm(T,cost(price/10),'购买冲级限时礼包',function()
     submit('upgradewelfare.offlineBuyGift',Network.argsHandlerOfTable({act,gift}))
    end)
   end
  end
  if tonumber(id)==BOUNTY_SKU and tonumber(amount)==BOUNTY_GOLD then
   return confirm(T,cost(BOUNTY_GOLD/10),'开通高级赏金令',function()submit('bountyorder.buyadvance')end)
  end
  local cfg=tonumber(id)==10 and cardRow()or nil
  if cfg and tonumber(id)==num(cfg.itemId)and tonumber(amount)==num(cfg.gold)then
   return confirm(T,cost(cfg.rmb),'兑换月卡',function()submit('monthcard.buy')end)
  end
  return prepay(amount,id,...)
 end
 local baseConsole=rawget(T.handlers,'console.execute')
 T.handlers['console.execute']=function(args,...)
  local text=E.arg(args,1)
  if type(text)=='string'and text:lower():match('^%s*bountyorder%s+buyadvance%s*$')then
   confirm(T,cost(BOUNTY_GOLD/10),'开通高级赏金令',function()submit('bountyorder.buyadvance')end)
   return {err='ok',ret='ok'}
  end
  if type(text)=='string'and text:lower():match('^%s*addgoldorder')then
   return fail('离线充值请从充值页使用航海币兑换')
  end
  if baseConsole then return baseConsole(args,...)end
  return fail('该操作未开放')
 end
 local retrieve=rawget(T.handlers,'specialmall.retrieveLocalGift')
 if retrieve then
  T.handlers['specialmall.retrieveLocalGift']=function(args,...)
   local id=tonumber(E.arg(args,1))
   local ok,config=pcall(row,'Special_mall_gift',id)
   if not ok then return fail(config)end
   local quoted,order=pcall(newOrder,'specialmall.retrieveLocalGift',id,config.price)
   if not quoted then return fail(order)end
   local function used(state)
    local r=state.responses['specialmall.getGiftRetrieveInfo']
    local group=r and r.ret.limited_gift_info.new_func_gift[tostring(config.group_id)]
    return group and group.buy_info and num(group.buy_info[tostring(id)])or 0
   end
   local old=used(T.state)
   local can,reason=pcall(check,T.state,order.voucherCost)
   if not can then return fail(reason)end
   local ran,reply,after,paid=withCommit(T,function(s)return used(s)==old+1 end,
    function(s,c)
     paidProgress(T,s,order,c)
     X.receipt(s,order.operation,id,1)
     s.localExchanges.orders[#s.localExchanges.orders].voucherCost=order.voucherCost
    end,retrieve,args,...)
   if not ran then return fail(reply)end
   if not paid and reply and reply.err=='ok'then return fail('礼包未结算，未扣航海币')end
   if not paid then return reply,after end
   return reply,function()if after then after()end;sync(T,order.amount)end
  end
 end
 local dailyBuy=rawget(T.handlers,'specialmall.buyDailyGift')
 if dailyBuy then
  T.handlers['specialmall.buyDailyGift']=function(args,...)
   local id=tonumber(E.arg(args,1))
   local ok,config=pcall(row,'Special_mall_gift_day',id)
   if not ok then return fail(config)end
   local p=tonumber(config.price)or 0
   if p<=0 then return dailyBuy(args,...)end
   local countOk,count=pcall(E.int,E.arg(args,2,1),1,100)
   if not countOk then return fail(count)end
   local n=cost(p,count)
   local can,reason=pcall(check,T.state,n)
   if not can then return fail(reason)end
   local start=seq(T.state)
   local order={kind='gift',operation='specialmall.buyDailyGift',id=id,amount=math.floor(p*count*10+.5),voucherCost=n}
   local ran,reply,after,paid=withCommit(T,function(s)return receipt(s,'specialmall.buyDailyGift',start)end,
    function(s,c,entry)
     paidProgress(T,s,order,c)
     entry.actualPrice=0;entry.voucherCost=n;entry.vipExperience=order.amount
    end,dailyBuy,args,...)
   if not ran then return fail(reply)end
   if not paid and reply and reply.err=='ok'then return fail('礼包未结算，未扣航海币')end
   if not paid then return reply,after end
   return reply,function()if after then after()end;sync(T,order.amount)end
  end
 end
 local freeDaily=rawget(T.handlers,'specialmall.getFreeDailyGift')
 if freeDaily then
  T.handlers['specialmall.getFreeDailyGift']=function(args,...)
   local id=tonumber(E.arg(args,2))
   local ok,config=pcall(row,'Special_mall_gift_day',id)
   if not ok then return fail(config)end
   if (tonumber(config.price)or 0)>0 then return fail('该礼包需要消耗航海币购买')end
   return freeDaily(args,...)
  end
 end
 -- The current fixture exposes neither a live month-fund SKU nor an
 -- applicable activity row. Keep distinct from the native month card.
 local function fundClosed()return fail('本期离线月度基金未上架，未扣航海币')end
 for _,key in ipairs({'monthlyfund.buy','monthlyfund.activate','monthlyfund.buyGift'})do T.handlers[key]=fundClosed end
 local function earlyAccount()
  local u=T.responses['user.getUser'].ret
  return num(u.level)>=1 and num(u.level)<=70
 end
 local originalFundInfo=rawget(T.handlers,'monthlyfund.getInfo')
 T.handlers['monthlyfund.getInfo']=function(...)
  if earlyAccount()then return {err='ok',ret={activateInfo={},receiveInfo={},claimGiftTime='0'}}end
  if originalFundInfo then return originalFundInfo(...)end
  return E.copy(T.responses['monthlyfund.getInfo'])
 end
 for _,rpc in ipairs({'monthlyfund.receiveReward','monthlyfund.claimGift'})do
  local prior=rawget(T.handlers,rpc)
  T.handlers[rpc]=function(...)
   if earlyAccount()or not prior then return fundClosed()end
   return prior(...)
  end
 end
 if MonthFundCtrl then
  MonthFundCtrl.onIAP=function()show('本期离线月度基金未上架')end
 end
 if MonthFundModel and MonthFundModel._STATE then
  local existingOpen,existingState=MonthFundModel.getWebTimeOpen,MonthFundModel.getCurState
  MonthFundModel.getWebTimeOpen=function(...)
   if earlyAccount()then return false end
   return existingOpen(...)
  end
  MonthFundModel.getCurState=function(...)
   if earlyAccount()then return MonthFundModel._STATE.CLOSE end
   return existingState(...)
  end
 end
 if rawget(T.handlers,'festivalcarnival.buySingle')then
  T.handlers['festivalcarnival.buySingle']=function()return fail('旧节日直购已下架')end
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
 for _,name in ipairs({'timelimitgift.buyGift','timelimitgift.fetchGift','pay.buyGoods','charge.buyGoods','recharge.buy'})do legacyHandler(T,name,'limited')end
 for _,name in ipairs({'activityplan.buyGift','activityplan.fetchGift'})do legacyHandler(T,name,'plan')end
 legacyHandler(T,'weekcard.buy','week')
 bindSign(T);bindRecharge(T);installViews(T);bindPaidEdges(T)
 if not T.state.localStarterVoucher500 then
  pcall(function()
   local s=E.copy(T.state)
   M.grant(s,500,{})
   s.localStarterVoucher500=true
   E.commit(T,s)
  end)
 end
end
return M
