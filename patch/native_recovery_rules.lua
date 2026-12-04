-- Native recovery transaction: original request shapes, original resource fields, original refund functions.
local M={}
function M.install(T)
 local E=require('original/economy')local X=require('original/exchanges')
 local function n(v)return tonumber(v)or 0 end
 local function up(fn,key)for i=1,70 do local name,value=debug.getupvalue(fn,i)if not name then break end if name==key then return value end end end
 local resetters=assert(up(assert(T.__itemRebirth).run,'resetters'),'现有养成返还计算未接入')
 local currencies={silver={'silver_num',1},gold={'gold_num',3},jewel={'jewel_num',11},coin={'coin_num',18},rime={'rime_num',20},prison={'prison_gold_num',21},awakeRime={'awakerime_num',22},emblem_rime={'emblemrime_num',nil}}
 local typeToField={}for key,entry in pairs(currencies)do if entry[2]then typeToField[entry[2]]=key end end
 local function arguments(args)
  assert(args and args:count()>0,'请选择回收对象')
  local input=args:objectAtIndex(0)local kind=tolua.type(input)local selected={}
  if kind:find('CCDictionary',1,true)then
   local dict=tolua.cast(input,'CCDictionary')local keys=dict:allKeys()
   for i=0,keys:count()-1 do local key=tolua.cast(keys:objectAtIndex(i),'CCString'):getCString()local obj=dict:objectForKey(key..'\0')local count=tolua.cast(obj,'CCInteger'):getValue()selected[#selected+1]={id=E.int(key,1,99999999999),count=E.int(count,1,999999999)}end
  elseif kind:find('CCArray',1,true)then
   local list=tolua.cast(input,'CCArray')for i=1,list:count()do selected[#selected+1]={id=E.int(E.arg(list,i),1,99999999999),count=1}end
  else error('回收参数应为原生物品列表或数量字典')end
  assert(#selected>0,'请选择回收对象')return selected,n(E.arg(args,2,0))==1,n(E.arg(args,3,0))==1
 end
 local function findItem(state,id)
  local bag=state.responses['bag.bagInfo'].ret
  for kind in pairs(bag.gridStart)do for key,item in pairs(bag[kind]or {})do if type(item)=='table'and n(item.item_id)==id then return item,bag[kind],key,kind end end end
  error('待回收物品已不在背包中：'..id)
 end
 local function trained(kind,item)
  local va=item.va_item_text or {}local fields=kind=='arm'and {'armReinforceLevel','armEnchantExp','armRise','armBreakId','armRuneLevel','armRuneExp'}or kind=='treas'and {'treasureLevel','treasureExp','treasureEvolve','treasureImproveLevel','treasureAwakeLevel'}or {'exclusiveEvolve','exclusiveDevelop'}
  for _,key in ipairs(fields)do if n(va[key])>0 then return true end end
  for _,v in pairs(va.exclusivePart or {})do if n(v)>0 then return true end end return false
 end
 local function run(rpc,args)
  local selected,preview,perfect=arguments(args)local state=E.copy(T.state)local ret={item={}}local resources={}local changes={}local seen={}local fee=0
  local function currency(key,amount)
   amount=assert(tonumber(amount),'原表奖励数量缺失')assert(amount>=0,'原表奖励数量异常')if amount==0 then return end
   assert(currencies[key],'该奖励币种尚未接入')ret[key]=tostring(n(ret[key])+amount)
  end
  local function add(value,multiplier)
   local parsed=X.parse(value)assert(#parsed>0,'回收原表奖励格式未定位')
   for _,v in ipairs(parsed)do local typ,id,count=assert(tonumber(v[1])),assert(tonumber(v[2])),assert(tonumber(v[3]))*multiplier
    assert(count>0,'原表奖励数量异常')if typeToField[typ]then currency(typeToField[typ],count)
    else assert(typ==6 or typ==7 or typ==14,'该回收资源类型尚未接入：'..typ)resources[#resources+1]={typ,id,count}ret.item[tostring(id)]=tostring(n(ret.item[tostring(id)])+count)end
   end
  end
  local function pair(value,multiplier)
   local id,count=tostring(value):match('^(%d+)|(%d+)$')assert(id and count,'原表道具返还格式未定位')add({{7,n(id),n(count)}},multiplier)
  end
  for _,chosen in ipairs(selected)do
   assert(not seen[chosen.id],'回收列表重复')seen[chosen.id]=true
   if rpc=='mysteryshop.resolveHero'then
    local heroes=state.responses['hero.getAllHeroes'].ret local hero=assert(heroes[tostring(chosen.id)],'伙伴已不在背包中')
    for _,fkey in ipairs({'formation.getFormation','formation.getSquad','formation.getBench','formation.getBenchFmt','formation.getExtra'})do
     local fret=state.responses[fkey] and state.responses[fkey].ret
     if type(fret)=='table' then
      for _,v in pairs(fret)do
       if type(v)=='table' then
        for _,v2 in pairs(v)do assert(n(v2)~=chosen.id,'已上阵、替补或助战中的伙伴不能回收')end
       else assert(n(v)~=chosen.id,'已上阵、替补或助战中的伙伴不能回收')end
      end
     end
    end
    assert(n(hero.level)<=1 and n(hero.evolve_level)==0,'该伙伴养成返还需使用已有重生明细处理，尚未接入本批回收')
    require('db/DB_Heroes')local row=DB_Heroes.getDataById(n(hero.htid))assert(n(row.is_decompos)==1,'该伙伴不支持回收')pair(assert(row.decompos_soul),1)
    if n(row.jewel)>0 then currency('jewel',n(row.jewel)) end
    heroes[tostring(chosen.id)]=nil
   else
    local item,owner,key,kind=findItem(state,chosen.id)local row=assert(ItemUtil.getItemById(n(item.item_template_id)))
    assert(chosen.count<=n(item.item_num),'回收数量超过持有数量')local known=false
    if rpc=='mysteryshop.resolveItem'then
     assert(kind=='arm','该操作需要装备')assert(chosen.count==1,'装备须逐件回收')
     currency('prison',perfect and row.completeResolveNum or row.resolveId)
     if perfect then fee=fee+assert(tonumber(row.completeResolveGold),'完美回收费用缺少原表')end
     local red=perfect and row.complete_refund_red or row.normal_refund_red if red then add(red,1)end known=true
    elseif rpc=='mysteryshop.resolveTreasure'then
     assert(kind=='treas'and n(row.is_decompos)==1,'该饰品不支持回收')pair(assert(row.resolve_base_refine_item,'饰品基础返还未定位'),chosen.count)known=true
    elseif row.decompos_soul then
     assert(n(row.is_decompos)==1,'该碎片不支持回收')pair(row.decompos_soul,chosen.count)
     if n(row.jewel)>0 then currency('jewel',n(row.jewel)*chosen.count)end known=true
    elseif row.resolve_air then
     currency('coin',n(row.resolve_air)*chosen.count)known=true
    elseif row.resolve_num and (kind=='awake'or kind=='excl'or kind=='emblem')then
     currency(kind=='emblem'and 'emblem_rime'or 'awakeRime',n(row.resolve_num)*chosen.count)known=true
    else
     for _,field in ipairs({'decompos_items','decompose_get','decompose_item','decompose_obtain'})do if row[field]then add(row[field],chosen.count)known=true break end end
    end
    assert(known,'该类目原始回收奖励尚未定位，未扣除物品')
    if resetters[kind]and trained(kind,item)then
     assert(chosen.count==1 and n(item.item_num)==1,'养成物品须逐件返还')local refund={}resetters[kind](item,refund)for _,v in pairs(refund)do add({v},1)end
    end
    local remaining=n(item.item_num)-chosen.count
    if remaining==0 then owner[key]=nil changes[key]={}else item.item_num=tostring(remaining)changes[key]=E.copy(item)end
   end
  end
  if preview then return ret,true end
  local user=state.responses['user.getUser'].ret
  assert(n(user.gold_num)>=fee,'完美回收金币不足')if fee>0 then user.gold_num=tostring(n(user.gold_num)-fee)end
  for key,spec in pairs(currencies)do if ret[key]then assert(user[spec[1]]~=nil,'缺少该币种存档字段')user[spec[1]]=tostring(n(user[spec[1]])+n(ret[key]))end end
  if #resources>0 then X.apply(state,resources,1,changes)end
  X.receipt(state,rpc,0,#selected)E.commit(T,state,changes)
  return ret,false
 end
 for _,rpc in ipairs({'mysteryshop.resolveAssistanceFrag','mysteryshop.resolveBattleSkillProp','mysteryshop.resolveBeliefPropFrag','mysteryshop.resolveBravePropFrag','mysteryshop.resolveCombatCardProp','mysteryshop.resolveCombatCardPropFrag','mysteryshop.resolveDDMushi','mysteryshop.resolveDeviceCardPropFrag','mysteryshop.resolveEmblem','mysteryshop.resolveExclusive','mysteryshop.resolveExclusivePart','mysteryshop.resolveExclusivePartPropFrag','mysteryshop.resolveExclusivePropFrag','mysteryshop.resolveFierceCardPropFrag','mysteryshop.resolveFoodCardFrag','mysteryshop.resolveFutureArmFrag','mysteryshop.resolveGnosisPropFrag','mysteryshop.resolveHero','mysteryshop.resolveHeroFrag','mysteryshop.resolveImprintProp','mysteryshop.resolveImprintPropFrag','mysteryshop.resolveItem','mysteryshop.resolveLivingEssence','mysteryshop.resolvePet','mysteryshop.resolvePetFrag','mysteryshop.resolvePhysiqueFrag','mysteryshop.resolvePostureFrag','mysteryshop.resolvePostureProp','mysteryshop.resolvePracticeScrollProp','mysteryshop.resolveSeaFishPropFrag','mysteryshop.resolveShipFrag','mysteryshop.resolveShipItem','mysteryshop.resolveSkillCardProp','mysteryshop.resolveSkillCardPropFrag','mysteryshop.resolveSuperSkillFrag','mysteryshop.resolveTalismanProp','mysteryshop.resolveTalismanPropFrag','mysteryshop.resolveTotemPropFrag','mysteryshop.resolveTranscendPropFrag','mysteryshop.resolveTreasure'})do
  local name=rpc
  T.handlers[name]=function(args)
   local ok,ret,preview=pcall(run,name,args)if not ok then return {err='local_recovery_rejected',notice=tostring(ret):match(':%d+: (.*)')or tostring(ret)}end
   return {err='ok',ret=ret},not preview and function()
    X.sync(T)local live=UserModel.getUserInfo()local saved=T.responses['user.getUser'].ret
    for _,spec in pairs(currencies)do if saved[spec[1]]~=nil then live[spec[1]]=saved[spec[1]]end end
    RequestCenter.bag_bagInfo(PreRequest.preBagInfoCallback)
   end or nil
  end
 end
 T.__nativeRecovery={run=run}
end
return M
