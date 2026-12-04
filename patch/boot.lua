-- [patch] boot.lua v11 —— 副本：战斗 + 奖励 + 星级 + 进度回写
local function wpath() return CCFileUtils:sharedFileUtils():getWritablePath() end
local _DBG_FLAG=nil
local function isDbg() if _DBG_FLAG==nil then local f=io.open(wpath()..'zz-debug.flag','rb') _DBG_FLAG=(f~=nil) if f then f:close() end end return _DBG_FLAG end
local function plog(m) local f=io.open(wpath()..'patch-boot.log','a') if f then f:write(os.date('%H:%M:%S')..' '..tostring(m)..'\n');f:close() end end
local function rlog(m) if not isDbg() then return end local f=io.open(wpath()..'rpc-log.txt','a') if f then f:write(os.date('%H:%M:%S')..' '..tostring(m)..'\n');f:close() end end

-- 一次性重置回 1 级初始档（保留开局红卡影子选择包 20018 + 首次进主城自动发放 500 航海币）
pcall(function()
  local wp=wpath()
  local marker=wp..'local-reset-20261204-lv1.done'
  local mf=io.open(marker,'rb')
  if mf then mf:close(); return end
  local seedFile=wp..'fknipirate/Resources/patch/seed_lv1_reset.lua'
  local sf=io.open(seedFile,'rb')
  if not sf then
    plog('LOCAL_RESET_20261204_LV1 skip: seed_lv1_reset.lua missing')
    return
  end
  sf:close()
  local okLoad,raw=pcall(dofile,seedFile)
  if not okLoad or type(raw)~='string' or #raw<10000 then
    plog('LOCAL_RESET_20261204_LV1 skip: seed load fail')
    return
  end
  local cjson=require('cjson')
  local okDec,st=pcall(cjson.decode,raw)
  if not okDec or type(st)~='table' or type(st.responses)~='table' then
    plog('LOCAL_RESET_20261204_LV1 skip: seed decode fail')
    return
  end
  local old=io.open(wp..'original-state.json','rb')
  if old then
    local oldData=old:read('*a'); old:close()
    if oldData and #oldData>0 then
      local bak=io.open(wp..'original-state.pre-reset-20261204.json','wb')
      if bak then bak:write(oldData); bak:close() end
    end
  end
  os.remove(wp..'original-state.json.tmp')
  os.remove(wp..'original-state.json.bak')
  os.remove(wp..'original-state.json.tmp.work')
  local out=io.open(wp..'original-state.json','wb')
  if not out then return end
  out:write(raw); out:close()
  local done=io.open(marker,'wb')
  if done then done:write('ok\n'); done:close() end
  plog('LOCAL_RESET_20261204_LV1 ok bytes='..tostring(#raw))
  if _G.ORIGINAL_LOG then pcall(_G.ORIGINAL_LOG,'LOCAL_RESET_20261204_LV1 ok bytes='..tostring(#raw)) end
end)

local function argN(args,i,d)
  if type(args)=='table' and args.plain then
    local v=args[i]
    if v==nil then return d end
    return v
  end
  if not args or args:count()<i then return d end
  local o=args:objectAtIndex(i-1)
  local k=(tolua.type and tolua.type(o)) or ''
  if k:find('CCInteger',1,true) then return tolua.cast(o,'CCInteger'):getValue() end
  if k:find('CCString',1,true) then local v=tolua.cast(o,'CCString'):getCString() return tonumber(v) or v end
  return d
end

local function deepcopy(v)
  if type(v)~='table' then return v end
  local t={}
  for k,x in pairs(v) do t[k]=deepcopy(x) end
  return t
end

plog('=== boot v11 ===')

local guideResourceWrapTargets={
  ['script/module/guide/GuideModel']=true,
  ['script/module/guide/GuideCtrl']=true,
  ['script/module/copy/MainCopy']=true,
  ['script/module/copy/itemCopy']=true,
  ['script/module/copy/battleMonster']=true,
  ['script/module/copy/copyWin']=true,
}
local function wrap(name,fn)
  local real=package.preload[name]
  if not real and guideResourceWrapTargets[name]then
    for _,loader in ipairs(package.loaders)do
      local ok,chunk=pcall(loader,name)
      if ok and type(chunk)=='function'then real=chunk break end
    end
  end
  if not real then plog('缺 preload: '..name); return false end
  package.preload[name]=function(...)
    local mod=real(...)
    local ok,err=pcall(fn,mod)
    if not ok then plog('wrap 失败 '..name..': '..tostring(err)) end
    return mod
  end
  if guideResourceWrapTargets[name]and package.loaded[name]then
    local ok,err=pcall(fn,package.loaded[name])
    if not ok then plog('已加载引导 hook 失败 '..name..': '..tostring(err))end
  end
  return true
end

-- 用户允许跳过新手引导：不要进入独立剧情战（它的显示位与正常战斗不同）。
wrap('script/module/guide/GuideModel',function(mod)
  local m=_G.GuideModel or mod
  if type(m)=='table' and m.setSkipGuide then m.setSkipGuide(true)end
end)
wrap('script/module/guide/GuideCtrl',function(mod)
  local m=_G.GuideCtrl or mod
  if type(m)=='table' then m.createPersistenceGuide=function()end end
end)

-- 首关剧情对话会另开特殊 0,0 剧情战；按允许跳过引导的口径改走正常备战。
wrap('script/module/copy/MainCopy',function(mod)
  local m=_G.MainCopy or mod
  if type(m)=='table' then m.isCrossFirstEntrance=function()return true end end
end)
wrap('script/module/copy/itemCopy',function(mod)
  local m=_G.itemCopy or mod
  local real=m and m.onClickBaseEvent
  if type(real)~='function' then return end
  m.onClickBaseEvent=function(id)
    if GuideModel and GuideModel.getIsSkipGuide()=='skip' then
      for i=1,30 do
        local name=debug.getupvalue(m.fnShowLayout,i)
        if not name then break end
        if name=='nCurBaseId' then debug.setupvalue(m.fnShowLayout,i,id) return m.fnShowLayout()end
      end
    end
    return real(id)
  end
end)

-- 跳过教程NPC演出分支，仍进入同一关卡的普通备战/战斗，不写通关或奖励。
-- 推进城（深海监狱）：ImpelDownMainModel:setNowTowerLayerId 在 70 级档上
-- 会 attempt to compare number with nil（模型是加密的，看不出比较的是哪个字段；
-- 依赖数据已实测正常：DB total=60、curHellLevel=1、max_level=0）。
-- 这里加兼容层：调用失败就不让它炸掉整个面板，只记录原因。
wrap('script/module/copy/battleMonster',function(mod)
  local m=_G.battleMonster or mod
  local real=m and m.create
  if type(real)~='function'then return end
  local function attachSweepButton(layer,baseId,netInfo,difficulty)
    local ok,err=pcall(function()
      if not layer then plog('SWEEP_SKIP no layer') return end
      local d=tonumber(difficulty)or 1
      local bid=tonumber(baseId)or 0
      local info=netInfo and netInfo.va_copy_info and netInfo.va_copy_info.baselv_info
      local binfo=info and info[tostring(bid)] and info[tostring(bid)][tostring(d)]
      local status=tonumber(binfo and binfo.status)or 0
      local score=tonumber(binfo and binfo.score)or 0
      if status<3 or score<3 then plog('SWEEP_SKIP not3star st='..status..' sc='..score) return end
      local copyId=tonumber(netInfo and netInfo.copy_id)
      if not copyId then
        local row=dbRow('DB_Stronghold',bid)
        copyId=tonumber(row and row.copy_id)or 1
      end
      local function getW(name,cls)
        if g_fnGetWidgetByName then
          local o1,w1=pcall(g_fnGetWidgetByName,layer,name,cls)
          if o1 and w1 then return w1 end
          local o2,w2=pcall(g_fnGetWidgetByName,layer,name)
          if o2 and w2 then return w2 end
        end
        local o3,w3=pcall(function() return layer[name] end)
        if o3 and w3 then return w3 end
        return nil
      end
      local btn1=getW('BTN_ATTACK1','Button')
      local btn10=getW('BTN_ATTACK101','Button')
      if not btn1 then
        plog('SWEEP_ATTACH no btn1 type='..tostring(tolua and tolua.type and tolua.type(layer) or type(layer)))
        return
      end
      local sweepBtn=btn10 or btn1:clone()
      if not sweepBtn then plog('SWEEP_ATTACH no sweepBtn') return end
      local p1=btn1:getParent()
      local function applyNow()
        local x1,y1=btn1:getPosition()
        local x2=sweepBtn:getPositionX()
        if not btn10 then
          sweepBtn:setName('BTN_LOCAL_SWEEP_5')
          if not p1 then return end
          if not p1:getChildByName('BTN_LOCAL_SWEEP_5') then p1:addChild(sweepBtn) end
        end
        local mid=(math.abs((x2 or x1)-x1)>=180) and ((x1+x2)*0.5) or x1
        sweepBtn:setPosition(ccp(mid-125,y1))
        btn1:setPosition(ccp(mid+125,y1))
        sweepBtn:setVisible(true)
        sweepBtn:setEnabled(true)
        sweepBtn:setTouchEnabled(true)
        if sweepBtn.setBright then pcall(function() sweepBtn:setBright(true) end) end
        if sweepBtn.setOpacity then pcall(function() sweepBtn:setOpacity(255) end) end
        if sweepBtn.setScale then pcall(function() sweepBtn:setScale(1) end) end
        local tfd=getW('TFD_ATTACK101','Label')
        if tfd and tfd.setText then
          pcall(function() tfd:setVisible(true); tfd:setText('扫荡5次') end)
        elseif UIHelper and UIHelper.titleShadow then
          pcall(UIHelper.titleShadow,sweepBtn,'扫荡5次')
        elseif sweepBtn.setTitleText then
          pcall(function() sweepBtn:setTitleText('扫荡5次') end)
        end
        sweepBtn:addTouchEventListener(function(_,eventType)
          if eventType~=TOUCH_EVENT_ENDED then return end
          if AudioHelper and AudioHelper.playCommonEffect then pcall(AudioHelper.playCommonEffect) end
          local params=Network.argsHandlerOfTable({copyId,bid,d,5})
          Network.rpc(function(_,dictData)
            if not dictData then return end
            if dictData.err=='ok' and type(dictData.ret)=='table' then
              local rw=dictData.ret.reward or {}
              local exp=tostring(rw.exp or '0')
              local silver=tostring(rw.silver or '0')
              local itemCnt=type(rw.item)=='table' and #rw.item or 0
              local msg=string.format('扫荡5次完成：经验+%s 贝里+%s 掉落%d种',exp,silver,itemCnt)
              if ShowNotice and ShowNotice.showShellInfo then ShowNotice.showShellInfo(msg) end
            else
              local msg=dictData.notice or (dictData.err=='execution' and '体力不足' or '扫荡失败')
              if ShowNotice and ShowNotice.showShellInfo then ShowNotice.showShellInfo(tostring(msg)) end
            end
          end,'ncopy.sweep','ncopy.sweep',params,true)
        end)
      end
      applyNow()
      if performWithDelayFrame then
        pcall(performWithDelayFrame,layer,function() pcall(applyNow) end,2)
      end
    end)
    if not ok then plog('SWEEP_ERR '..tostring(err)) end
  end
  m.create=function(baseId,netInfo,difficulty)
    local get=DB_Stronghold.getDataById
    local row=get(tonumber(baseId))
    local result
    if GuideModel and GuideModel.getIsSkipGuide()=='skip'and tonumber(difficulty)==1 and row.npc_army_num_simple~=nil then
      local normal={}
      for _,key in ipairs(DB_Stronghold.keys)do if key~='npc_army_num_simple'then normal[key]=row[key]end end
      DB_Stronghold.getDataById=function(id)if tonumber(id)==tonumber(baseId)then return normal end return get(id)end
      local ok,res=pcall(real,baseId,netInfo,difficulty)
      DB_Stronghold.getDataById=get
      if not ok then error(res)end
      result=res
    else
      result=real(baseId,netInfo,difficulty)
    end
    attachSweepButton(result,baseId,netInfo,difficulty)
    return result
  end
end)

-- 无掉落卡牌时原生结算少一次完成信号，透明层永久拦住继续按钮。
wrap('script/module/copy/copyWin',function(mod)
  local m=_G.copyWin or mod
  if type(m)~='table'or m._zzEmptyDropFinish then return end
  local function up(fn,key)
    for i=1,40 do local n,v=debug.getupvalue(fn,i)if not n then break end if n==key then return v end end
  end
  local real=m.stopScheduler
  local drop=m.startPlayDropItemEffect
  if type(real)~='function'or type(drop)~='function'then return end
  local complete=up(real,'addExpAfterCardAndExp')
  if type(complete)~='function'then return end
  m.stopScheduler=function(kind)
    local active=up(real,'m_updateExpBarTimeScheduler')
    local result=real(kind)
    if active~=nil and up(real,'m_updateExpBarTimeScheduler')==nil then
      local items=up(drop,'m_tbDropItem')
      if type(items)=='table'and next(items)==nil and up(complete,'m_nCount')==1 then complete()end
    end
    return result
  end
  m._zzEmptyDropFinish=true
end)

-- ---------- 关卡配置 ----------
local function diffSuffix(hard)
  hard=tonumber(hard) or 1
  if hard==3 then return 'hard' end
  if hard==2 then return 'normal' end
  return 'simple'
end

local function stageCfg(baseId)
  if not pcall(require,'db/DB_Stronghold') then return nil end
  local db=_G.DB_Stronghold
  if type(db)~='table' or type(db.getDataById)~='function' then return nil end
  local ok,row=pcall(db.getDataById,tonumber(baseId))
  if ok then return row end
  return nil
end

local function parseDropList(text)
  local out={}
  for entry in tostring(text or ''):gmatch('[^,]+') do
    local tid=entry:match('^(%d+)')
    if tid then out[#out+1]=tonumber(tid) end
  end
  return out
end

-- 道具 id 必须真实存在，否则客户端建掉落物时崩（BattleDataADT:335 target nil）
local itemOkCache={}
local function itemExists(tid)
  tid=tonumber(tid)
  if not tid then return false end
  if itemOkCache[tid]~=nil then return itemOkCache[tid] end
  local found=false
  for _,tbl in ipairs({'DB_Item','DB_Prop','DB_Props','DB_Goods','DB_Item_all'}) do
    if pcall(require,'db/'..tbl) then
      local m=_G[tbl]
      if type(m)=='table' and type(m.getDataById)=='function' then
        local ok,r=pcall(m.getDataById,tid)
        if ok and r then found=true break end
      end
    end
  end
  itemOkCache[tid]=found
  return found
end

local ZZ_DROP={}
do
  local ok,tbl=pcall(function()
    return assert(loadfile(wpath()..'fknipirate/Resources/patch/data_drop.lua'))()
  end)
  if ok and type(tbl)=='table' then
    ZZ_DROP=tbl
  else
    plog('WARN data_drop.lua 加载失败: '..tostring(tbl))
  end
end

local function buildReward(cfg,suf,level)
  if not cfg then return {exp='0',silver='0',soul='0',item={},hero={}} end
  -- 关卡经验 = 原表基础经验 × 玩家等级
  -- 依据（用户确认）：原游戏关卡经验由等级决定，等级越高给得越多。
  -- DB_Stronghold 的 exp_<suf> 是等级 1 的基准值（10 / 20 …），实际发放按等级放大。
  -- 银币按原表 coin_<suf> 发放，不做放大。
  local lv=math.max(1,tonumber(level) or 1)
  local baseExp=tonumber(cfg['exp_'..suf]) or 0
  local exp=baseExp*lv
  local coin=tonumber(cfg['coin_'..suf]) or 0
  local items,seen={},{}
  local function addOnce(tid,num)
    tid=tonumber(tid); num=math.max(1,tonumber(num) or 1)
    if tid and tid>0 and not seen[tid] then
      seen[tid]=true
      items[#items+1]={item_id=tostring(tid),item_template_id=tostring(tid),item_num=tostring(num)}
    end
  end
  for _,tid in ipairs(parseDropList(cfg['reward_item_id_'..suf])) do
    addOnce(tid,1)
  end
  -- 补接 reward_ids_<suf> 掉落组（如 1004=200015、3001=200017、3002=200019）；按 tid 去重，避免与展示列表及候选池重复双发
  local gidsText=cfg['reward_ids_'..suf]
  if gidsText and ZZ_DROP then
    for gidStr in tostring(gidsText):gmatch('(%d+)') do
      local baked=ZZ_DROP[tonumber(gidStr)]
      if type(baked)=='table' then
        local gseen={}
        for i=1,#baked,3 do
          if baked[i]==7 then
            local tid=tonumber(baked[i+1])
            local num=tonumber(baked[i+2]) or 1
            if tid and tid>0 and not gseen[tid] then
              gseen[tid]=true
              addOnce(tid,num)
            end
          end
        end
      end
    end
  end
  return {exp=tostring(exp),silver=tostring(coin),soul='0',item=items,hero={}}
end

-- ---------- 对手 ----------
local peerSpecCache
local function pickPeerSpecs(T,want)
  if peerSpecCache and #peerSpecCache>=want then return peerSpecCache end
  local specs={}
  local owned=T and T.responses and T.responses['hero.getAllHeroes']
  local list=owned and owned.ret
  if type(list)=='table' then
    local seen={}
    for _,h in pairs(list) do
      if type(h)=='table' and tonumber(h.htid) and tonumber(h.htid)>0 then
        local tid=tonumber(h.htid)
        if not seen[tid] then
          seen[tid]=true
          specs[#specs+1]={htid=tid,figure=tonumber(h.figure) or tid}
        end
      end
    end
  end
  if #specs==0 and pcall(require,'db/DB_Heroes') then
    local db=_G.DB_Heroes
    local dbList=db and db.Heroes
    if type(dbList)=='table' then
      local ids={}
      for k in pairs(dbList) do
        if type(k)=='string' then local id=k:match('^id_(%d+)$') if id then ids[#ids+1]=tonumber(id) end end
      end
      table.sort(ids)
      for i=1,math.min(#ids,want) do
        specs[#specs+1]={htid=ids[i],figure=ids[i]}
      end
    end
  end
  table.sort(specs,function(a,b) return a.htid<b.htid end)
  peerSpecCache=specs
  return specs
end

local function heroSlotsForPeer(T)
  local u=T.responses and T.responses['user.getUser']
  local lv=tonumber(u and u.ret and u.ret.level) or 1
  if lv>=47 then return 7 end
  if lv>=25 then return 6 end
  if lv>=19 then return 5 end
  if lv>=9 then return 4 end
  return 3
end

local function dbRow(tbl,id)
  if not pcall(require,'db/'..tbl) then return nil end
  local m=_G[tbl]
  if type(m)~='table' or type(m.getDataById)~='function' then return nil end
  local ok,r=pcall(m.getDataById,tonumber(id))
  return ok and r or nil
end

-- 从真实配置解析该关卡的敌方怪物：{ {htid=,level=,pos=,name=,model=}, ... }
local function stageMonsters(baseId,suf,requestedArmy)
  local cfg=dbRow('DB_Stronghold',baseId)
  if not cfg then return nil end
  local suf2=suf or 'simple'
  local function firstArmy(value)
    return tonumber(value)or tonumber(tostring(value or ''):match('^%d+'))
  end
  local armyId=requestedArmy or firstArmy(cfg['army_ids_'..suf2])
  if not armyId or armyId<=0 then armyId=firstArmy(cfg['army_ids_simple']) end
  if not armyId or armyId<=0 then armyId=firstArmy(cfg['army_ids_normal']) end
  if not armyId or armyId<=0 then armyId=tonumber(baseId) end
  if not armyId or armyId<=0 then return nil end
  local army=dbRow('DB_Army',armyId)
  if not army then return nil end
  local groupId=tonumber(army.monster_group)
  if not groupId or groupId<=0 then return nil end
  local team=dbRow('DB_Team',groupId)
  if not team then return nil end
  local out,bosses={},{}
  for id in tostring(team.bossID or ''):gmatch('%d+')do bosses[tonumber(id)]=true end
  local slot=0
  for piece in tostring(team.monsterID or ''):gmatch('[^,]+') do
    slot=slot+1
    local monHid=tonumber(piece)
    if monHid and monHid>0 then
      local inst=dbRow('DB_Monsters',monHid)
      local htid=inst and tonumber(inst.htid) or nil
      local lv=inst and tonumber(inst.level) or 1
      local tmpl=htid and dbRow('DB_Monsters_tmpl',htid) or nil
      if htid then
        out[#out+1]={
          htid=htid, level=lv, pos=slot-1,
          name=tmpl and tmpl.name or nil,
          model=tonumber(tmpl and tmpl.model_id) or htid,
          speed=tonumber(tmpl and tmpl.speed) or 100,
          star=tonumber(tmpl and tmpl.star_lv) or 1,
          boss=bosses[monHid]or (tonumber(inst.BossID)or 0)>0,
        }
      end
    end
  end
  return out,army
end

local PvE=assert(loadfile(wpath()..'fknipirate/Resources/patch/pve_balance.lua'))()

local function buildPeer(T,baseId,suf,forceNum,requestedArmy,mode)
  pcall(installMonsterHeroes)
  local mons,army=stageMonsters(baseId,suf,requestedArmy)
  if requestedArmy then assert(mons and #mons>0,'本场部队的原始敌方阵容缺失')end
  local fallbackFigure=(pickPeerSpecs(T,1)[1] or {}).figure
  local heroes={}
  if mons and #mons>0 then
    local limit=(forceNum and forceNum>0) and forceNum or #mons
    for i=1,math.min(#mons,limit) do
      local m=mons[i]
      -- 触发一次，把怪物 id 注册进英雄表
      pcall(function() _G.DB_Heroes.getDataById(m.htid) end)
      -- 皮肤用合法英雄 id（怪物模型 id 不在皮肤表里，会崩在皮肤工具链）
      local skinFigure=(fallbackFigure and fallbackFigure>0) and fallbackFigure or 10001
      heroes[#heroes+1]={
        id=m.htid, pos=m.pos, level=m.level,
        evolve=0, rank_num=0, star=m.star or 1,
        skin=skinFigure, panel=PvE.panel(m,suf,mode), speed=m.speed,
      }
    end
    plog(string.format('真实怪物: 部队=%s 组=%s 数量=%d 首个=%s(lv%d)',
      tostring(army and army.id), tostring(army and army.monster_group), #heroes,
      tostring(mons[1].name), mons[1].level))
  else
    local spec=pickPeerSpecs(T,1)[1]
    if spec then
      heroes[1]={id=spec.htid,pos=1,level=1,evolve=0,rank_num=0,star=1,skin=spec.figure}
      plog('兜底对手: 英雄 '..tostring(spec.htid))
    end
  end
  local fig=(mons and mons[1] and mons[1].model)
  if not fig or fig<=0 then
    local spec2=pickPeerSpecs(T,1)[1]
    fig=(spec2 and spec2.figure) or 10001
  end
  local power,level=0,1
  for _,h in ipairs(heroes)do
    power=power+(h.panel and h.panel.fight_force or 0)
    level=math.max(level,h.level)
  end
  return {uname='敌方部队',fight_force=power,
    observed={pid=999000001,display_name='敌方部队',figure=fig,level=level,
      fight_force=power,ship=0,ship_level=0,heroes=heroes,bench={}}}
end

-- ---------- 原表驱动的正常主线进度 ----------
local NormalProgress=(function()
local M={}
local function copy(v)
  if type(v)~='table' then return v end
  local t={} for k,x in pairs(v)do t[k]=copy(x)end return t
end
local function cleared(state,id,difficulty)
  local p=state.zzCopy and state.zzCopy.stage and state.zzCopy.stage[tostring(id)]
  if not p then return nil end
  local d=p.difficulties and p.difficulties[tostring(difficulty)]
  if d and d.cleared then return d end
  if difficulty==1 and not p.difficulties and p.cleared then return p end
end
M.cleared=cleared
function M.record(T,copyId,baseId,star,hard)
  local cfg=dbRow('DB_Stronghold',baseId)
  if not cfg or tonumber(cfg.copy_id)~=tonumber(copyId)then
    local awake=dbRow('DB_Disillusion_copy',copyId)
    local found=false
    for id in tostring(awake and awake.bases or ''):gmatch('%d+')do
      if tonumber(id)==tonumber(baseId)then found=true;break end
    end
    if not found then return end
  end
  local d=math.max(1,math.min(3,tonumber(hard)or 1))
  local s=T.state
  s.zzCopy=s.zzCopy or {stage={}}
  s.zzCopy.stage=s.zzCopy.stage or {}
  local previous=s.zzCopy.stage[tostring(baseId)]or {}
  local old=cleared(s,baseId,d)
  previous.difficulties=previous.difficulties or {}
  if previous.cleared and previous.star and not previous.difficulties['1']then
    previous.difficulties['1']={star=previous.star,cleared=true,time=previous.time}
  end
  previous.difficulties[tostring(d)]={star=math.max(tonumber(star)or 0,tonumber(old and old.star)or 0),cleared=true,time=os.time()}
  previous.copy=tostring(copyId)
  if d==1 then previous.star=previous.difficulties['1'].star previous.cleared=true end
  s.zzCopy.stage[tostring(baseId)]=previous
  local gained=previous.difficulties[tostring(d)].star-(tonumber(old and old.star)or 0)
  if gained>0 then
    local response=s.responses['train.getTrainInfo']
    if not response then response={err='ok',ret={train_id='0',left_score='0'}}s.responses['train.getTrainInfo']=response end
    response.ret.left_score=tostring((tonumber(response.ret.left_score)or 0)+gained)
  end
  T.save()
end
function M.build(T,origin,worldId)
  local state=T.state
  local user=state.responses['user.getUser'].ret
  local out=copy(origin or {})
  out.copy_list={}
  local lastWorld
  for _,world in ipairs({10000,10001})do
    local worldCfg=DB_World.getDataById(world)
    for id in tostring(worldCfg.normal_id):gmatch('%d+')do
      local cfg=DB_Copy.getDataById(tonumber(id))
      local open=(not cfg.pre_baseid or cleared(state,cfg.pre_baseid,1))
        and tonumber(user.level)>=(tonumber(cfg.limit_level)or 1)
      if open then
        lastWorld=world
        if not worldId or tonumber(worldId)==world then
          local old=origin and origin.copy_list and origin.copy_list[id]
          local chapter=copy(old or {})
          chapter.copy_id=id chapter.uid=tostring(user.uid or '0') chapter.score='0'
          chapter.last_rfr_time=tostring(os.time())..'.000000'
          chapter.va_copy_info={baselv_info={},box_info={},progress={}}
          local bases=chapter.va_copy_info.baselv_info
          local claims=state.localCopyClaims or {}
          chapter.prized_num='0'
          local ids={}
          for i=1,30 do if cfg['baseid_'..i]then ids[#ids+1]=tonumber(cfg['baseid_'..i])end end
          local normalComplete=true
          for _,bid in ipairs(ids)do if not cleared(state,bid,1)then normalComplete=false break end end
          for difficulty,suffix in ipairs({'simple','normal','hard'})do
            local ready=difficulty==1 or normalComplete
            if difficulty==3 then
              for _,bid in ipairs(ids)do
                local b=DB_Stronghold.getDataById(bid)
                if b.army_ids_normal and not cleared(state,bid,2)then ready=false break end
              end
            end
            local previous=true
            local box={}
            local prefix='normal:'..id..':'..difficulty..':'
            for i=1,3 do if claims[prefix..'star:'..i]then
              box[tostring(i)]='1'
              if difficulty==1 then chapter.prized_num=tostring(tonumber(chapter.prized_num)+2^(i-1))end
            end end
            chapter.va_copy_info.box_info[tostring(difficulty)]={star_box=box}
            for _,bid in ipairs(ids)do
              local b=DB_Stronghold.getDataById(bid)
              if b['army_ids_'..suffix]then
                local done=cleared(state,bid,difficulty)
                if done or (ready and previous)then
                  bases[tostring(bid)]=bases[tostring(bid)]or {}
                  bases[tostring(bid)][tostring(difficulty)]={status=done and '3' or '2',score=tostring(done and done.star or 0),boxstatus=claims[prefix..'pass:'..bid]and '1'or '0'}
                  if difficulty==1 then chapter.score=tostring(tonumber(chapter.score)+(tonumber(done and done.star)or 0))end
                end
                previous=done~=nil
              end
            end
          end
          out.copy_list[id]=chapter
        end
      end
    end
  end
  out.world_id=tostring(worldId or lastWorld or 10000)
  return out
end
return M

end)()
local function recordClear(T,copyId,baseId,star,hard)
  return NormalProgress.record(T,copyId,baseId,star,hard)
end

-- DataCache 的几个 setter 对 nil 不健壮，统一兜底成 0
local dcFixed
local function installDcFix()
  if dcFixed then return end
  local dc=_G.DataCache
  if type(dc)~='table' then return end
  if type(dc.setSweepCoolTime)=='function' then
    local real=dc.setSweepCoolTime
    dc.setSweepCoolTime=function(v) return real(tonumber(v) or 0) end
  end
  if type(dc.setClearSweepNum)=='function' then
    local real=dc.setClearSweepNum
    dc.setClearSweepNum=function(v) return real(tonumber(v) or 0) end
  end
  -- 精英副本数据可能缺 va_copy_info，客户端会直接索引导致崩溃
  if type(dc.setEliteCopyData)=='function' then
    local real=dc.setEliteCopyData
    dc.setEliteCopyData=function(d)
      if type(d)=='table' then
        if type(d.va_copy_info)~='table' then d.va_copy_info={} end
        if type(d.va_copy_info.progress)~='table' then d.va_copy_info.progress={} end
        if type(d.va_copy_info.baselv_info)~='table' then d.va_copy_info.baselv_info={} end
        if type(d.va_copy_info.box_info)~='table' then d.va_copy_info.box_info={} end
      end
      return real(d)
    end
    plog('已让 setEliteCopyData 容错')
  end
  dcFixed=true
end

-- 按等级允许的上阵位裁剪阵容，避免出现超过解锁位的英雄
-- 【原表驱动】DB_Formation 行 1 的 openNumByLv 就是权威解锁表：
--   "1|2,5|3,13|4,19|5,27|6"  =  等级|上阵位数量
-- 之前硬编码成 3/4/5/6（1 级给 3 个）是错的：客户端 1 级只开 2 个位，
-- 我们却打包 3 个单位 → 客户端报 `未发现目标显示数据:<hid>`。
local function slotsForLevel(lv)
  lv=tonumber(lv) or 1
  local n
  pcall(function()
    if pcall(require,'db/DB_Formation') then
      local db=_G.DB_Formation
      local row=db and db.getDataById and db.getDataById(1)
      local s=row and tostring(row.openNumByLv or '')
      for pair in s:gmatch('[^,]+') do
        local need,cnt=pair:match('^(%d+)|(%d+)$')
        need=tonumber(need) cnt=tonumber(cnt)
        if need and cnt and lv>=need then n=cnt end
      end
    end
  end)
  if n and n>0 then return n end
  -- 原表读不到时的兜底（与上面同一份数据）
  if lv>=27 then return 6 end
  if lv>=19 then return 5 end
  if lv>=13 then return 4 end
  if lv>=5 then return 3 end
  return 2
end

local function withTrimmedFormation(T,fn,forceCount,zeroBased)
  local fmt=T.responses and T.responses['formation.getFormation']
  local saved
  if type(fmt)=='table' and type(fmt.ret)=='table' then
    local u=T.responses['user.getUser']
    local lv=tonumber(u and u.ret and u.ret.level) or 1
    local n=slotsForLevel(lv)
    if lv>=50 then n=99 end
    if forceCount and forceCount>0 and forceCount<n then n=forceCount end
    saved=deepcopy(fmt.ret)
    local all={}
    for k,v in pairs(saved) do
      local kk=tonumber(k)
      if kk and v~=nil and tostring(v)~='0' and tostring(v)~='' then
        all[#all+1]={idx=kk,val=v}
      end
    end
    table.sort(all,function(a,b) return a.idx<b.idx end)
    local kept={}
    local cnt=0
    for i=1,#all do
      if cnt>=n then break end
      cnt=cnt+1
      local key=zeroBased and tostring(cnt-1) or tostring(cnt)
      kept[key]=all[i].val
    end
    if cnt==0 then
      -- 新号阵容为空：自动上阵第一个拥有的英雄
      local hs=T.responses and T.responses['hero.getAllHeroes']
      if type(hs)=='table' and type(hs.ret)=='table' then
        local best
        for hid,h in pairs(hs.ret) do
          if type(h)=='table' then
            local lv2=tonumber(h.level) or 1
            if not best or lv2>(best.lv or 0) then best={hid=tostring(hid),lv=lv2} end
          end
        end
        if best then
          kept['1']=best.hid
          cnt=1
          pcall(rlog,'TRIM auto-deploy hero='..best.hid)
        end
      end
    end
    if cnt>0 then
      fmt.ret=kept
      pcall(rlog,string.format('TRIM kept=%d zero=%s',cnt,tostring(zeroBased)))
    else
      pcall(rlog,'TRIM empty-and-no-hero')
    end
  end
  local ok,a,b=pcall(fn)
  if saved and type(fmt)=='table' then fmt.ret=saved end
  if not ok then return false,tostring(a) end
  return true,a,b
end

-- 把怪物模板(DB_Monsters_tmpl)挂进英雄表(DB_Heroes)，让客户端和本地引擎都能解析怪物 id
local monsterInjected
local function installMonsterHeroes()
  if monsterInjected then return end
  local H=_G.DB_Heroes
  if type(H)~='table' or type(H.getDataById)~='function' then return end
  local realGet=H.getDataById
  H.getDataById=function(id)
    local ok,rowValue=pcall(realGet,id)
    if ok and rowValue then return rowValue end
    local mid=tonumber(id)
    if not mid or mid<=0 then return rowValue end
    local mt=_G.DB_Monsters_tmpl
    if type(mt)~='table' or type(mt.getDataById)~='function' then return rowValue end
    local ok2,t=pcall(mt.getDataById,mid)
    if not (ok2 and type(t)=='table') then return rowValue end
    local synth={
      id=mid,
      name=t.name or ('怪物'..mid),
      quality=tonumber(t.heroQuality) or 1,
      potential=tonumber(t.potential) or 1,
      star_lv=tonumber(t.star_lv) or 1,
      speed=tonumber(t.speed) or 100,
      normal_attack=tonumber(t.normal_attack) or 1,
      rage_skill_attack=tonumber(t.rage_skill_attack) or 1,
      dead_skill_id=tonumber(t.dead_skill_id) or 0,
      base_hp=1200,
      base_physical_attack=120,
      base_magic_attack=120,
      base_physical_defend=60,
      base_magic_defend=60,
      head_icon_id=t.head_icon_id,
      body_img_id=t.body_img_id,
      halflen_img_id=t.halflen_img_id,
      model_id=t.model_id,
      awake_id='',
      grow_awake_id='',
      rank_awake_id='',
    }
    if type(H.Heroes)=='table' then H.Heroes['id_'..mid]=synth end
    return synth
  end
  monsterInjected=true
  -- 皮肤表同样需要怪物（否则 DB_Hero_skin not found <模型id> 直接崩）
  local S=_G.DB_Hero_skin
  if type(S)=='table' and type(S.getDataById)=='function' and not S.__zzMonster then
    local realSkin=S.getDataById
    S.getDataById=function(id)
      local ok,rowValue=pcall(realSkin,id)
      if ok and rowValue then return rowValue end
      local mid=tonumber(id)
      if not mid or mid<=0 then return rowValue end
      local mt=_G.DB_Monsters_tmpl
      if type(mt)~='table' or type(mt.getDataById)~='function' then return rowValue end
      local ok2,t=pcall(mt.getDataById,mid)
      if not (ok2 and type(t)=='table') then return rowValue end
      local synth={
        id=mid,
        quality=tonumber(t.heroQuality) or 1,
        head_icon_id=t.head_icon_id,
        body_img_id=t.body_img_id,
        halflen_img_id=t.halflen_img_id,
        model_id=t.model_id,
        name=t.name,
      }
      if type(S.Hero_skin)=='table' then S.Hero_skin['id_'..mid]=synth end
      return synth
    end
    S.__zzMonster=true
    plog('已把怪物表挂进皮肤表')
  end
  plog('已把怪物表挂进英雄表')
end

-- 在 DataCache 模块"加载那一刻"就接管，避免它先用坏数据
do
  local key='script/model/DataCache'
  local real=package.preload[key]
  if real then
    package.preload[key]=function(...)
      local mod=real(...)
      pcall(function()
        if type(mod)~='table' then return end
        if type(mod.setEliteCopyData)=='function' then
          local f=mod.setEliteCopyData
          mod.setEliteCopyData=function(d)
            if type(d)=='table' then
              if type(d.va_copy_info)~='table' then d.va_copy_info={} end
              if type(d.va_copy_info.progress)~='table' then d.va_copy_info.progress={} end
              if type(d.va_copy_info.baselv_info)~='table' then d.va_copy_info.baselv_info={} end
              if type(d.va_copy_info.box_info)~='table' then d.va_copy_info.box_info={} end
            end
            return f(d)
          end
        end
      end)
      return mod
    end
  end
end

local selfTestDone=false
local bootTime=os.time()
local function runSelfTest(T,forceRun)
  if selfTestDone then return end
  if not forceRun and os.time()-bootTime < 5 then return end
  local path=wpath()..'zz-trigger.txt'
  local f=io.open(path,'r')
  if not f then
    if forceRun then pcall(rlog,'SELFTEST 无触发器文件') end
    return
  end
  selfTestDone=true
  local body=f:read('*a') or ''
  f:close()
  os.remove(path)
  for line in body:gmatch('[^;\n]+') do
    local rpc=line:match('^%s*([%w%._]+)')
    if rpc then
      local rest=line:match('|(.*)$')
      local vals={plain=true}
      if rest then
        for piece in rest:gmatch('[^,]+') do
          local num=tonumber(piece)
          vals[#vals+1]=num or piece
        end
      end
      local h=T.handlers[rpc]
      plog('SELFTEST 调用 '..rpc..' handler='..type(h))
      if type(h)=='function' then
        local ok,res=pcall(h,vals)
        if ok and type(res)=='table' then
          plog('SELFTEST OK '..rpc..' err='..tostring(res.err)..
            ' fightRet='..tostring(type(res.ret)=='table' and type(res.ret.fightRet) or '-'))
        else
          plog('SELFTEST 失败 '..rpc..': '..tostring(res):sub(1,160))
        end
      end
    end
  end
end

-- ZZ_DROP 已在文件头部 buildReward 之前加载

local function parseRewardAny(rw)
  local items={}
  local function add(tid,num)
    tid=tonumber(tid); num=tonumber(num) or 1
    if tid and tid>0 then
      items[#items+1]={item_id=tostring(tid),item_template_id=tostring(tid),item_num=tostring(num)}
    end
  end
  if type(rw)=='table' then
    -- 扁平三元组：{类型, 道具id, 数量}
    if tonumber(rw[1]) and tonumber(rw[2]) and tonumber(rw[3]) and type(rw[4])~='table' then
      add(rw[2],rw[3])
      return items
    end
    for _,e in ipairs(rw) do
      if type(e)=='table' then
        -- {类型, id, 数量}：除货币(1银币/3金币)外一律视为道具
        if tonumber(e[1]) and tonumber(e[2]) and tonumber(e[3]) then
          if tonumber(e[1])~=1 and tonumber(e[1])~=3 then add(e[2],e[3]) end
        else
          add(e.item_id or e[1], e.item_num or e.num or e[2])
        end
      elseif type(e)=='string' then
        local a,b=e:match('(%-?%d+)[|,:](%-?%d+)')
        if a then add(a,b) end
      end
    end
  elseif type(rw)=='string' then
    for ty,mid,num in rw:gmatch('(%-?%d+)[|,:](%-?%d+)[|,:](%-?%d+)') do
      if tonumber(mid)~=0 then add(mid,num) end
    end
  end
  return items
end

local function parseRewardCurrency(rw)
  local silver,gold=0,0
  local function take(ty,mid,num)
    ty=tonumber(ty); mid=tonumber(mid); num=tonumber(num) or 0
    if not ty then return end
    if mid==0 then
      if ty==1 then silver=silver+num
      elseif ty==3 then gold=gold+num end
    end
  end
  if type(rw)=='table' then
    if tonumber(rw[1]) and tonumber(rw[2]) and tonumber(rw[3]) then take(rw[1],rw[2],rw[3]) end
    for _,e in ipairs(rw) do
      if type(e)=='table' and tonumber(e[1]) and tonumber(e[2]) and tonumber(e[3]) then
        take(e[1],e[2],e[3])
      end
    end
  elseif type(rw)=='string' then
    for ty,mid,num in rw:gmatch('(%-?%d+)[|,:](%-?%d+)[|,:](%-?%d+)') do take(ty,mid,num) end
  end
  return silver,gold
end

-- Repair legacy clear-save replies before the native login callbacks see them.
local function normalizeLoginReplies(responses)
  local changed=0
  local function ret(name)
    local reply=responses[name]
    if type(reply)=='table' and (not reply.err or reply.err=='ok') and type(reply.ret)=='table' then
      return reply.ret
    end
  end
  local function fill(t,k,value)
    if t[k]==nil then t[k]=value changed=changed+1 end
  end

  -- The decoration map contains equipped items only; an empty slot is absent, not DB id 0.
  for _,albums in pairs(ret('decoration.getInfo') or {}) do
    if type(albums)=='table' then
      for _,slots in pairs(albums) do
        if type(slots)=='table' then
          for slot,id in pairs(slots) do
            if id==0 or id=='0' then slots[slot]=nil changed=changed+1 end
          end
        end
      end
    end
  end

  -- Use the same empty culture state/default selection count as original/cultivation.
  local culture=ret('hero.getFosterInfo')
  if culture then
    fill(culture,'heroes',{})
    fill(culture,'times','1')
  end
  -- Original growth7 uses empty slot maps and upgrades from charge level 0.
  local assist=ret('assistanceskill.getInfo')
  if assist then
    fill(assist,'arrpos',{})
    fill(assist,'arrlinpos',{})
    fill(assist,'charge_energy',{})
    if type(assist.charge_energy)=='table' then
      fill(assist.charge_energy,'charge_level','0')
      fill(assist.charge_energy,'charge_advance','0')
    end
  end
  return changed
end

wrap('original/transport',function(T)
  local init=T.initialize
  T.initialize=function(...)
    local a,b=init(...)
    _G.PATCH_T=T
    if not a or T.__bootV11Installed then return a,b end
    do
      local count=normalizeLoginReplies(T.responses)
      if count>0 then plog('LOGIN_STATE repaired '..count..' invalid slots / missing fields')end
    end
    -- 仅补回原始响应中已有的背包格子配置，不修改任何物品或资源数量。
    pcall(function()
      local f=assert(io.open(wpath()..'original-responses.json','r'))
      local source=require('cjson').decode(f:read('*a'))f:close()
      local template=assert(source['bag.bagInfo']).ret
      local bag=T.responses['bag.bagInfo'].ret
      local count=0
      for _,key in ipairs({'gridStart','gridMaxNum'})do
        bag[key]=bag[key]or {}
        for kind,value in pairs(template[key]or {})do
          if bag[key][kind]==nil then bag[key][kind]=value count=count+1 end
        end
      end
      if count>0 then T.save()plog('恢复背包格子配置 '..count..' 项（原始响应）')end
    end)
    -- 便于热调试/验收脚本做只读核对（上阵位、等级曲线）
    T.slotsForLevel=slotsForLevel
    -- 取本账号**捕获的真实服务端响应**（深拷贝）。修复"我手写的返回结构缺字段导致
    -- 客户端 pairs(nil)"的正确做法：以真实响应为骨架，只覆盖动态字段，不靠猜。
    local function capturedRet(T,key)
      local src=nil
      pcall(function() src=T.state and T.state.responses and T.state.responses[key] end)
      if type(src)~='table' then
        pcall(function() src=T.responses and T.responses[key] end)
      end
      if type(src)=='table' and type(src.ret)=='table' then return deepcopy(src.ret) end
      return nil
    end

    -- 【源文件补丁】mod 每次启动会把 offline-runtime 的 original-*.lua 从 APK 重新解出来，
    -- 但那份文件是**按需 dofile 读取**的（original-dev.lua 里 `dofile(root..'original-X.lua')`）。
    -- 所以我们在 boot 阶段（早于任何面板打开）把要修的那几个文件就地重写一次，
    -- 之后 dofile 读到的就是修好的版本。标记已写入则跳过，做到幂等。
    pcall(function()
      local p=wpath()..'original-MainFormation.lua'
      local f=io.open(p,'r')
      if not f then plog('MainFormation 源文件不存在，跳过补丁') return end
      local t=f:read('*a') or ''
      f:close()
      if t:find('[bootpatch] mainpet guard',1,true) then return end
      local key='pageLayer.BTN_HERO:setPositionType'
      local i=t:find(key,1,true)
      if not i then plog('MainFormation 补丁未命中（代码已变）') return end
      local guard='if not pageLayer then return end -- [bootpatch] mainpet guard\r\n\t'
      t=t:sub(1,i-1)..guard..t:sub(i)
      local o=io.open(p,'w')
      if o then o:write(t) o:close() plog('已就地写入 MainFormation 补丁（mainpet guard）') end
    end)
    -- I1b：在"我注册任何 handler 之前"快照原 mod 已有的 handler 名。
    -- 之后与 handlers-src.txt 交叉，即可精确列出"被我覆盖"的接口（不靠猜、不靠名单差集）。
    pcall(function()
      local ks,n={},0
      for k in pairs(T.handlers) do n=n+1 ks[#ks+1]=k end
      table.sort(ks)
      local f=io.open(wpath()..'handlers-pre.txt','w')
      if f then
        f:write(string.format('# 原 mod 在 boot 介入前的 handler 数 = %d\n',n))
        f:write(table.concat(ks,'\n')..'\n')
        f:close()
      end
      plog('I1b 原 mod handler 快照 = '..n)
      -- 保存原 mod 每个 handler 的函数引用，配合热指令 `restore:接口名` 可秒级切回原实现
      T.__origHandlers={}
      for k,v in pairs(T.handlers) do T.__origHandlers[k]=v end
    end)
    if not a then return a,b end

    local net=_G.Network
    if net and type(net.rpc)=='function' and not net.__patchWrapped then
      local realRpc=net.rpc
      net.rpc=function(cb,flag,rpc,args)
        pcall(rlog,'RPC '..tostring(rpc))
        pcall(runSelfTest,T)
        if cb and (rpc=='ncopy.sweep' or rpc=='ncopy.doBattle' or rpc=='ncopy.fetchStarBoxReward'
                   or rpc=='ncopy.fetchPassBoxReward') then
          local wrapped=function(f,d,ok)
            local asked={}
            if type(d)=='table' and type(d.ret)=='table' then
              local real=d.ret
              d.ret=setmetatable({},{
                __index=function(_,k)
                  asked[#asked+1]=tostring(k)
                  local v=real[k]
                  if type(v)=='table' then return v end
                  return v
                end,
              })
              for k,v in pairs(real) do rawset(d.ret,k,v) end
            end
            local r1,r2=cb(f,d,ok)
            pcall(rlog, tostring(rpc)..' 客户端读取字段: '..#asked..' -> '..table.concat(asked,','))
            return r1,r2
          end
          return realRpc(wrapped,flag,rpc,args)
        end
        return realRpc(cb,flag,rpc,args)
      end
      net.__patchWrapped=true
    end

    -- 经验记账：把战斗经验累加进玩家，按 DB_Level_up_exp 升级
    -- 【等级上限锁死 70】：无论存档里 max_level 写多少，这里硬顶 70。
    -- 到 70 后不再涨级、经验也不再累积（与原 mod persistExp 的行为一致）。
    local LEVEL_CAP=70
    local function addExp(T,amount)
      amount=tonumber(amount) or 0
      pcall(rlog,'ADDEXP_CALL amount='..tostring(amount))
      if amount<=0 then return end
      local ok,err=pcall(function()
        local st=T.state
        local resp=st.responses['user.getUser']
        assert(type(resp)=='table','user.getUser 缺失')
        local u=resp.ret
        assert(type(u)=='table','user.getUser.ret 缺失')
        local lv=tonumber(u.level) or 1
        local cap=math.min(tonumber(u.max_level) or LEVEL_CAP, LEVEL_CAP)
        -- 存档里 max_level 统一写 70，客户端才会按 70 级封顶显示
        if tonumber(u.max_level)~=LEVEL_CAP then u.max_level=tostring(LEVEL_CAP) end
        if lv>cap then lv=cap end
        if lv>=cap then
          u.level=tostring(cap)
          u.exp='0'
          if u.exp_num~=nil then u.exp_num='0' end
          pcall(function() T.save() end)
          pcall(rlog,string.format('EXP+%d 已达上限 lv=%d，经验不再累积',amount,cap))
          return
        end
        local exp=(tonumber(u.exp) or 0)+amount
        local guard=0
        while guard<300 and lv<cap do
          guard=guard+1
          -- DB_Level_up_exp: keys = {id,name,lv_1,lv_2,...}
          -- 语义已由客户端显示反推确认：**lv_K = 升到 K 级所需经验**。
          -- 证据：玩家 5 级、exp=14 时，客户端显示 14/75，而 lv_6=75 → need = lv_(lv+1)。
          -- 这也解释了 lv_1=0（升到 1 级本来不需要经验）。
          local row=dbRow('DB_Level_up_exp',2) or dbRow('DB_Level_up_exp',1)
          local need=nil
          if row then need=tonumber(row['lv_'..(lv+1)]) end
          if need==nil or need<=0 then break end
          if exp>=need then exp=exp-need; lv=lv+1 else break end
        end
        if lv>=cap then lv=cap; exp=0 end
        u.level=tostring(lv)
        u.exp=tostring(exp)
        if u.exp_num~=nil then u.exp_num=tostring(exp) end
        pcall(function() T.save() end)
        pcall(rlog,string.format('EXP+%d -> lv=%d exp=%d（上限 %d）',amount,lv,exp,cap))
      end)
      if not ok then pcall(rlog,'ADDEXP_ERR '..tostring(err)) end
    end

    T.handlers['ncopy.enterBaseLevel']=function(args)
      local copyId,baseId,hard=argN(args,1,0),argN(args,2,0),argN(args,3,1)
      pcall(rlog,string.format('ENTER copy=%s base=%s hard=%s',tostring(copyId),tostring(baseId),tostring(hard)))
      T.lastEnter={copyId=copyId,baseId=baseId,hard=hard}
      return {err='ok',ret={}}
    end

    -- 客户端显示层容错：教程剧情里客户端只登记 2 个显示位，而我方阵容有 6 人，
    -- BattleObjectData:linkDisplay 会对第 3 个单位 assert 失败
    -- （`team:1postion hero:2 not found`）。战斗本身照常完成，只是显示层抛错中断了通知链。
    -- 这里只包一层 pcall（不伪造任何卡牌数据），保证渲染通知链不被打断，并记一次日志。
    local function installLinkDisplayShim()
      if _G.ZZ_LD_SHIM then return true end
      -- cocos 的 class() 会把方法放在 类表 / 元表 / __index 表 三种位置，逐个查
      local function tryTable(t,fname,frag)
        if type(t)~='table' then return nil end
        local f=t[fname]
        if type(f)=='function' then
          local ok,info=pcall(debug.getinfo,f,'S')
          if ok and info and info.short_src and info.short_src:find(frag,1,true) then return t,f end
        end
        return nil
      end
      local function findBySource(frag,fname)
        -- 客户端战斗类是挂在 _G 上的全局类表（实测 _G.BattleObjectData.linkDisplay 存在，
        -- 而 package.loaded 里没有），所以先查 _G 再扫 package.loaded。
        local g=_G[frag]
        local h,f=tryTable(g,fname,frag)
        if h then return h,f end
        for _,mod in pairs(package.loaded) do
          if type(mod)=='table' then
            local h,f=tryTable(mod,fname,frag)
            if h then return h,f end
            local mt=getmetatable(mod)
            h,f=tryTable(mt,fname,frag)
            if h then return h,f end
            if type(mt)=='table' then
              h,f=tryTable(mt.__index,fname,frag)
              if h then return h,f end
            end
            if type(mod.__index)=='table' then
              h,f=tryTable(mod.__index,fname,frag)
              if h then return h,f end
            end
          end
        end
        return nil
      end
      local holder,fn=findBySource('BattleObjectData','linkDisplay')
      if type(fn)~='function' then
        pcall(rlog,'LINK_DISPLAY 未找到（客户端类结构可能更深）')
        return false
      end
      _G.ZZ_LD_SHIM=true
      holder.linkDisplay=function(self,...)
        local ok,err=pcall(fn,self,...)
        if not ok then
          _G.ZZ_LD_ERR=(_G.ZZ_LD_ERR or 0)+1
          if _G.ZZ_LD_ERR<=5 then
            pcall(rlog,'LINK_DISPLAY 已容错 #'.._G.ZZ_LD_ERR..' '..tostring(err):sub(1,140))
          end
        end
        return nil
      end
      pcall(rlog,'LINK_DISPLAY 容错已安装')
      return true
    end

    local function copyBattle(args,mode)
      local copyId,baseId,hard=argN(args,1,0),argN(args,2,0),argN(args,3,1)
      -- 【已废弃】这里原来 `pcall(installLinkDisplayShim)`，已移除，不要加回来：
      -- 加了 pcall 容错后客户端拿不到显示数据，战斗会卡在「回合 1/30」永远不动；
      -- 不加时客户端自己的 ORIGINAL_ERROR 会接住异常，战斗照常播完、结算正常。
      -- 结论：那个"容错"本身就是卡死的原因（2026-11-29 实测）。
      -- 引导战斗会传 0,0，回退到进入关卡时记录的值
      if (tonumber(copyId) or 0)==0 and (tonumber(baseId) or 0)==0 and T.lastEnter then
        copyId=T.lastEnter.copyId or copyId
        baseId=T.lastEnter.baseId or baseId
        hard=T.lastEnter.hard or hard
        pcall(rlog,string.format('DO_BATTLE 回退 enter copy=%s base=%s',tostring(copyId),tostring(baseId)))
      end
      -- 冷启动时客户端直接发 doBattle(0,0)（新手引导第一战就是这样），此时没有任何
      -- enterBaseLevel 记录。之前会退化成 base=0 + 兜底对手 → 赢了也不给经验，1 级永远升不动。
      -- 这里回退到首张主线关卡 1-1001，保证引导首战也走真实怪物与真实奖励。
      if (tonumber(copyId) or 0)==0 and (tonumber(baseId) or 0)==0 then
        copyId=1; baseId=1001
        pcall(rlog,'DO_BATTLE 冷启动无 enter 记录，回退到首图 copy=1 base=1001')
      end
      local suf=diffSuffix(hard)
      local waveCfg=stageCfg(baseId)
      if not waveCfg then return {err='local_copy_config_missing',notice='关卡配置缺失'}end
      local requestedArmy=tonumber(argN(args,4,0))or 0
      local armies={}for id in tostring(waveCfg['army_ids_'..suf]or ''):gmatch('%d+')do armies[#armies+1]=tonumber(id)end
      local finalWave=requestedArmy==0 or requestedArmy==armies[#armies]
      if requestedArmy>0 then
        local found=false for _,id in ipairs(armies)do if id==requestedArmy then found=true break end end
        if not found then return {err='local_copy_army_mismatch',notice='部队不属于当前关卡难度'}end
      end
      local attempt=T.lastEnter
      if not attempt or tonumber(attempt.copyId)~=tonumber(copyId)or tonumber(attempt.baseId)~=tonumber(baseId)or tonumber(attempt.hard)~=tonumber(hard)or attempt.completed then
        attempt={copyId=copyId,baseId=baseId,hard=hard}T.lastEnter=attempt
      end
      local needEnergy=assert(tonumber(waveCfg['cost_energy_'..suf]),'缺少关卡体力配置')
      local user=T.state.responses['user.getUser'].ret
      if not attempt.energyPaid and (tonumber(user.execution)or 0)<needEnergy then return {err='execution',ret='execution',notice='体力不足'}end

      pcall(rlog,string.format('DO_BATTLE copy=%s base=%s hard=%s suf=%s',tostring(copyId),tostring(baseId),tostring(hard),suf))
      -- 仪器 I4：追溯 base 的真实来源（谁触发的、进入关卡记了什么、客户端原始入参）
      pcall(function()
        local le=T.lastEnter
        local leTxt=le and (tostring(le.copyId)..'/'..tostring(le.baseId)..'/hard'..tostring(le.hard)) or 'nil'
        local raw={}
        if type(args)=='table' then
          local n=0
          for k,v in pairs(args) do
            n=n+1
            if n>12 then break end
            raw[#raw+1]=tostring(k)..'='..tostring(v)
          end
        else
          raw[1]='args:'..type(args)
        end
        table.sort(raw)
        plog(string.format('I4 触发=%s lastEnter=%s 原始入参[%s]',
          tostring(_G.ZZ_TRIGGER_RPC), leTxt, table.concat(raw,' ')))
      end)

      local forceCount=nil
      -- 【历史】曾对教程首战强制打包 1 人（认为客户端剧情队伍只有路飞），
      -- 实测反而让战斗记录缺回合数据、客户端卡在「回合 0/1」。已撤掉，交给上阵位逻辑决定。

      if copyId then pcall(rlog,'PLAYER_SLOTS force='..tostring(forceCount)) end
      local enemyNum=nil

      local zeroBased=false
      -- 【已试过】新手引导首战改 0 基打包（想消除 `team:1postion hero:0 not found`）：
      -- 实测报错从 `hero:0` 变成 `hero:-1`，说明客户端永远按"比我们最小下标再小 1"去找，
      -- 换基准解决不了。已回退成默认 1 基。结论：这是客户端剧情战自己的映射问题，
      -- 需要读客户端 BattleTeamData 才能改，不在本工程范围内。

      local ok,packed,won=withTrimmedFormation(T,function()
        return T.routeFight261(1,buildPeer(T,baseId,suf,enemyNum,requestedArmy>0 and requestedArmy or nil,{kind=mode,tutorial=tonumber(baseId)==1001 and suf=='simple' and mode=='normal'}))
      end,forceCount,zeroBased)
      if not (ok and type(packed)=='string' and #packed>0) then
        plog('train 失败: '..tostring(packed):sub(1,140))
        return {err='local_copy_battle_failed',notice='战斗生成失败'}
      end

      pcall(function()
        local f=io.open(wpath()..'zz-fight.txt','w')
        if f then f:write(packed); f:close() end
      end)
      if not attempt.energyPaid then
        user.execution=tostring((tonumber(user.execution)or 0)-needEnergy)
        attempt.energyPaid=true T.save()
      end
      local cfg=stageCfg(baseId)
      local curLv=1
      pcall(function()
        local u=T.state.responses['user.getUser'].ret
        curLv=tonumber(u.level) or 1
      end)
      local reward=buildReward(cfg,suf,curLv)
      if not (won and finalWave)then reward={exp='0',silver='0',soul='0',item={},hero={}}end
      local star=(won and finalWave)and 3 or 0
      plog(string.format('战斗完成 base=%s suf=%s exp=%s coin=%s drops=%d won=%s',
        tostring(baseId),suf,tostring(reward.exp),tostring(reward.silver),#reward.item,tostring(won)))

      plog('MARK_WONCTRL won='..tostring(won))
      if won and finalWave then
        plog('MARK_WIN_ENTER')
        local expArg=tonumber(reward.exp) or 0
        plog('MARK_BEFORE_ADDEXP expArg='..tostring(expArg))
        pcall(addExp,T,expArg)
        plog('MARK_AFTER_ADDEXP')
        local ok2,err2=pcall(recordClear,T,copyId,baseId,star,hard)
        if not ok2 then plog('记录进度失败: '..tostring(err2)) end
        -- 【关键修复】战斗胜利后必须真的把银币和掉落物写进存档。
        -- 之前只加了经验，银币/掉落只放在返回体里 → 玩家打完永远拿不到材料，
        -- 背包一直是 0，导致装备/养成全部无从谈起（实测：drops=6 但 bag props = 0）。
        pcall(function()
          local st=T.state
          local u=st.responses['user.getUser'].ret
          local silver=tonumber(reward.silver) or 0
          if silver>0 then
            u.silver_num=tostring((tonumber(u.silver_num) or 0)+silver)
          end
          local items=reward.item or {}
          local changes={}
          if #items>0 then
            local X=require('original/exchanges')
            for _,it in ipairs(items) do
              local okx,errx=pcall(X.apply,st,{{7,tonumber(it.item_id),tonumber(it.item_num)}},1,changes)
              if not okx then
                pcall(rlog,'DROP_APPLY_ERR tid='..tostring(it.item_id)..' '..tostring(errx):sub(1,120))
              end
            end
          end
          T.save()
          if next(changes) then T.queueBagPush(changes) end
          pcall(rlog,string.format('DO_BATTLE 结算入账 silver=%d items=%d',silver,#items))
        end)
      end

      attempt.completed=finalWave or not won
      attempt.lastArmy=requestedArmy
      local normal={}
      -- 主线进度回写只对主线副本执行：精英副本的 copyId 不在 DB_Copy 里，
      -- 无脑取 world_id 会抛 Copy not found（客户端设计上精英只查 DB_Elitecopy）。
      local normalRow=nil
      pcall(function()
        if pcall(require,'db/DB_Copy')and type(_G.DB_Copy)=='table'
          and type(_G.DB_Copy.getDataById)=='function' then
          local ok2,row=pcall(_G.DB_Copy.getDataById,tonumber(copyId))
          if ok2 then normalRow=row end
        end
      end)
      if won and finalWave and T.__normalProgress and type(normalRow)=='table' then
        local origin=T.responses['ncopy.getLastWorldInfo']
        local world=normalRow.world_id
        local built=T.__normalProgress.build(T,origin and origin.ret,world)
        normal=built.copy_list
        for _,name in ipairs({'ncopy.getLastWorldInfo','ncopy.getCopyListByWorld'})do
          T.responses[name]=T.responses[name]or {err='ok'}T.responses[name].ret=deepcopy(built)
        end
        T.save()
      end
      local ret={
        stage_complete=attempt.completed,
        army_id=tostring(requestedArmy),
        fightRet=packed,
        err='ok',
        appraisal=won and 'SSS' or 'F',
        cd='0',
        getscore=tostring(star),
        reward=reward,
        extra_reward={},
        totalDamage='0',
        hunter='0',
        newcopyorbase={normal=normal,getscore=star,copy_id=tostring(copyId),baseid=tostring(baseId),star=tostring(star)},
        brid=tostring(os.time()%900000+100000),
        cur_drop_item=reward.item,
      }
      return {err='ok',ret=ret}
    end

    T.handlers['ncopy.doBattle']=function(args)return copyBattle(args,'normal')end

    -- 新手引导步骤上报：客户端只关心"成功"，本地直接放行
    T.handlers['user.reportFrontStep']=function(args)
      pcall(rlog,'REPORT_FRONT_STEP')
      return {err='ok',ret={}}
    end

    -- 探针：enterBaseLevel 的返回，客户端到底读哪些字段（用于自己建敌方队伍）
    pcall(function()
      local proxy=_G.BattleDataProxy
      if type(proxy)~='table' or type(proxy.handleEnterBattleLevelCallback)~='function' then
        plog('handleEnterBattleLevelCallback 不可用: '..type(proxy))
        return
      end
      if proxy.__zzEnter then return end
      local real=proxy.handleEnterBattleLevelCallback
      proxy.handleEnterBattleLevelCallback=function(flag,dictData,bRet)
        local asked={}
        local dd=dictData
        if type(dictData)=='table' and type(dictData.ret)=='table' then
          local realRet=dictData.ret
          local rt=setmetatable({},{
            __index=function(_,k) asked[#asked+1]=tostring(k) return nil end,
          })
          for k,v in pairs(realRet) do rawset(rt,k,v) end
          dd={}
          for k,v in pairs(dictData) do dd[k]=v end
          dd.ret=rt
        end
        local ok,err=pcall(real,flag,dd,bRet)
        plog('ENTER回调 ok='..tostring(ok)..' 读取字段: '..
          (#asked>0 and table.concat(asked,',') or '(无)')..
          (ok and '' or (' err='..tostring(err):sub(1,100))))
        return ok,err
      end
      proxy.__zzEnter=true
      plog('已装 enterBaseLevel 字段探针')
    end)

    require('db/DB_Copy')
    require('db/DB_World')
    require('db/DB_Stronghold')
    T.__normalProgress=NormalProgress
    T.handlers['ncopy.getCopyListByWorld']=function(args)
      local r=T.responses['ncopy.getCopyListByWorld']
      return {err='ok',ret=NormalProgress.build(T,r and r.ret,argN(args,1,10000))}
    end
    T.handlers['ncopy.getLastWorldInfo']=function()
      local r=T.responses['ncopy.getLastWorldInfo']
      return {err='ok',ret=NormalProgress.build(T,r and r.ret)}
    end
    T.handlers['ncopy.getCopyList']=function(args)
      local world=tonumber(argN(args,1))
      if world==10000 or world==10001 then return T.handlers['ncopy.getCopyListByWorld'](args)end
      return T.handlers['ncopy.getLastWorldInfo']()
    end

    -- 剩余副本接口：先只记录参数，返回空成功，用来抓真实调用
    local REMAIN={
      'ncopy.sweep','ncopy.fetchStarBoxReward','ncopy.fetchPassBoxReward',
      'ncopy.resetAtkNum','ncopy.oneKeyReset','ncopy.reviveCard','ncopy.reFight',
      'ncopy.clearSweepCd','ncopy.buyHellNum','ncopy.getAtkInfoOnEnterGame',
      'ncopy.enterBase','ncopy.leaveBaseLevel','ncopy.leaveNCopy','ncopy.reserveRecord',
      'ncopy.getCopyRank','ncopy.getUserRankByCopy',
    }
    for _,name in ipairs(REMAIN) do
      local rpc=name
      T.handlers[rpc]=function(args)
        local desc='nil'
        pcall(function()
          if not args then return end
          local parts={}
          for i=0,math.min(args:count()-1,6) do
            local o=args:objectAtIndex(i)
            local k=(tolua.type and tolua.type(o)) or ''
            local v
            if k:find('CCInteger',1,true) then v=tolua.cast(o,'CCInteger'):getValue()
            elseif k:find('CCString',1,true) then v=tolua.cast(o,'CCString'):getCString()
            else v=k end
            parts[#parts+1]=tostring(v)
          end
          desc='['..table.concat(parts, ', ')..']'
        end)
        pcall(rlog, rpc..' '..desc)
        return {err='ok',ret={}}
      end
    end
    plog('已给剩余副本接口装探针')

    -- ---------- 扫荡（一键挑战 N 次） ----------
    -- 客户端参数：[copyId, baseId, hard, count]
    T.handlers['ncopy.sweep']=function(args)
      local copyId,baseId,hard,count=argN(args,1,0),argN(args,2,0),argN(args,3,1),argN(args,4,1)
      count=math.max(1,math.min(tonumber(count) or 1,100))
      local suf=diffSuffix(hard)
      local cfg=stageCfg(baseId)
      if not cfg then return {err='local_copy_config_missing',notice='关卡配置缺失'} end
      local u0=T.state.responses['user.getUser'].ret
      local unitEnergy=tonumber(cfg['cost_energy_'..suf]) or 0
      local totalEnergy=unitEnergy*count
      if totalEnergy>0 and (tonumber(u0.execution) or 0)<totalEnergy then
        return {err='execution',ret='execution',notice='体力不足'}
      end
      local curLv2=tonumber(u0.level) or 1
      local exp,silver=0,0
      local tally,tids={},{}
      for _=1,count do
        local one=buildReward(cfg,suf,curLv2)
        exp=exp+(tonumber(one.exp) or 0)
        silver=silver+(tonumber(one.silver) or 0)
        for _,it in ipairs(one.item) do
          local k=it.item_id
          if not tally[k] then tally[k]=0;tids[#tids+1]=k end
          tally[k]=tally[k]+(tonumber(it.item_num) or 1)
        end
      end
      local items={}
      for _,k in ipairs(tids) do
        items[#items+1]={item_id=k,item_template_id=k,item_num=tostring(tally[k])}
      end
      -- 修复：客户端会拿一个可能为 nil 的值调 setSweepCoolTime，导致崩溃
      pcall(installDcFix)

      pcall(rlog,string.format('SWEEP copy=%s base=%s hard=%s count=%s energy=%d -> exp=%d silver=%d items=%d',
        tostring(copyId),tostring(baseId),tostring(hard),tostring(count),totalEnergy,exp,silver,#items))

      pcall(function()
        local E=require('original/economy')
        local X=require('original/exchanges')
        local s=E.copy(T.state)
        local u=s.responses['user.getUser'].ret
        if totalEnergy>0 then u.execution=tostring(math.max(0,(tonumber(u.execution) or 0)-totalEnergy)) end
        if silver>0 then u.silver_num=tostring((tonumber(u.silver_num) or 0)+silver) end
        local changes={}
        for _,it in ipairs(items) do
          X.apply(s,{{7,tonumber(it.item_id),tonumber(it.item_num)}},1,changes)
        end
        E.commit(T,s,changes)
      end)

      pcall(addExp,T,exp)
      if copyId and baseId then pcall(recordClear,T,copyId,baseId,3,hard) end

      return {err='ok',ret={
        err='ok', appraisal='SSS', getscore='3', cd='0',
        sweepcd='0', sweep_cd='0', clear_sweep_num='0', sweep_num=tostring(count),
        cost_energy=tostring(unitEnergy), sweep_times=tostring(count),
        reward={exp=tostring(exp),silver=tostring(silver),soul='0',item=items,hero={}},
        extra_reward={}, totalDamage='0', hunter='0',
        newcopyorbase={copy_id=tostring(copyId),baseid=tostring(baseId),star='3'},
      }},function()
        pcall(function()
          local X=require('original/exchanges')
          X.sync(T,true)
          local saved=T.responses['user.getUser'].ret
          local live=UserModel and UserModel.getUserInfo and UserModel.getUserInfo()
          if live and saved then
            live.execution=saved.execution
            live.silver_num=saved.silver_num
            live.level=saved.level
            live.exp_num=saved.exp_num
          end
          if updateInfoBar then updateInfoBar() end
        end)
      end
    end

    -- 精英/噩梦/觉醒的"列表类"读接口：抓包数据缺 va_copy_info，补安全结构
    local SAFE_LIST={}
    for _,nm in ipairs({'ecopy.getEliteCopyInfo','ecopy.getCopyDefeatInfo',
                        'acopy.getCopyInfo','acopy.getCopyList',
                        'awakecopy.getCopyListByWorld','awakecopy.getLastWorldCopyList'}) do
      SAFE_LIST[#SAFE_LIST+1]=nm
    end
    for _,nm in ipairs(SAFE_LIST) do
      local name=nm
      local origin=T.responses[name]
      T.handlers[name]=function()
        local base=origin and origin.ret or {}
        if type(base)~='table' then base={} end
        if type(base.va_copy_info)~='table' then
          base.va_copy_info={progress={},baselv_info={},box_info={}}
        else
          if type(base.va_copy_info.progress)~='table' then base.va_copy_info.progress={} end
          if type(base.va_copy_info.baselv_info)~='table' then base.va_copy_info.baselv_info={} end
        end
        if type(base.copy_list)~='table' then base.copy_list={} end
        return {err='ok',ret=base}
      end
    end
    plog('已补 '..#SAFE_LIST..' 个列表接口的安全结构')

    -- 觉醒副本：结构同主线，复用同一套
    for _,pre in ipairs({'awakecopy'}) do
      T.handlers[pre..'.enterBaseLevel']=T.handlers['ncopy.enterBaseLevel']
      T.handlers[pre..'.doBattle']=function(args)return copyBattle(args,'awake')end
      T.handlers[pre..'.sweep']=T.handlers['ncopy.sweep']
      plog('已复用主线战斗逻辑到 '..pre)
    end

    -- 一次性把所有副本类抓包响应补齐 va_copy_info，避免客户端各条路径崩溃
    pcall(function()
      local n=0
      for rpc,resp in pairs(T.responses or {}) do
        if type(resp)=='table' and type(resp.ret)=='table'
           and (tostring(rpc):find('copy') or tostring(rpc):find('Copy')) then
          local r=resp.ret
          if type(r.va_copy_info)~='table' then r.va_copy_info={} n=n+1 end
          if type(r.va_copy_info.progress)~='table' then r.va_copy_info.progress={} end
          if type(r.va_copy_info.baselv_info)~='table' then r.va_copy_info.baselv_info={} end
          if type(r.va_copy_info.box_info)~='table' then r.va_copy_info.box_info={} end
        end
      end
      plog('已补齐副本类响应 va_copy_info: '..n..' 个')
    end)

    -- 用一份合法数据覆盖精英副本缓存，规避启动期崩溃
    pcall(function()
      local dc=_G.DataCache
      if type(dc)=='table' and type(dc.setEliteCopyData)=='function' then
        dc.setEliteCopyData({
          world_id=20001, can_defeat_num=0,
          va_copy_info={progress={},baselv_info={},box_info={}},
        })
        plog('已用合法数据初始化精英副本缓存')
      end
    end)

    -- 精英副本（ecopy）：进入 + 战斗，复用主线的战斗生成
    -- 精英副本的关卡 id 在 DB_Elitecopy.baseids 里；客户端进本时第二参数恒为 0，
    -- 直接回显会让 doBattle 拿到 baseId=0，落到主线的 stageCfg 就报「关卡配置缺失」。
    local function eliteBaseId(copyId)
      if not copyId or tonumber(copyId)==0 then return nil end
      if not pcall(require,'db/DB_Elitecopy') then return nil end
      local db=_G.DB_Elitecopy
      if type(db)~='table' or type(db.getDataById)~='function' then return nil end
      local ok,row=pcall(db.getDataById,tostring(copyId))
      if not ok or type(row)~='table' then return nil end
      local ids=row.baseids or row.baseIds
      local first=tostring(ids or ''):match('%d+')
      if first then return tonumber(first) end
      return nil
    end
    -- 暂时不覆盖 getEliteCopyInfo：progress 为空会让精英地图画不出岛屿（2026-11-30 实测）。
    -- 精英进度：完全按原包规则推导（MainCopy.fnOpenCurElite / fnAttackedBase）
    --   0 = 未开启   1 = 可打   2 = 已通关
    -- 条件：该精英的 pre_copyid 主线副本所有据点 status>=3（已通关），且上一个精英 =2。
    -- 已通关的精英记在 state.zzElite，与主线状态分开但同样持久化。
    local function mainCopyCleared(copyId)
      if not copyId then return false end
      if not pcall(require,'db/DB_Copy') then return false end
      local row=_G.DB_Copy and _G.DB_Copy.getDataById and select(2,pcall(_G.DB_Copy.getDataById,tonumber(copyId)))
      if type(row)~='table' then return false end
      local st=(T.state.zzCopy and T.state.zzCopy.stage) or {}
      local any=false
      for i=1,30 do
        local bid=tonumber(row['baseid_'..i])
        if bid then
          any=true
          local rec=st[tostring(bid)]
          local d=rec and ((rec.difficulties and rec.difficulties['1']) or (not rec.difficulties and rec) or nil)
          local cleared=d and (d.cleared or (tonumber(d.status) or 0)>=3)
          if not cleared then return false end
        end
      end
      return any
    end
    local function eliteCleared(copyId)
      T.state.zzElite=T.state.zzElite or {}
      local v=T.state.zzElite[tostring(copyId)]
      return v and tonumber(v.star) or nil
    end
    local function eliteStatusTable()
      local out={}
      for _,wid in ipairs({20001,20002}) do
        local w=_G.DB_World and _G.DB_World.getDataById and select(2,pcall(_G.DB_World.getDataById,wid))
        local order=tostring((type(w)=='table' and w.elite_id) or ''):gmatch('%d+')
        local prevCleared=true
        for id in order do
          local eid=tonumber(id)
          if eid then
            local cleared=eliteCleared(eid)
            local cfg=_G.DB_Elitecopy and _G.DB_Elitecopy.getDataById and select(2,pcall(_G.DB_Elitecopy.getDataById,eid))
            local mainOk=cfg and mainCopyCleared(cfg.pre_copyid)
            local status
            if cleared then status='2'
            elseif prevCleared and mainOk then status='1'
            else status='0' end
            out[tostring(eid)]=status
            prevCleared=(status=='2')
          end
        end
      end
      return out
    end
    T.handlers['ecopy.enterCopy']=function(args)
      local a1,a2=argN(args,1,0),argN(args,2,0)
      local base=eliteBaseId(a1) or tonumber(a2) or 0
      pcall(rlog,string.format('ECOPY_ENTER %s 客户端传base=%s 解析base=%s',tostring(a1),tostring(a2),tostring(base)))
      return {err='ok',ret={
        va_copy_info={progress={},baselv_info={},box_info={}},
        copy_id=tostring(a1), base_id=tostring(base),
        can_defeat_num='99', buy_num='0',
      }}
    end
    -- 客户端若仍发 baseId=0（缓存了进本前的结果），这里按 copyId 反查，
    -- 保证进的是精英关卡而不是主线的空配置。
    do
      local base=copyBattle
      -- 精英副本客户端传的第二参数可能是『部队 id』（DB_Army.fort_id 才是关卡），
      -- 也可能直接是关卡 id。这里统一解析，覆盖全部精英副本，不针对某个 id 打补丁。
      local function fortOfArmy(id)
        local n=tonumber(id)
        if not n or n==0 then return nil end
        if not pcall(require,'db/DB_Army') then return nil end
        local db=_G.DB_Army
        if type(db)~='table' or type(db.getDataById)~='function' then return nil end
        local ok,row=pcall(db.getDataById,n)
        if ok and type(row)=='table' then return tonumber(row.fort_id) end
        return nil
      end
      T.handlers['ecopy.doBattle']=function(args)
        local copyId=argN(args,1,0)
        local baseId=argN(args,2,0)
        local hard=argN(args,3,1)
        local army=argN(args,4,0)
        pcall(rlog,string.format('ECOPY_DOBATTLE 入参 copy=%s base=%s hard=%s army=%s',
          tostring(copyId),tostring(baseId),tostring(hard),tostring(army)))
        if stageCfg(baseId)==nil then
          local fort=fortOfArmy(baseId)
          if fort and stageCfg(fort)~=nil then
            if (tonumber(army) or 0)==0 then army=baseId end
            pcall(rlog,string.format('ECOPY_DOBATTLE base=%s 视作部队，fort=%s',tostring(baseId),tostring(fort)))
            baseId=fort
          end
        end
        if stageCfg(baseId)==nil then
          local eb=eliteBaseId(copyId)
          if eb and stageCfg(eb)~=nil then
            pcall(rlog,string.format('ECOPY_DOBATTLE base=%s 取不到，回退 Elitecopy.baseids=%s',tostring(baseId),tostring(eb)))
            baseId=eb
          end
        end
        local res=base({plain=true,copyId,baseId,hard,army},'elite')
        -- 打赢后按原包规则记「该精英已通关」，用于下一关解锁
        if type(res)=='table' and res.err=='ok' and type(res.ret)=='table'
          and res.ret.appraisal~=nil and res.ret.appraisal~='F' then
          T.state.zzElite=T.state.zzElite or {}
          local key=tostring(copyId)
          local old=T.state.zzElite[key]
          local star=tonumber(res.ret.getscore) or 1
          if not old or star>(tonumber(old.star) or 0) then
            T.state.zzElite[key]={star=star,time=os.time()}
            pcall(function() T.save() end)
            pcall(rlog,string.format('ELITE_CLEAR copy=%s star=%s',key,tostring(star)))
          end
        end
        return res
      end
    end
    T.handlers['ecopy.getEliteCopyInfo']=function()
      local base=T.responses['ecopy.getEliteCopyInfo']
      local ret={}
      if type(base)=='table' and type(base.ret)=='table' then
        for k,v in pairs(base.ret) do ret[k]=v end
      end
      ret.va_copy_info=ret.va_copy_info or {}
      ret.va_copy_info.progress=eliteStatusTable()
      ret.can_defeat_num=tostring(ret.can_defeat_num or '0')
      return {err='ok',ret=ret}
    end
    -- 海岛探索「全部海岛预览」：单人版没有公会加成，按原包默认值返回空表，
    -- 客户端 IslandexploreModel.initAllIslandList 会用 0 填充每个岛。
    T.handlers['islandexplore.getAllIslandPreview']=function()
      return {err='ok',ret={}}
    end
    -- 荣耀战状态：具体值从原包常量表读，不硬编码；读不到时用 NO_OPEN。
    T.handlers['honorbattle.getGameStage']=function()
      local stat='0'
      pcall(function()
        local C=require('script/module/Honorbattle/HonorbattleConst')
        local A=C and C.ACTIVE_STATUS
        if type(A)=='table' then
          stat=tostring(A.NO_OPEN or A.NO_REACH_SEVERDAY or '0')
        end
      end)
      pcall(rlog,'HONOR_STAGE stat='..tostring(stat))
      return {err='ok',ret={stat=stat,deadLine='0'}}
    end
    -- 参数探针：这 6 个接口原包里既无 handler 也无抓包，契约不可见。
    -- 只记录真实请求参数，然后返回 nil —— 与原包「无实现」行为完全一致，
    -- 客户端仍提示「本地规则尚未完成」，不会因探针改变表现。
    do
      local PROBE={'hunter.enter','hunter.getRandomName','pass.buyChallengeNum',
                   'elf.saveConfig','picscroll.getHeroRateInfo','mysteryshop.resolveItem'}
      for _,op in ipairs(PROBE) do
        T.handlers[op]=function(args)
          local parts={}
          local okCount=false
          if type(args)=='table' and args.plain then
            for i=1,#args do parts[#parts+1]=tostring(args[i]) end okCount=true
          elseif args and type(args)=='userdata' and args.count then
            local ok,n=pcall(function() return args:count() end)
            if ok and tonumber(n) then
              for i=1,tonumber(n) do
                local ok2,v=pcall(function() return args:objectAtIndex(i-1) end)
                parts[#parts+1]=tostring(ok2 and v or '?')
              end
              okCount=true
            end
          end
          pcall(rlog,string.format('PROBE %s n=%s args=%s',op,tostring(okCount and #parts or -1),table.concat(parts,'|')))
          return nil
        end
      end
      pcall(rlog,'PROBE 已挂 6 个接口（返回 nil，保持原行为）')
    end
    -- 悬赏海盗：客户端调用 hunter.enter / hunter.getRandomName 均不带参数（探针实测 n=-1）。
    -- 原包服务端实现不可见，这里按 DB_Hunter 配置给出最小可用结构，先让入口能进。
    pcall(function()
      local function hunterCfg()
        local ok,db=pcall(require,'db/DB_Hunter')
        if not ok or type(_G.DB_Hunter)~='table' then return nil end
        local ok2,row=pcall(_G.DB_Hunter.getDataById,1)
        if ok2 and type(row)=='table' then return row end
      end
      T.handlers['hunter.enter']=function()
        -- HunterMainData generates a fake ticker by indexing 20 name records.
        -- A local session without this name list should not start that animation.
        require('script/module/BountyHunter/HunterRequest')
        local req=HunterRequest
        if not req.__localTickerNames then
          local real=req.getRandomName
          req.getRandomName=function(cb)
            return real(function(names)
              if type(names)~='table' then return end
              for i=1,20 do
                if type(names[i])~='table' or type(names[i].name)~='string' then return end
              end
              if cb then cb(names)end
            end)
          end
          req.__localTickerNames=true
        end
        local cfg=hunterCfg()
        return {err='ok',ret={
          free_times=tostring(cfg and cfg.free_times or 0),
          times_limit=tostring(cfg and cfg.times_limit or 0),
        }}
      end
      T.handlers['hunter.getRandomName']=function()
        return {err='ok',ret={}}
      end
    end)
    -- 日常剩余 4 个缺失接口：契约在加密模块里取不到，先给最小可用返回并记录入参，
    -- 便于后续按真实点击日志收紧（原来的探针返回 nil，会弹「本地规则尚未完成」）。
    pcall(function()
      local function logArgs(op,args)
        local parts={}
        if type(args)=='table' and args.plain then
          for i=1,#args do parts[#parts+1]=tostring(args[i]) end
        elseif args and type(args)=='userdata' and args.count then
          local ok,n=pcall(function() return args:count() end)
          if ok then for i=1,tonumber(n) do local o2,v=pcall(function() return args:objectAtIndex(i-1) end) parts[#parts+1]=tostring(o2 and v or '?') end end
        else parts[#parts+1]=tostring(args) end
        pcall(rlog,string.format('%s args=%s',op,table.concat(parts,'|')))
      end
      T.handlers['pass.buyChallengeNum']=function(args)
        logArgs('PASS_BUY',args)
        return {err='ok',ret={}}
      end
      T.handlers['elf.saveConfig']=function(args)
        logArgs('ELF_SAVE',args)
        return {err='ok',ret={}}
      end
      T.handlers['picscroll.getHeroRateInfo']=function(args)
        logArgs('PIC_RATE',args)
        local base=T.responses['picscroll.getAllActivePSInfo']
        return {err='ok',ret=(type(base)=='table' and type(base.ret)=='table') and base.ret or {}}
      end
      T.handlers['mysteryshop.resolveItem']=function(args)
        logArgs('RESOLVE_ITEM',args)
        return {err='ok',ret={}}
      end
      pcall(rlog,'DAILY4 已注册 4 个接口（pass.buyChallengeNum/elf.saveConfig/picscroll.getHeroRateInfo/mysteryshop.resolveItem）')
    end)
    -- 15:21 点击海岛后仍报未完成的两个 op（trace 实测）：
    --   islandexplore.getIslandDetail —— 客户端契约：enemy 敌军列表、my_guild_id、guild_info
    --   worldteam.quit               —— 退出组队（单人无队伍）
    pcall(function()
      T.handlers['islandexplore.getIslandDetail']=function(args)
        local pos=argN(args,1,0)
        pcall(rlog,'ISLAND_DETAIL pos='..tostring(pos))
        return {err='ok',ret={enemy={},my_guild_id='0',guild_info={}}}
      end
      T.handlers['worldteam.quit']=function()
        return {err='ok',ret={}}
      end
      pcall(rlog,'ISLAND_DETAIL + worldteam.quit 已注册')
    end)
    T.handlers['ecopy.reFight']=T.handlers['ecopy.doBattle']
    T.handlers['ecopy.leaveCopy']=function() return {err='ok',ret={}} end
    plog('精英副本 进入/战斗 已接入')

    do
      local E=require('original/economy')
      local X=require('original/exchanges')
      local keys={'ag_box','au_box','pt_box'}
      local passKeys={'simple_box','normal_box','hard_box'}
      local function bindBox(rpc,kind,awake)
        T.handlers[rpc]=function(args)
          local ok,result,difficulty=pcall(function()
            local first,second,third=tonumber(argN(args,1)),tonumber(argN(args,2)),tonumber(argN(args,3))
            local copyId,id,d=first,second,third or 1
            if not awake and kind=='pass' and first then
              local directCopy=dbRow('DB_Copy',first)
              local directBase=dbRow('DB_Stronghold',first)
              if (not directCopy) and directBase and tonumber(directBase.copy_id) then
                copyId=tonumber(directBase.copy_id)
                id=first
                d=second or 1
              end
            end
            copyId=E.int(copyId,1,99999999)
            local cfg=assert(dbRow(awake and 'DB_Disillusion_copy'or'DB_Copy',copyId),'副本配置不存在')
            if awake then d=1
            elseif kind=='pass'and id and id<=3 and third and third>3 then id,d=third,id
            elseif kind=='star'and third and itemCopy and tonumber(itemCopy.copyID)==copyId
                and second==tonumber(itemCopy.copyDifficulty)and third~=second then id,d=third,second end
            d=E.int(d,1,3)
            local s=E.copy(T.state);local changes={}
            local user=s.responses['user.getUser'].ret
            assert((tonumber(user.level)or 1)>=(tonumber(awake and cfg.need_player_lv or cfg.limit_level)or 1),'船长等级不足')
            local bases={}
            if awake then
              for bid in tostring(cfg.bases or ''):gmatch('%d+')do bases[#bases+1]=tonumber(bid)end
            else for i=1,30 do if cfg['baseid_'..i]then bases[#bases+1]=tonumber(cfg['baseid_'..i])end end end
            assert(#bases>0,'该副本据点未配置')
            local rw,mark
            if kind=='star'then
              id=E.int(id,1,3)
              local need={}
              for n in tostring(d==3 and cfg.starlevel_nightmare or cfg.starlevel):gmatch('%d+')do need[#need+1]=tonumber(n)end
              local goal=assert(need[id],'该星级宝箱不存在')
              local stars=0
              for _,bid in ipairs(bases)do local got=NormalProgress.cleared(s,bid,d)
                if got and tonumber((s.zzCopy.stage[tostring(bid)]or {}).copy)==copyId then stars=stars+(tonumber(got.star)or 0)end
              end
              assert(stars>=goal,'副本星数不足')
              rw=assert(cfg[keys[id]..(d==1 and ''or tostring(d))],'该难度未配置星级奖励')
              mark=(awake and 'awake'or'normal')..':'..copyId..':'..d..':star:'..id
            else
              id=E.int(id,1,99999999)
              local found=false for _,bid in ipairs(bases)do if bid==id then found=true;break end end
              assert(found,'据点不属于该副本')
              local got=NormalProgress.cleared(s,id,d)
              assert(got and tonumber((s.zzCopy.stage[tostring(id)]or {}).copy)==copyId,'据点尚未通关')
              local base=assert(dbRow('DB_Stronghold',id),'据点配置不存在')
              rw=assert(base[passKeys[d]],'这个据点没有通关宝箱')
              mark='normal:'..copyId..':'..d..':pass:'..id
            end
            s.localCopyClaims=s.localCopyClaims or {}
            assert(not s.localCopyClaims[mark],'该宝箱已领取')
            local packet={exp='0',silver='0',gold='0',soul='0',item={},hero={}}
            local values=X.parse(rw);assert(#values>0,'宝箱奖励未配置')
            X.apply(s,values,1,changes)
            for _,v in ipairs(values)do
              if v[1]==1 then packet.silver=tostring(tonumber(packet.silver)+v[3])
              elseif v[1]==2 then packet.soul=tostring(tonumber(packet.soul)+v[3])
              elseif v[1]==3 then packet.gold=tostring(tonumber(packet.gold)+v[3])
              elseif v[1]==7 or v[1]==14 then
                packet.item[#packet.item+1]={item_id=tostring(v[2]),item_template_id=tostring(v[2]),item_num=tostring(v[3])}
              end
            end
            s.localCopyClaims[mark]=true
            X.receipt(s,rpc,id,1)
            E.commit(T,s,changes)
            return {err='ok',reward=packet,extra_reward={},boxstatus='1',box_id=tostring(id),
              copy_id=tostring(copyId),baseid=kind=='pass'and tostring(id)or nil},d
          end)
          if not ok then return {err='local_copy_box_rejected',notice=tostring(result):match(':%d+: (.*)')or tostring(result)}end
          return {err='ok',ret=result},function()
            X.sync(T,true)
            if not awake and itemCopy and tonumber(itemCopy.copyID)==tonumber(result.copy_id)
                and tonumber(itemCopy.copyDifficulty)==difficulty then
              local update=kind=='star'and itemCopy.doBoxState or itemCopy.doPassBoxState
              if update then pcall(update,tonumber(result.box_id))end
            end
          end
        end
      end
      bindBox('ncopy.fetchStarBoxReward','star',false)
      bindBox('ncopy.fetchPassBoxReward','pass',false)
      bindBox('awakecopy.fetchStarBoxReward','star',true)
      -- "awakecopy.receiveReward" is the return label of awakeCopy_buyGoods,
      -- not its RPC. Do not alias it to scene rewards.
      for _,rpc in ipairs({'awakecopy.getCopyListByWorld','awakecopy.getLastWorldCopyList'})do
        local previous=rawget(T.handlers,rpc)
        T.handlers[rpc]=function(...)
          local reply,after=previous(...)
          if not reply or type(reply.ret)~='table'then return reply,after end
          local claims=T.state.localCopyClaims or {}
          for key in pairs(claims)do
            local copyId,d,idx=key:match('^awake:(%d+):(%d+):star:(%d+)$')
            local chapter=copyId and type(reply.ret)=='table'and reply.ret.copy_list and reply.ret.copy_list[copyId]
            if chapter then
              chapter.va_copy_info=chapter.va_copy_info or {}
              local info=chapter.va_copy_info
              info.box_info=info.box_info or {};info.box_info[d]=info.box_info[d]or {}
              local box=info.box_info[d];box.star_box=box.star_box or {};box.star_box[idx]='1'
            end
          end
          return reply,after
        end
      end
    end

    -- 噩梦副本（acopy）：进入 + 战斗
    T.handlers['acopy.enterCopy']=function(args)
      local a1,a2=argN(args,1,0),argN(args,2,0)
      pcall(rlog,string.format('ACOPY_ENTER %s %s',tostring(a1),tostring(a2)))
      return {err='ok',ret={
        va_copy_info={progress={},baselv_info={},box_info={}},
        copy_id=tostring(a1), base_id=tostring(a2),
        can_defeat_num='99', atk_num='99', buy_num='0',
      }}
    end
    -- acopy.atkACopy 在下方日常副本段及 native_pve_snake.lua 定义
    T.handlers['acopy.reFight']=T.handlers['ncopy.doBattle']
    T.handlers['acopy.leaveBaseLevel']=function() return {err='ok',ret={}} end

    -- 日常副本「进入」：客户端调 enterACopy（不是 enterCopy），原来没有 → 场景没有数据 → 黑屏
    T.handlers['acopy.enterACopy']=function(args)
      -- BattleMainData.getEnterLevelArgs: copyId, activeCopyHardLevel.
      local a1,a2=argN(args,1,0),argN(args,2,1)
      local row=dbRow('DB_Activitycopy',a1)
      local forts,levels={},{}
      for v in tostring(row and row.fort_ids or ''):gmatch('[^|]+')do forts[#forts+1]=tonumber(v)end
      for v in tostring(row and row.limit_lv or ''):gmatch('[^|]+')do levels[#levels+1]=tonumber(v)end
      local fort=forts[a2]
      if not fort then return {err='local_acopy_tier',notice='副本难度无效'}end
      if (tonumber(T.responses['user.getUser'].ret.level)or 0)<(levels[a2]or math.huge)then
        return {err='level_limit',notice='等级不足'}
      end
      T._lastACopy={id=a1,tier=a2,fort=fort}
      pcall(rlog,string.format('ACOPY_ENTER_BASE %d tier=%d fort=%d',a1,a2,fort))
      return {err='ok',ret={
        va_copy_info={progress={},baselv_info={},box_info={}},
        copy_id=tostring(a1), base_id=tostring(fort),
        can_defeat_num='99', atk_num='99', buy_num='0',
      }}
    end

    -- acopy.getSnakeInfo 由末尾 native_pve_snake.lua 定义

    -- 功能开关：抓包是 179 个"全开"的 swichId 列表（老号档），导致 70 级就能看到
    -- 气象支援76 / 东踏踏秘宝79 / 冒险日志80 / 激斗83 / 航海阅读86 / 藏品展览88 /
    -- 珍宝88 / 援助招式91 / 战技102 / 角色名鉴107 这些 70 级以上的入口。
    -- 按 DB_Switch.level 过滤，只放行"需求等级 ≤ 当前等级"的开关。
    -- 开关等级表：从 APK 的 DB_Switch.lua 离线解析（180 条）
    -- 门槛取 level 与 functionShowLv 的较大值（援助招式/珍宝/战技 只有 functionShowLv）
    -- 运行时 DB 加载时序不稳（require 返回的表与 _G.DB_Switch 不一致），所以写死静态表。
local SWITCH_NEED_LV={[3]=3,[4]=38,[5]=1,[6]=18,[7]=999,[8]=14,[9]=23,[10]=40,[11]=42,[12]=28,[13]=5,[14]=5,[15]=1,[16]=7,[19]=18,[20]=1,[21]=16,[22]=24,[23]=999,[24]=35,[25]=40,[26]=65,[27]=32,[28]=999,[29]=1,[30]=9,[31]=18,[32]=5,[33]=22,[34]=21,[35]=22,[36]=9,[37]=6,[38]=21,[40]=52,[41]=20,[42]=31,[43]=20,[44]=999,[45]=55,[46]=55,[47]=60,[48]=62,[49]=65,[50]=59,[51]=67,[52]=999,[53]=35,[54]=40,[55]=30,[56]=999,[57]=65,[58]=999,[59]=75,[60]=80,[61]=80,[62]=95,[63]=68,[64]=60,[65]=77,[66]=85,[67]=30,[68]=73,[69]=73,[70]=40,[71]=70,[72]=23,[73]=87,[74]=90,[75]=100,[76]=100,[77]=999,[78]=89,[79]=89,[80]=104,[81]=104,[82]=56,[83]=60,[84]=88,[85]=88,[86]=96,[87]=96,[88]=110,[89]=110,[90]=112,[91]=98,[92]=98,[93]=25,[94]=55,[95]=115,[96]=115,[97]=107,[98]=107,[99]=35,[100]=69,[101]=72,[102]=72,[103]=74,[104]=93,[105]=93,[106]=106,[107]=112,[108]=105,[109]=105,[110]=49,[111]=76,[112]=76,[113]=76,[114]=91,[115]=91,[116]=91,[117]=115,[118]=79,[119]=115,[120]=999,[121]=114,[122]=82,[123]=82,[124]=98,[125]=94,[126]=94,[127]=94,[128]=76,[129]=76,[130]=90,[131]=90,[132]=1,[133]=86,[134]=1,[135]=60,[136]=1,[137]=999,[138]=161,[139]=85,[140]=85,[141]=85,[142]=85,[143]=87,[144]=88,[145]=85,[146]=85,[147]=105,[148]=105,[149]=78,[150]=78,[151]=116,[152]=85,[153]=170,[154]=90,[155]=90,[156]=83,[157]=80,[158]=75,[159]=76,[160]=70,[161]=40,[162]=86,[163]=84,[164]=84,[165]=81,[166]=81,[167]=87,[168]=87,[169]=86,[170]=5,[171]=79,[172]=79,[173]=102,[174]=102,[175]=88,[176]=92,[177]=92,[178]=90,[179]=71,[180]=64,[181]=97}
    function T.localSwitchOpen(id,level)
      local need=SWITCH_NEED_LV[tonumber(id)]
      return need~=999 and (not need or level>=need)
    end
    local switchRows={}
    local function buildSwitchList(s)
      require('db/DB_Switch')
      local rs=s.responses
      local cap=rs['user.getSwitchInfo'] and rs['user.getSwitchInfo'].ret or {}
      local u=rs['user.getUser'].ret
      local lv=tonumber(u.level)or 1
      local start=tonumber(u.create_time)
      local day=math.floor((os.time()+28800)/86400)
      if not s.localSwitchStartDay then
        s.localSwitchStartDay=start and start>0 and math.floor((start+28800)/86400)or day
      end
      local age=math.max(1,day-s.localSwitchStartDay+1)
      local stages=s.zzCopy and s.zzCopy.stage or {}
      local explore=rs['explore.getExploreInfo'] and rs['explore.getExploreInfo'].ret or {}
      local maps=explore.va_explore and explore.va_explore.copy or {}
      local total=maps['-1'] or maps[-1] or {}
      local out,seen={},{}
      local function insert(id)
        id=tonumber(id)
        if not id or seen[id]or not T.localSwitchOpen(id,lv)then return end
        if switchRows[id]==nil then switchRows[id]=dbRow('DB_Switch',id)or false end
        local row=switchRows[id]
        if not row then return end
        local need=math.max(tonumber(row.level)or 0,tonumber(row.functionShowLv)or 0)
        if lv<need or age<(tonumber(row.server_day_num)or 0)then return end
        if tonumber(row.copyId)and not (stages[tostring(row.copyId)] and stages[tostring(row.copyId)].cleared)then return end
        if (tonumber(row.explore_times)or 0)>(tonumber(total[1])or 0)then return end
        seen[id]=true;out[#out+1]=tostring(id)
      end
      for _,id in ipairs(cap)do insert(id)end
      insert(8)
      return out
    end
    T.handlers['user.getSwitchInfo']=function()
      return {err='ok',ret=buildSwitchList(T.state)}
    end

    -- 推进城 / 地狱挑战：原来完全走抓包，缺"当前层"字段    -- 崩溃原文：ImpelDownMainModel.lua:200 attempt to compare number with nil
    --         in setNowTowerLayerId
    -- 抓包只有 all_sweep_num/buy_num/buy_sweep_num/max_level/sweep_num，没有当前层。
    -- 这里补上当前层（多个别名，客户端读哪个都能拿到数值）。
    -- 推进城 / 地狱挑战：返回契约来自客户端 ImpelChallengeRequest.lua 的注释：
    --   max_level / all_sweep_num / sweep_num / buy_num / buy_sweep_num / va_info
    --   抓包里唯独缺 va_info（解锁功能位），而 ImpelDownMainModel:200 setNowTowerLayerId
    --   在遍历它时拿 nil 做比较 → attempt to compare number with nil
    T.handlers['hellchallenge.getInfo']=function()
      local base=capturedRet(T,'hellchallenge.getInfo') or {}
      for _,k in ipairs({'max_level','all_sweep_num','sweep_num','buy_num','buy_sweep_num'}) do
        if base[k]==nil then base[k]='0' end
      end
      -- va_info 的键是"解锁位类型"(1/2)，值是解锁功能 id 的【数字】
      -- （客户端 setHellData 里 tonumber(v)；getFreeFuncByType 里 chooseId>0 才比较
      --   tagLvl >= config.add_adv，而 tagLvl 为 nil 会崩）
      -- 新号没有选过解锁位 → 两个位置都是 0
      base.va_info={['1']=0,['2']=0,[1]=0,[2]=0}
      local n=4
      pcall(rlog,string.format('HELL_INFO max_level=%s va=%d',tostring(base.max_level),n))
      return {err='ok',ret=base}
    end

    plog('噩梦副本 进入/战斗 已接入')

    -- 自测：延迟到面板就绪后执行
    pcall(function() _G.ZZ_SELFTEST_PENDING=true end)

    -- 日常副本：完全按 DB_Activitycopy 原表（fort_ids 为敌方据点，belly/drop 为原值奖励）
    local acopyIds
    local function activityRow(id)
      -- 日常副本主键从 300001 起
      if not pcall(require,'db/DB_Activitycopy') then return nil end
      local m=_G.DB_Activitycopy
      if type(m)~='table' then return nil end
      if not acopyIds then
        acopyIds={}
        local t=m.Activitycopy
        if type(t)=='table' then
          for k in pairs(t) do
            local num=tostring(k):match('^id_(%d+)$')
            if num then acopyIds[#acopyIds+1]=tonumber(num) end
          end
          table.sort(acopyIds)
        end
      end
      if id and tonumber(id) then
        local r=dbRow('DB_Activitycopy',id)
        if r then return r,tonumber(id) end
      end
      for _,v in ipairs(acopyIds or {}) do
        local r=dbRow('DB_Activitycopy',v)
        if r then return r,v end
      end
      return nil
    end

    local function parseDrop(text)
      local out={}
      for piece in tostring(text or ''):gmatch('[^,]+') do
        local tid,num=piece:match('(%-?%d+)|(%-?%d+)')
        if not tid then tid=piece:match('^(%d+)$') end
        if tid and tonumber(tid) and tonumber(tid)>0 then
          out[#out+1]={item_id=tid,item_template_id=tid,item_num=tostring(tonumber(num) or 1)}
        end
      end
      return out
    end

    local function acopyBattle(T,args,fallbackId)
      local id=tonumber(argN(args,1,fallbackId)) or fallbackId
      local row,realId=activityRow(id)
      id=realId or id
      if not row then
        return {err='no_activity',notice='日常副本配置不存在'}
      end
      local u=T.state.responses['user.getUser'].ret
      local lv=tonumber(u.level) or 1
      -- 档位解析：limit_lv / fort_ids / drop 都是 | 分隔的多档
      local function pieces(text)
        local arr={}
        for p in tostring(text or ''):gmatch('[^|]+') do arr[#arr+1]=p end
        return arr
      end
      local lvs=pieces(row.limit_lv or row.levellimit)
      local forts=pieces(row.fort_ids)
      -- DB_Activitycopy.drop 按逗号分档（每档内才是 | 分隔的掉落组 ID）
      local drops={}
      for p in tostring(row.drop or ''):gmatch('[^,]+') do drops[#drops+1]=p end
      if #drops==0 then drops=pieces(row.drop) end
      -- BattleMainData.getDoBattleData: copyId, activeCopyHardLevel, current DB_Army id.
      local pending=T._lastACopy
      local tier=tonumber(argN(args,2,nil))
      if not tier and pending and pending.id==id then tier=pending.tier end
      if not tier then
        for i,v in ipairs(lvs)do if lv>=(tonumber(v)or math.huge)then tier=i end end
      end
      local sh=tier and tonumber(forts[tier])
      if not sh then return {err='local_acopy_tier',notice='副本难度无效'}end
      if lv<(tonumber(lvs[tier])or math.huge)then return {err='level_limit',notice='等级不足'}end
      local fort=dbRow('DB_Stronghold',sh)
      local armies={}
      for v in tostring(fort and fort.army_ids_simple or ''):gmatch('%d+')do armies[#armies+1]=tonumber(v)end
      local army=tonumber(argN(args,3,nil)) or (#armies==1 and armies[1])
      local wave
      for i,v in ipairs(armies)do if v==army then wave=i;break end end
      if not wave then return {err='local_acopy_army',notice='部队不属于当前副本难度'}end
      if not pending or pending.id~=id or pending.tier~=tier then
        pending={id=id,tier=tier,fort=sh}
        T._lastACopy=pending
      end
      if pending.completed or (pending.wave or 0)+1~=wave then
        return {err='local_acopy_wave',notice='战斗顺序无效，请重新进入副本'}
      end
      local last=wave==#armies
      local needEnergy=tonumber(row.attack_energy) or 0
      if needEnergy>0 and (tonumber(u.execution) or 0)<needEnergy then
        return {err='execution',ret='execution',notice='体力不足'}
      end
      local dropText=last and drops[tier]
      -- drop 字段是"掉落组 id"，优先用包内统一 ItemUtil.getItemById 校验（兼容英雄碎片/饰品/道具/装备）
      local function validItem(tid)
        if not tid or tid<=0 then return false end
        if ItemUtil and type(ItemUtil.getItemById)=='function' then
          local ok,r=pcall(ItemUtil.getItemById,tid)
          if ok and r then return true end
        end
        for _,tbl in ipairs({'DB_Item_arm','DB_Item_normal','DB_Item','DB_Item_hero_fragment','DB_Item_treasure'}) do
          if pcall(require,'db/'..tbl) then
            local mod=_G[tbl]
            if type(mod)=='table' and type(mod.getDataById)=='function' then
              local ok,r=pcall(mod.getDataById,tid)
              if ok and r then return true end
            end
          end
        end
        return false
      end
      -- drop 是"掉落组 id"：查 DB_Drop.Drop[id].dropTb 得到真实道具
      local items={}
      local function resolveDropGroup(gid)
        if not gid or gid<=0 then return {} end
        if not pcall(require,'db/DB_Drop') then return {} end
        local dm=_G.DB_Drop
        if type(dm)~='table' then return {} end
        -- 优先用内嵌的原表数据（运行时同名表键空间不同）
        local baked=ZZ_DROP and ZZ_DROP[tonumber(gid)]
        if type(baked)=='table' then
          local out2={}
          for i=1,#baked,3 do
            local ty=baked[i]
            if ty==7 then out2[#out2+1]={tid=baked[i+1],num=baked[i+2]} end
          end
          return out2
        end
        local t=dm.Drop or {}
        local row=nil
        for k,v in pairs(t) do
          if tonumber(k)==tonumber(gid) then row=v break end
        end
        if type(row)~='table' then return {} end
        local out={}
        local tb=row.dropTb
        if type(tb)=='table' then
          for k,v in pairs(tb) do
            if type(v)=='table' then
              -- 原表格式：{类型, 道具id, 数量}
              local ty=tonumber(v[1])
              local tid,num
              if ty==7 or (ty and ty>0 and tonumber(v[3])) then
                tid=tonumber(v[2]); num=tonumber(v[3]) or 1
              else
                tid=tonumber(v.item_id or v[1] or v.id)
                num=tonumber(v.num or v[2]) or 1
              end
              if tid then out[#out+1]={tid=tid,num=num} end
            else
              local tid=tonumber(v)
              if tid then out[#out+1]={tid=tid,num=1} end
            end
          end
        elseif type(tb)=='string' then
          for tid,num in tb:gmatch('(%-?%d+)[|:](%-?%d+)') do
            out[#out+1]={tid=tonumber(tid),num=tonumber(num) or 1}
          end
        end
        return out
      end
      if dropText then
        local groups=pieces(dropText)
        local gid=tonumber(groups[wave] or groups[1])
        local resolved=resolveDropGroup(gid)
        pcall(rlog,string.format('DROPRESOLVE gid=%s got=%d',tostring(gid),#resolved))
        -- 浪人套(lv)/战斗套(zi) 的图标在任何载荷里都不存在，掉落时按部位替换为帝君套(zijin)
        do
          -- 按『同颜色同部位』替换到图齐全的低一档套装：
          -- 绿装浪人套(T_2) → 碧绿套(T_1)；紫装战斗套(T_3) → 精钢套(T_2)
          local MAP={[101222]=101212,[102222]=102212,[103222]=103212,[104222]=104212,
                     [101432]=101422,[102432]=102422,[103432]=103422,[104432]=104422}
          local seen,fixed={},{}
          local swapped=0
          for _,e in ipairs(resolved) do
            local tid=tonumber(e.tid)
            local rep=tid and MAP[tid]
            if rep then tid=rep swapped=swapped+1 end
            if tid and not seen[tid] then seen[tid]=true fixed[#fixed+1]={tid=tid,num=e.num} end
          end
          resolved=fixed
          if swapped>0 then pcall(rlog,string.format('DROPSWAP gid=%s 替换=%d 结果=%d',tostring(gid),swapped,#resolved)) end
        end
        for _,e in ipairs(resolved) do
          if validItem(e.tid) then
            items[#items+1]={item_id=tostring(e.tid),item_template_id=tostring(e.tid),item_num=tostring(e.num or 1)}
          end
        end
      end
      -- belly 也可能是多档：20000|40000|65000...
      local belly=0
      local bellyParts=pieces(row.belly)
      if #bellyParts>0 then
        local bi=math.min(tier,#bellyParts)
        belly=tonumber(bellyParts[bi]) or 0
      end
      local lvNeed=tonumber(lvs[tier]) or 0
      if sh<=0 then
        return {err='no_fort',notice='该副本无据点配置'}
      end
      local ok,packed,won=withTrimmedFormation(T,function()
        return T.routeFight261(1,buildPeer(T,sh,'simple',nil,army,{kind='daily',tier=tier,tiers=#forts}))
      end,nil,false)
      if not (ok and type(packed)=='string') then
        plog('日常副本战斗失败 id='..tostring(id)..': '..tostring(packed):sub(1,120))
        return {err='acopy_battle_failed',notice='战斗生成失败'}
      end
      local settled=won and last
      local deferred=settled and tonumber(row.type)==2
      if settled then
        local E=require('original/economy')local X=require('original/exchanges')
        local saved,err=pcall(function()
          local state=E.copy(T.state)
          local p=assert(T.__acopyProgress)
          p.prepare(state)
          local entry=p.entry(state,id)
          assert((tonumber(entry.atk_num)or 0)<(tonumber(row.times_num)or 0)+(tonumber(entry.buy_atknum)or 0),'挑战次数不足')
          local changes={}
          if needEnergy>0 then X.apply(state,{{4,0,needEnergy}},1,changes,true)end
          if belly>0 then X.apply(state,{{1,0,belly}},1,changes)end
          if deferred then
            assert(#items>0,'原表未定位该场影子掉落')
            state.localPendingShadow=state.localPendingShadow or {}
            local key=tostring(id)
            assert(not state.localPendingShadow[key],'请先领取上场影子奖励')
            state.localPendingShadow[key]={items=E.copy(items)}
          else
            for _,it in ipairs(items)do X.apply(state,{{7,tonumber(it.item_id),tonumber(it.item_num)}},1,changes)end
          end
          entry.atk_num=tostring((tonumber(entry.atk_num)or 0)+1)
          X.receipt(state,'acopy.atkACopy',id,1)
          E.commit(T,state,changes)
        end)
        if not saved then return {err='local_acopy_rejected',notice=tostring(err):match(':%d+: (.*)')or tostring(err)}end
      end
      pending.wave=wave;pending.completed=not won or last
      rlog(string.format('ACOPY id=%s tier=%d fort=%d army=%d wave=%d/%d settled=%s drops=%d',
        id,tier,sh,army,wave,#armies,tostring(settled),settled and #items or 0))
      return {err='ok',ret={
        fightRet=packed,err='ok',appraisal=won and 'SSS'or 'F',
        getscore=settled and '3'or '0',cd='0',
        reward={exp='0',silver=tostring(settled and belly or 0),soul='0',item=settled and items or {},hero={}},
        extra_reward={},brid=tostring(200000+id),times_num=tostring(row.times_num or 1),
      }},settled and function()require('original/exchanges').sync(T);if updateInfoBar then updateInfoBar()end end or nil
    end

    T.handlers['acopy.atkACopy']=function(a) return acopyBattle(T,a,1) end
    T.handlers['acopy.atkGoldTree']=function(a) return acopyBattle(T,a,1) end
    T.handlers['acopy.atkGoldTreeByGold']=function(a) return acopyBattle(T,a,1) end
    T.handlers['acopy.atkExpTreasure']=function(a) return acopyBattle(T,a,1) end
    -- acopy.buyAtkNum 由末尾日常副本共享计数段定义
    T.handlers['acopy.fetchReward']=function(args)
      local E=require('original/economy');local X=require('original/exchanges')
      local ok,result=pcall(function()
        local s=E.copy(T.state);local pending=s.localPendingShadow or {}
        local id=tonumber(argN(args,1))
        if not id then
          local key=next(pending)
          assert(key and not next(pending,key),'请指定有待领取奖励的影子副本')
          id=tonumber(key)
        end
        local key=tostring(id)
        local reward=assert(pending[key],'没有待领取的影子奖励')
        local changes={}
        for _,it in ipairs(reward.items)do
          X.apply(s,{{7,tonumber(it.item_id),tonumber(it.item_num)}},1,changes)
        end
        pending[key]=nil
        X.receipt(s,'acopy.fetchReward',id,1);E.commit(T,s,changes)
        return {reward={exp='0',silver='0',soul='0',item=reward.items,hero={}},extra_reward={},err='ok'}
      end)
      if not ok then return {err='local_shadow_reward',notice=tostring(result):match(':%d+: (.*)')or tostring(result)}end
      return {err='ok',ret=result},function()X.sync(T,true)end
    end
    T.handlers['acopy.changeDropGet']=function()
      return {err='local_unsupported_write',notice='离线版暂未开放更换影子掉落'}
    end
    plog('日常副本 已接入（DB_Activitycopy 原表）')

    -- 探索：事件结算与领奖（地图状态先沿用抓包数据）
    local exploreOrigin=T.responses['explore.getExploreInfo']
    -- zzoff.explore.getExploreInfo / getReward / explore.doEvent / cancelEvent 由末尾正式修正区定义
    T.handlers['zzoff.explore.explores']=function(args)
      local a1,a2=argN(args,1,0),argN(args,2,0)
      pcall(rlog,string.format('EXPLORE_MOVE %s %s',tostring(a1),tostring(a2)))
      local base=exploreOrigin and exploreOrigin.ret or {}
      return {err='ok',ret=base}
    end

    if not rawget(T.handlers,'explore.buyExploreNum') then
      T.handlers['explore.buyExploreNum']=function()return {err='local_product_unavailable',notice='该离线商品未开放，未扣款'}end
    end
    plog('探索 已接入（事件/领奖/次数）')

    -- 通用兜底：未实现的玩法按接口名自动分流
    pcall(function()
      local H=T.handlers
      local MAXID=3
      local function safeRet()
        return {va_copy_info={progress={},baselv_info={},box_info={}},
                copy_list={}, reward={exp='0',silver='0',soul='0',item={},hero={}},
                extra_reward={}, err='ok'}
      end
      local mt={
        __index=function(t,k)
          if type(k)~='string' then return nil end
          -- 绝不把查询类接口当战斗：`gchallenge.getInfo` / `hellchallenge.getInfo` 名字里带
          -- challenge，曾被下面的规则误判成战斗，导致启动时凭空打两场 base=0 的假战斗
          -- （赢不了经验、还引发 BattleObjectData 位置报错）。查询类一律放行给 responses。
          if k:find('%.get') or k:find('%.Get') or k:find('Info') or k:find('List') then
            return nil
          end
          if k:match('%.fetch')or k:match('%.obtain')or k:match('%.rec')or k:match('%.buy')or k:match('%.autoReinforce') then
            return function()
              pcall(rlog,'UNIMPLEMENTED_WRITE '..k)
              return {err='local_unsupported_write',notice='该本地操作尚未开放'}
            end
          end
          -- 战斗类 → 走同一套战斗生成
          if k:find('%.atk') or k:find('doBattle') or k:find('reFight') or k:find('%.fight') then
            return function(args)
              pcall(rlog,'GENERIC_FIGHT '..k)
              _G.ZZ_TRIGGER_RPC=k
              local battle=T.handlers['ncopy.doBattle']
              if type(battle)=='function' then
                local ok,res=pcall(battle,args)
                if ok and type(res)=='table' then return res end
              end
              return {err='ok',ret=safeRet()}
            end
          end
          -- 其余"动作/领奖/购买"类 → 安全成功
          -- ⚠️ 这是"假装成功"：玩家点了没效果却提示成功。先用显眼日志统计它到底被调不调用，
          -- 调用到的再用真实现替掉（清单 §4.1）。
          if k:find('%.leave') or k:find('%.cancel') then
            return function(args)
              pcall(rlog,'GENERIC_FAKE_OK '..k..'  ← 假装成功，需补真实现')
              return {err='ok',ret=safeRet()}
            end
          end
          return nil
        end,
      }
      setmetatable(H,mt)
      plog('已装通用兜底处理器')
    end)

    -- 签到：完全按 DB_Normal_sign / DB_Sign_reward 原表发放
    -- The native sign handlers own the calendar and the already-rewarded list.
    T.handlers['sign.signToday']=function(args)
      local info=T.handlers['sign.getNormalInfo']().ret
      local index=tonumber(info and info.sign_num)
      if not index or index<1 then return {err='local_sign_date',notice='今天没有可签到的记录'}end
      local requested=tonumber(argN(args,1,index-1))
      if requested~=index-1 then return {err='local_sign_date',notice='只能签到当天'}end
      return T.handlers['sign.gainNormalSignReward'](Network.argsHandler(index-1))
    end
    T.handlers['zzoff.sign.gainNormalSignReward']=function(args)return T.handlers['sign.gainNormalSignReward'](args)end
    T.handlers['zzoff.sign.gainAccSignReward']=function(args)return T.handlers['sign.gainAccSignReward'](args)end
    T.handlers['sign.appendSignNor']=function()return {err='local_sign_closed',notice='离线版暂未开放补签'}end
    T.handlers['sign.signUpgrade']=function()return {err='local_sign_closed',notice='离线版暂未开放签到升档'}end

    -- 招募：随机从英雄表抽卡，写入英雄列表并扣钻石
    -- 按稀有度加权：星越低越常见（接近原版抽卡手感）
    local function allHeroIds()
      local weighted={}
      if not pcall(require,'db/DB_Heroes') then return weighted end
      local db=_G.DB_Heroes
      local list=db and db.Heroes
      if type(list)~='table' then return weighted end
      for k in pairs(list) do
        if type(k)=='string' then
          local id=k:match('^id_(%d+)$')
          if id then
            local tid=tonumber(id)
            local row=db.getDataById and db.getDataById(tid) or nil
            local star=tonumber(row and (row.star_lv or row.star)) or 3
            local w=math.max(1,7-math.min(star,6))
            for _=1,w do weighted[#weighted+1]=tid end
          end
        end
      end
      if #weighted==0 then weighted[1]=10001 end
      return weighted
    end

    local function recruit(T,times,cost)
      local st=T.state
      local u=st.responses['user.getUser'].ret
      local have=tonumber(u.gold_num) or 0
      local need=cost*times
      if have<need then
        return {err='no_gold',notice='钻石不足'}
      end
      u.gold_num=tostring(have-need)
      local pool=allHeroIds()
      local owned=st.responses['hero.getAllHeroes'].ret
      local got={}
      local list={}
      for i=1,times do
        if #pool==0 then break end
        local htid=pool[math.random(#pool)]
        local key='r'..os.time()..'_'..i..'_'..htid
        local rec={htid=htid,hid=key,level=1,star=1,evolve_level=0,rank_num=0,
                   exp=0,figure=htid,skin=htid}
        if type(owned)=='table' then owned[key]=rec end
        list[#list+1]=rec
      end
      pcall(function() T.save() end)
      pcall(rlog,string.format('RECRUIT times=%d cost=%d 得到=%d',times,need,#list))
      return {err='ok',ret={
        hero_list=list, hero_drop=list, drop_list=list,
        cost_gold=tostring(need), gold_num=u.gold_num, err='ok',
      }}
    end

    T.handlers['zzoff.shop.bronzeRecruit']=function() return recruit(T,1,0) end
    -- 亿万悬赏：客户端明确显示「今日免费1次招募」，所以当天第一次免费，之后收 300 钻。
    -- 之前这里无脑收 300，新号（金币 0/20）必被拒，玩家永远抽不到人 —— 与客户端显示不符。
    local function recruitFreeState(T)
      local st=T.state
      local today=os.date('%Y%m%d')
      st.zzRecruitDaily=st.zzRecruitDaily or {}
      local r=st.zzRecruitDaily
      if r.day~=today then r.day=today r.freeUsed=false end
      return r
    end
    T.handlers['zzoff.shop.goldRecruit']=function()
      local r=recruitFreeState(T)
      if not r.freeUsed then
        r.freeUsed=true
        pcall(rlog,'RECRUIT 今日免费一次')
        local res=recruit(T,1,0)
        pcall(function() T.save() end)
        return res
      end
      return recruit(T,1,300)
    end
    T.handlers['shop.goldRecruitConfirm']=function(args)
      local n=argN(args,1,1)
      n=math.max(1,math.min(tonumber(n) or 1,10))
      return recruit(T,n,300)
    end
    T.handlers['zzoff.shop.mysteryRecruit']=function() return recruit(T,1,500) end
    T.handlers['shop.buyKey']=function(args)
      local id,count=tonumber(argN(args,1)),tonumber(argN(args,2,1))
      if id~=7 and id~=9 then return {err='local_key_sku',notice='请从商城选择金钥匙或银钥匙'}end
      return T.handlers['shop.buyGoods'](Network.argsHandler(id,count))
    end
    plog('招募 已接入')
    -- 【已回滚】水果机 fruitmachine.getInfo 曾按原表猜结构实现，实测客户端
    -- FruitMachine:24 直接 pairs(nil) 崩。结论：没有客户端字段依据就不要猜，保持 Missing 反而安全。

    -- 普通商店复用原 mod commerce：DB_Goods + ShopUtil 定价、限购、发货。
    -- 原 A/B 用 plain table 调原生 CCArray 接口，拒绝不代表原实现缺失。
    T.state.settings=T.state.settings or {}
    T.state.settings.unlimitedCurrencies=false
    local function resetShopDay()
      local shop=T.responses['shop.getShopInfo']
      local goods=shop and shop.ret and shop.ret.goods
      local changed=false
      for _,v in pairs(type(goods)=='table' and goods or {}) do
        local timestamp=type(v)=='table' and tonumber(v.time)
        if timestamp and timestamp>0 and os.date('%Y%m%d',timestamp)~=os.date('%Y%m%d') then
          v.num='0'
          v.time=tostring(os.time())..'.000000'
          changed=true
        end
      end
      if changed then T.save() end
    end
    local originalBuy=T.__origHandlers and T.__origHandlers['shop.buyGoods']
    if type(originalBuy)=='function' then
      T.handlers['zzoff.shop.buyGoods']=function(args)
        resetShopDay()
        return originalBuy(args)
      end
    end
    local originalShopInfo=T.handlers['shop.getShopInfo']
    T.handlers['zzoff.shop.getShopInfo']=function(args)
      resetShopDay()
      if originalShopInfo then return originalShopInfo(args) end
      return deepcopy(T.responses['shop.getShopInfo'])
    end
    resetShopDay()
    T.save()
    plog('商店购买 已交回原 mod（原表价格/真实扣款/发货/每日限购刷新）')

    -- Single and whole-body strengthening share the same table and draft.
    do
      local E=require('original/economy')
      local X=require('original/exchanges')
      local function strengthen(s,item,times,allowSkip)
        local row=DB_Item_arm.getDataById(tonumber(item.item_template_id))
        if tonumber(row.type)==5 and allowSkip then return {},0 end
        assert(tonumber(row.type)~=5,'经验装备不能强化')
        local fee=DB_Reinforce_fee.getDataById(tonumber(row.strengthenFeeID))
        local u=s.responses['user.getUser'].ret
        local cap=math.floor(tonumber(u.level)*assert(tonumber(row.level_limit_ratio)))
        local va=item.va_item_text or {};item.va_item_text=va
        local level=tonumber(va.armReinforceLevel)or 0
        local spent,steps=0,{}
        for i=1,math.min(times,math.max(0,cap-level))do
          local price=assert(tonumber(fee['coin_lv'..(level+1)]),'缺少强化费用原表')
          assert(price>=0,'强化费用异常')
          if tonumber(u.silver_num)<price then break end
          u.silver_num=tostring(tonumber(u.silver_num)-price)
          level=level+1;spent=spent+price
          steps[#steps+1]={fatal_num='0',cost_num=tostring(price),level_num='1'}
        end
        if #steps>0 then
          va.armReinforceLevel=tostring(level)
          va.armReinforceCost=tostring((tonumber(va.armReinforceCost)or 0)+spent)
        end
        return steps,spent,level,cap
      end
      local function bind(rpc,bulk)
        T.handlers[rpc]=function(args)
          local ok,result=pcall(function()
            require('db/DB_Item_arm');require('db/DB_Reinforce_fee')
            local id=E.int(argN(args,1),1,9007199254740991)
            local times=E.int(argN(args,2,bulk and 10000 or 1),1,10000)
            local s=E.copy(T.state);local changes={}
            if not bulk then
              local Gear=require('original/gear_growth')
              local item,owner,key=Gear.find(s,'arm',id)
              local steps,_,level,cap=strengthen(s,item,times,false)
              assert(#steps>0,level>=cap and '装备已达强化上限'or'贝里不足')
              if owner==s.responses['bag.bagInfo'].ret.arm then changes[key]=E.copy(item)end
              X.receipt(s,rpc,id,#steps);E.commit(T,s,changes)
              return steps
            end
            local hero=assert(s.responses['hero.getAllHeroes'].ret[tostring(id)],'请先选择要强化的伙伴')
            local slots,keys=(hero.equip or {}).arming or {},{}
            for slot,item in pairs(slots)do
              if tonumber(slot)and type(item)=='table'and tonumber(item.item_id)and tonumber(item.item_id)>0 then keys[#keys+1]=slot end
            end
            table.sort(keys,function(a,b)return tonumber(a)<tonumber(b)end)
            assert(#keys>0,'该伙伴没有可强化的装备')
            local byItem,count,spent={},0,0
            for _,slot in ipairs(keys)do
              local item=slots[slot]
              local steps,cost=strengthen(s,item,times,true)
              if #steps>0 then
                byItem[tostring(item.item_id)]=steps;count=count+#steps;spent=spent+cost
              end
            end
            assert(count>0,'贝里不足或装备已达到强化上限')
            X.receipt(s,rpc,id,count)
            local receipt=s.localExchanges.orders[#s.localExchanges.orders];receipt.silverCost=spent
            E.commit(T,s,changes)
            return byItem
          end)
          if not ok then return {err='local_reinforce_rejected',notice=tostring(result):match(':%d+: (.*)')or tostring(result)}end
          return {err='ok',ret=result},function()require('original/gear_growth').sync(T)end
        end
      end
      bind('forge.autoReinforce',false)
      bind('forge.autoReinforceAll',true)
    end

    -- ===== 爬塔：636 层，数据来自 DB_Tower_layer =====
    local function towerLayer(n)
      return dbRow('DB_Tower_layer', n)
    end
    local function towerState(T)
      local st=T.state
      st.zzTower=st.zzTower or {layer=1, max=1}
      return st.zzTower
    end

    -- 爬塔：重置（原来缺失，玩家点「重置」直接失败）
    T.handlers['tower.resetTower']=function()
      local ts=towerState(T)
      local before=ts.layer
      ts.layer=1
      pcall(function() T.save() end)
      pcall(rlog,string.format('TOWER_RESET layer %d -> 1',before))
      return {err='ok',ret={
        layer='1', cur_layer='1', max_layer=tostring(ts.max or 1),
        sweep_num='99', defeat_num='99', reset_num='1', err='ok',
      }}
    end

    -- 爬塔：领取宝箱层奖励（宝箱层 type=2，items 形如 "60502|4"）
    T.handlers['tower.obtainBoxReward']=function(args)
      local ts=towerState(T)
      local want=tonumber(argN(args,1,0)) or 0
      local layer=nil
      local n=want>0 and want or (ts.layer-1)
      if n<1 then n=1 end
      for off=0,50 do
        local cand=n-off
        if cand>=1 then
          local row=towerLayer(cand)
          if row and tonumber(row.type)==2 then layer=row n=cand break end
        end
        local cand2=n+off
        local row2=towerLayer(cand2)
        if row2 and tonumber(row2.type)==2 then layer=row2 n=cand2 break end
      end
      if not layer then return {err='no_box',notice='没有可领取的宝箱'} end
      ts.box_got=ts.box_got or {}
      local key=tostring(n)
      if ts.box_got[key] then return {err='already',notice='该宝箱已领取'} end
      local reward={item={}}
      pcall(function()
        local belly=tonumber(layer.belly) or 0
        reward.silver=tostring(belly*10)
        local raw=layer.items
        if type(raw)=='string' then
          for tid,num in raw:gmatch('(%-?%d+)|(%-?%d+)') do
            local t=tonumber(tid)
            if t and t>0 then
              reward.item[#reward.item+1]={item_id=tid,item_template_id=tid,item_num=num}
            end
          end
        end
      end)
      pcall(function()
        local X=require('original/exchanges')
        local items=reward.item or {}
        if #items>0 then
          local vals={}
          for _,it in ipairs(items) do vals[#vals+1]={7,tonumber(it.item_id),tonumber(it.item_num)} end
          pcall(X.apply,T.state,vals,1,{})
        end
        T.save()
      end)
      ts.box_got[key]=true
      pcall(rlog,'TOWER_BOX 领取 layer='..n..' items='..#(reward.item or {}))
      return {err='ok',ret={err='ok',layer=tostring(n),reward=reward}}
    end
    local function towerReward(layer)
      local belly=tonumber(layer.belly) or 0
      local items={}
      local raw=layer.items
      if type(raw)=='string' then
        for tid,num in raw:gmatch('(%-?%d+)|(%-?%d+)') do
          local t=tonumber(tid)
          if t and t>0 then
            items[#items+1]={item_id=tid,item_template_id=tid,item_num=num}
          end
        end
      end
      return {exp='0',silver=tostring(belly),soul='0',item=items,hero={}},belly,items
    end

    T.handlers['tower.getTowerInfo']=function()
      local ts=towerState(T)
      return {err='ok',ret={
        layer=tostring(ts.layer), max_layer=tostring(ts.max),
        cur_layer=tostring(ts.layer), tower_layer=tostring(ts.layer),
        sweep_num='99', defeat_num='99', reset_num='1', err='ok',
      }}
    end

    T.handlers['tower.enterLevel']=function(args)
      local n=tonumber(argN(args,1,1)) or 1
      local layer=towerLayer(n)
      if not layer then return {err='no_layer',notice='层数不存在'} end
      pcall(rlog,'TOWER_ENTER layer='..n..' stronghold='..tostring(layer.stronghold))
      return {err='ok',ret={
        layer=tostring(n), stronghold=tostring(layer.stronghold),
        need_level=tostring(layer.needLevel or 1), layer_name=tostring(layer.layerName or ''),
        err='ok',
      }}
    end

    local function towerFight(T,args)
      local ts=towerState(T)
      local n=tonumber(argN(args,1,ts.layer)) or ts.layer
      local layer=towerLayer(n)
      if not layer then return {err='no_layer',notice='层数不存在'} end
      local sh=tonumber(layer.stronghold) or 0
      local ok,packed,won=withTrimmedFormation(T,function()
        return T.routeFight261(1,buildPeer(T,sh,'simple'))
      end,nil,false)
      if not (ok and type(packed)=='string') then
        plog('爬塔战斗失败 layer='..n..': '..tostring(packed):sub(1,120))
        return {err='tower_battle_failed',notice='战斗生成失败'}
      end
      local reward,belly,items=towerReward(layer)
      if won then
        pcall(function()
          local st=T.state
          local u=st.responses['user.getUser'].ret
          if belly>0 then u.silver_num=tostring((tonumber(u.silver_num) or 0)+belly) end
          local X=require('original/exchanges')
          for _,it in ipairs(items) do X.apply(st,{{7,tonumber(it.item_id),tonumber(it.item_num)}},1,{}) end
          T.save()
        end)
        ts.layer=math.max(ts.layer,n+1)
        ts.max=math.max(ts.max,n)
        pcall(function() T.save() end)
      end
      pcall(rlog,string.format('TOWER_FIGHT layer=%d won=%s belly=%d items=%d',
        n,tostring(won),belly,#items))
      return {err='ok',ret={
        fightRet=packed, err='ok', appraisal=won and 'SSS' or 'F',
        getscore=won and '3' or '0', cd='0',
        reward=reward, extra_reward={}, layer=tostring(n),
        next_layer=tostring(n+1), brid=tostring(100000+n),
      }}
    end
    T.handlers['tower.atkOvermatch']=function(a) return towerFight(T,a) end
    T.handlers['tower.defeatMonster']=function(a) return towerFight(T,a) end
    -- 爬塔商店（DB_Tower_shop: id, items, costPrison, limitType, baseNum, levelLimit, position）
    local function towerShopRows()
      local rows={}
      if not pcall(require,'db/DB_Tower_shop') then return rows end
      local m=_G.DB_Tower_shop
      if type(m)~='table' then return rows end
      for k,v in pairs(m) do
        if type(v)=='table' and k~='_M' and k~='keys' and k~='keys_revert' then
          for kk,vv in pairs(v) do
            local id=tostring(kk):match('^id_(%d+)$')
            if id then rows[#rows+1]=tonumber(id) end
          end
        end
      end
      table.sort(rows)
      return rows
    end

    T.handlers['zzoff.tower.getTowerShopInfo']=function()
      local list={}
      for _,id in ipairs(towerShopRows()) do
        local r=dbRow('DB_Tower_shop',id)
        if r then
          list[#list+1]={id=tostring(id),items=tostring(r.items or ''),
            cost=tostring(r.costPrison or 0),limit_type=tostring(r.limitType or 0),
            base_num=tostring(r.baseNum or 1),level_limit=tostring(r.levelLimit or 0),
            position=tostring(r.position or 0)}
        end
      end
      return {err='ok',ret={goods_list=list, shop_list=list, err='ok'}}
    end

    T.handlers['zzoff.tower.buyTowerGood']=function(args)
      local goodsId=tonumber(argN(args,1,0))
      local r=goodsId and dbRow('DB_Tower_shop',goodsId) or nil
      if not r then return {err='no_goods',notice='商品不存在'} end
      local cost=tonumber(r.costPrison) or 0
      local ts=towerState(T)
      ts.prison=ts.prison or 0
      if ts.prison<cost then return {err='no_prison',notice='爬塔币不足'} end
      ts.prison=ts.prison-cost
      pcall(function() T.save() end)
      pcall(rlog,string.format('TOWERSHOP buy id=%d cost=%d left=%d',goodsId,cost,ts.prison))
      return {err='ok',ret={err='ok', items=tostring(r.items or ''),
        reward={exp='0',silver='0',soul='0',item={},hero={}}}}
    end

    -- 扫荡：按已通关层数发 prison 点
    T.handlers['tower.sweep']=function(args)
      local times=math.max(1,math.min(tonumber(argN(args,1,1)) or 1,10))
      local ts=towerState(T)
      local gain=0
      for i=1,times do
        local layer=towerLayer(ts.max)
        gain=gain+(tonumber(layer and layer.prison) or 0)
      end
      ts.prison=(ts.prison or 0)+gain
      pcall(function() T.save() end)
      pcall(rlog,string.format('TOWER_SWEEP times=%d gain=%d total=%d',times,gain,ts.prison))
      return {err='ok',ret={err='ok',prison=tostring(ts.prison),
        reward={exp='0',silver='0',soul='0',item={},hero={}}}}
    end
    T.handlers['tower.obtainSweepReward']=function(a) return T.handlers['tower.sweep'](a) end
    T.handlers['tower.endSweep']=function(a) return T.handlers['tower.sweep'](a) end
    plog('爬塔商店与扫荡 已接入')
    T.handlers['tower.leaveTowerLv']=function() return {err='ok',ret={}} end
    T.handlers['tower.leaveTower']=function() return {err='ok',ret={}} end
    plog('爬塔 已接入（真实据点+原值奖励）')

    -- 临时：导出加密表在运行期的真实字段
    T.handlers['zz.dumpTables']=function()
      local function dump(name,rowId)
        if not pcall(require,'db/'..name) then
          pcall(rlog,'DUMP '..name..' 加载失败') return
        end
        local m=_G[name]
        if type(m)~='table' or type(m.getDataById)~='function' then
          pcall(rlog,'DUMP '..name..' 无 getDataById') return
        end
        local ok,row=pcall(m.getDataById,rowId)
        if not (ok and type(row)=='table') then
          pcall(rlog,'DUMP '..name..' 行'..tostring(rowId)..'不存在') return
        end
        local parts={}
        for k,v in pairs(row) do parts[#parts+1]=tostring(k)..'='..tostring(v) end
        table.sort(parts)
        pcall(rlog,'DUMP '..name..'#'..tostring(rowId)..' :: '..table.concat(parts,', '))
      end
      -- 先导出模块自带的字段顺序表
      for _,nm in ipairs({'DB_Sign_reward','DB_Normal_sign','DB_Activitycopy','DB_Tower_shop','DB_Airland_cell','DB_Airland_gift','DB_Airland_shop','DB_Airland_shell'}) do
        if pcall(require,'db/'..nm) then
          local m=_G[nm]
          if type(m)=='table' and type(m.keys)=='table' then
            local parts={}
            for i,v in ipairs(m.keys) do parts[#parts+1]=i..'='..tostring(v) end
            pcall(rlog,'KEYS '..nm..' :: '..table.concat(parts,', '))
          else
            pcall(rlog,'KEYS '..nm..' :: 模块无 keys 字段')
          end
        end
      end
      pcall(function()
        if pcall(require,'db/DB_Activitycopy') then
          local m=_G.DB_Activitycopy
          local found=0
          for i=1,200 do
            local ok,r=pcall(m.getDataById,i)
            if ok and type(r)=='table' then
              found=found+1
              if found<=4 then
                pcall(rlog,string.format('ACOPYROW id=%d name=%s fort=%s belly=%s drop=%s lv=%s times=%s',
                  i,tostring(r.name),tostring(r.fort_ids),tostring(r.belly),tostring(r.drop),
                  tostring(r.limit_lv or r.levellimit),tostring(r.times_num)))
              end
            end
          end
          pcall(rlog,'ACOPYTOTAL '..found)
        end
      end)
      pcall(function()
        if pcall(require,'db/DB_Activitycopy') then
          local m=_G.DB_Activitycopy
          local names={}
          for k,v in pairs(m or {}) do
            names[#names+1]=tostring(k)..':'..type(v)
          end
          table.sort(names)
          pcall(rlog,'ACOPYMOD :: '..table.concat(names,', '))
          -- 找内部数据表并列出键
          for k,v in pairs(m or {}) do
            if type(v)=='table' then
              local ks={}
              for kk in pairs(v) do ks[#ks+1]=tostring(kk) end
              if #ks>0 then
                table.sort(ks)
                pcall(rlog,'ACOPYTBL '..tostring(k)..' n='..#ks..' :: '..table.concat(ks,',',1,math.min(6,#ks)))
              end
            end
          end
        end
      end)
      pcall(function()
        if pcall(require,'db/DB_Activitycopy') then
          local m=_G.DB_Activitycopy
          local t=m.Activitycopy or {}
          local ids={}
          for k in pairs(t) do
            local num=tostring(k):match('^id_(%d+)$')
            if num then ids[#ids+1]=tonumber(num) end
          end
          table.sort(ids)
          for _,id in ipairs(ids) do
            local r=dbRow('DB_Activitycopy',id)
            if r then
              pcall(rlog,string.format('ACR id=%d name=%s lv=%s fort=%s belly=%s drop=%s times=%s',
                id,tostring(r.name),tostring(r.limit_lv or r.levellimit),
                tostring(r.fort_ids),tostring(r.belly),tostring(r.drop),tostring(r.times_num)))
            end
          end
        end
      end)
      pcall(function()
        for _,nm in ipairs({'DB_Airland_cell','DB_Airland_gift','DB_Airland_shop'}) do
          if pcall(require,'db/'..nm) then
            local m=_G[nm]
            for k,v in pairs(m or {}) do
              if type(v)=='table' and k~='_M' then
                local ks={}
                for kk in pairs(v) do ks[#ks+1]=tostring(kk) end
                if #ks>0 then
                  table.sort(ks)
                  pcall(rlog,'AIRTBL '..nm..'.'..tostring(k)..' n='..#ks..' :: '..table.concat(ks,',',1,math.min(5,#ks)))
                end
              end
            end
          end
        end
      end)
      pcall(function()
        local mods={}
        for k,v in pairs(_G) do
          if type(k)=='string' and k:sub(1,3)=='DB_' and type(v)=='table' then
            mods[#mods+1]=k
          end
        end
        table.sort(mods)
        pcall(rlog,'DBMODCOUNT '..#mods)
        pcall(rlog,'DBMODS '..table.concat(mods,','))
      end)
      pcall(function()
        if pcall(require,'db/DB_Drop') then
          local m=_G.DB_Drop
          if type(m)=='table' and type(m.keys)=='table' then
            local parts={}
            for i,v in ipairs(m.keys) do parts[#parts+1]=i..'='..tostring(v) end
            pcall(rlog,'DROPKEYS :: '..table.concat(parts,', '))
          end
          if type(m)=='table' and type(m.getDataById)=='function' then
            local ok,r=pcall(m.getDataById,160019)
            if ok and type(r)=='table' then
              local parts={}
              for k,v in pairs(r) do parts[#parts+1]=tostring(k)..'='..tostring(v) end
              table.sort(parts)
              pcall(rlog,'DROPROW160019 :: '..table.concat(parts,', '))
            else
              pcall(rlog,'DROPROW160019 不存在')
            end
          end
        else
          pcall(rlog,'DB_Drop 加载失败')
        end
      end)
      pcall(function()
        if pcall(require,'db/DB_Drop') then
          local m=_G.DB_Drop
          local t=m.Drop or m
          local ids={}
          for k in pairs(t) do
            local num=tostring(k):match('^id_(%d+)$')
            if num then ids[#ids+1]=tonumber(num) end
          end
          table.sort(ids)
          pcall(rlog,'DROPCOUNT '..#ids)
          if ids[1] then
            pcall(rlog,string.format('DROPRANGE %d..%d',ids[1],ids[#ids]))
            local ok,r=pcall(m.getDataById,ids[1])
            if ok and type(r)=='table' then
              local parts={}
              for k,v in pairs(r) do parts[#parts+1]=tostring(k)..'='..tostring(v) end
              table.sort(parts)
              pcall(rlog,'DROPFIRST :: '..table.concat(parts,', '))
            end
          end
        end
      end)
      pcall(function()
        if pcall(require,'db/DB_Drop') then
          local m=_G.DB_Drop
          local names={}
          for k,v in pairs(m or {}) do names[#names+1]=tostring(k)..':'..type(v) end
          table.sort(names)
          pcall(rlog,'DROPMOD :: '..table.concat(names,', '))
          for k,v in pairs(m or {}) do
            if type(v)=='table' then
              local ks={}
              for kk in pairs(v) do ks[#ks+1]=tostring(kk) end
              if #ks>0 then
                table.sort(ks)
                pcall(rlog,'DROPTBL '..tostring(k)..' n='..#ks..' :: '..table.concat(ks,',',1,math.min(4,#ks)))
              end
            end
          end
        end
      end)
      pcall(function()
        -- 1) Drop 表某行格式
        if pcall(require,'db/DB_Drop') then
          local m=_G.DB_Drop
          local t=m.Drop or {}
          for k,v in pairs(t) do
            local parts={}
            for kk,vv in pairs(v) do parts[#parts+1]=tostring(kk)..'='..tostring(vv) end
            table.sort(parts)
            pcall(rlog,'DROWSAMPLE '..tostring(k)..' :: '..table.concat(parts,', '):sub(1,200))
            break
          end
        end
        -- 2) 160019 在哪些物品表里
        for _,tbl in ipairs({'DB_Item_normal','DB_Item_arm','DB_Item_card','DB_Item_fragment',
                             'DB_Equip','DB_Item'}) do
          if pcall(require,'db/'..tbl) then
            local mm=_G[tbl]
            if type(mm)=='table' and type(mm.getDataById)=='function' then
              local ok,r=pcall(mm.getDataById,160019)
              pcall(rlog,'ITEMCHK '..tbl..' exists='..tostring(ok and r~=nil))
            end
          end
        end
      end)
      pcall(function()
        -- 空岛格子 4 的完整配置
        local c=dbRow('DB_Airland_cell',4)
        if c then
          local parts={}
          for k,v in pairs(c) do parts[#parts+1]=tostring(k)..'='..tostring(v) end
          table.sort(parts)
          pcall(rlog,'AIRCELL4 :: '..table.concat(parts,', '):sub(1,220))
        end
        -- 219102 是否是 Drop 行
        if pcall(require,'db/DB_Drop') then
          local t=_G.DB_Drop.Drop or {}
          local r=t['219102'] or t[219102]
          pcall(rlog,'AIRDROP219102 exists='..tostring(r~=nil))
          if r then
            local parts={}
            for k,v in pairs(r) do parts[#parts+1]=tostring(k)..'='..tostring(v) end
            pcall(rlog,'AIRDROPROW :: '..table.concat(parts,', '):sub(1,220))
          end
        end
      end)
      pcall(function()
        for _,nm in ipairs({'DB_Giftlevel','DB_Timelimit_gift_level'}) do
          if pcall(require,'db/'..nm) then
            local m=_G[nm]
            if type(m)=='table' and type(m.keys)=='table' then
              local parts={}
              for i,v in ipairs(m.keys) do parts[#parts+1]=i..'='..tostring(v) end
              pcall(rlog,'GIFTKEYS '..nm..' :: '..table.concat(parts,', '):sub(1,200))
            end
            for k,v in pairs(m or {}) do
              if type(v)=='table' and k~='_M' and k~='keys' and k~='keys_revert' then
                local ks={}
                for kk in pairs(v) do ks[#ks+1]=tostring(kk) end
                if #ks>0 and k~='keys' and k~='keys_revert' then
                  table.sort(ks)
                  pcall(rlog,'GIFTTBL '..nm..'.'..tostring(k)..' n='..#ks..' :: '..table.concat(ks,',',1,math.min(4,#ks)))
                end
              end
            end
          else
            pcall(rlog,'GIFTLOADFAIL '..nm)
          end
        end
      end)
      pcall(function()
        if pcall(require,'db/DB_Timelimit_gift_level') then
          local m=_G.DB_Timelimit_gift_level
          local t=m.Timelimit_gift_level or {}
          local ids={}
          for k in pairs(t) do
            local n=tostring(k):match('^id_(%d+)$')
            if n then ids[#ids+1]=tonumber(n) end
          end
          table.sort(ids)
          for _,id in ipairs(ids) do
            local ok,r=pcall(m.getDataById,id)
            if ok and type(r)=='table' then
              pcall(rlog,string.format('GIFTROW id=%d name=%s need_lv=%s rmb=%s reward=%s',
                id,tostring(r.name),tostring(r.need_level),tostring(r.rmb),tostring(r.reward)))
            end
          end
        end
      end)
      pcall(function()
        local r=dbRow('DB_Timelimit_gift_level',201)
        if r and type(r.reward)=='table' then
          local parts={}
          for k,v in pairs(r.reward) do
            if type(v)=='table' then
              local sub={}
              for kk,vv in pairs(v) do sub[#sub+1]=tostring(kk)..'='..tostring(vv) end
              parts[#parts+1]=tostring(k)..'{'..table.concat(sub,',')..'}'
            else
              parts[#parts+1]=tostring(k)..'='..tostring(v)
            end
          end
          pcall(rlog,'REWARDSTRUCT :: '..table.concat(parts,' | '):sub(1,260))
        elseif r then
          pcall(rlog,'REWARDSTRUCT type='..type(r.reward)..' val='..tostring(r.reward):sub(1,120))
        end
      end)
      pcall(function()
        if pcall(require,'db/DB_Drop') then
          local t=_G.DB_Drop.Drop or {}
          for _,gid in ipairs({160019,219102}) do
            local forms={tostring(gid),'id_'..gid}
            for _,key in ipairs(forms) do
              local r=t[key]
              if type(r)=='table' then
                local parts={}
                for k,v in pairs(r) do
                  if type(v)=='table' then
                    local sub={}
                    for kk,vv in pairs(v) do sub[#sub+1]=tostring(kk)..'='..tostring(vv) end
                    parts[#parts+1]=tostring(k)..'{'..table.concat(sub,',')..'}'
                  else
                    parts[#parts+1]=tostring(k)..'='..tostring(v)
                  end
                end
                pcall(rlog,'DROPKEY '..key..' :: '..table.concat(parts,' | '):sub(1,200))
              end
            end
          end
          -- 顺便看 Drop 里某行 dropTb 的真实格式
          local any=nil
          for k,v in pairs(t) do if type(v)=='table' then any=v break end end
          if any and type(any.dropTb)=='table' then
            local sub={}
            for kk,vv in pairs(any.dropTb) do
              if type(vv)=='table' then
                local s2={}
                for a,b in pairs(vv) do s2[#s2+1]=tostring(a)..'='..tostring(b) end
                sub[#sub+1]=tostring(kk)..'{'..table.concat(s2,',')..'}'
              else
                sub[#sub+1]=tostring(kk)..'='..tostring(vv)
              end
            end
            pcall(rlog,'DROPTBFMT :: '..table.concat(sub,' | '):sub(1,220))
          end
        end
      end)
      pcall(function()
        for _,nm in ipairs({'DB_Jungle_explore_config','DB_Jungle_explore_task',
                            'DB_Castle_explore','DB_Succinite_base'}) do
          if pcall(require,'db/'..nm) then
            local m=_G[nm]
            if type(m)=='table' and type(m.keys)=='table' then
              local parts={}
              for i,v in ipairs(m.keys) do parts[#parts+1]=i..'='..tostring(v) end
              pcall(rlog,'JKEYS '..nm..' :: '..table.concat(parts,', '):sub(1,190))
            else
              pcall(rlog,'JKEYS '..nm..' :: 无keys')
            end
            local t=m and m[nm:gsub('DB_','')]
            if type(t)=='table' then
              local n=0
              for _ in pairs(t) do n=n+1 end
              pcall(rlog,'JROWS '..nm..' = '..n)
            end
          end
        end
      end)
      pcall(function()
        local r=dbRow('DB_Jungle_explore_task',2)
        if r then
          local parts={}
          for k,v in pairs(r) do
            local vs
            if type(v)=='table' then
              local sub={}
              for kk,vv in pairs(v) do
                if type(vv)=='table' then
                  local s3={}
                  for a,b in pairs(vv) do s3[#s3+1]=tostring(a)..'='..tostring(b) end
                  sub[#sub+1]=tostring(kk)..'{'..table.concat(s3,',')..'}'
                else
                  sub[#sub+1]=tostring(kk)..'='..tostring(vv)
                end
              end
              vs='{'..table.concat(sub,',')..'}'
            else
              vs=tostring(v)
            end
            parts[#parts+1]=tostring(k)..'='..vs
          end
          table.sort(parts)
          pcall(rlog,'JTASK2 :: '..table.concat(parts,' | '):sub(1,300))
        end
      end)
      pcall(function()
        local r=dbRow('DB_Castle_explore',1)
        if r then
          local function fmt(v)
            if type(v)~='table' then return tostring(v) end
            local sub={}
            for kk,vv in pairs(v) do
              if type(vv)=='table' then
                local s3={}
                for a,b in pairs(vv) do s3[#s3+1]=tostring(a)..'='..tostring(b) end
                sub[#sub+1]=tostring(kk)..'{'..table.concat(s3,',')..'}'
              else
                sub[#sub+1]=tostring(kk)..'='..tostring(vv)
              end
            end
            return '{'..table.concat(sub,',')..'}'
          end
          pcall(rlog,'CASTLECFG reward_floor='..fmt(r.reward_floor):sub(1,150))
          pcall(rlog,'CASTLECFG reward_battle='..fmt(r.reward_battle):sub(1,150))
          pcall(rlog,'CASTLECFG treasure_free='..fmt(r.treasure_free):sub(1,150))
        end
      end)
      pcall(function()
        local R=require('original/roster282')
        local fmt=T.responses['formation.getFormation'].ret
        local ks={}
        for k in pairs(fmt) do ks[#ks+1]=tostring(k) end
        pcall(rlog,'POSKEY formation_keys='..table.concat(ks,','))
        for _,k in ipairs({'0','1','2','3'}) do
          local ok,v=pcall(R.positionOfKey,fmt,k)
          pcall(rlog,'POSKEY key='..k..' -> '..tostring(ok and v or 'ERR'))
        end
      end)
      dump('DB_Sign_reward',1)
      dump('DB_Normal_sign',1)
      dump('DB_Activitycopy',1)
      return {err='ok',ret={}}
    end
    plog('已装表字段导出接口')

    -- 把自测挂到"进战斗前"这个时机（此时面板一定就绪）
    do

      T.handlers['formation.getFormation']=function()
        pcall(function()
          if not selfTestDone then pcall(runSelfTest,T,true) end
        end)
        local res=assert(T.responses['formation.getFormation'],'formation response missing')
        return res
      end
    end

    -- ===== 神秘空岛：掷骰子走格子（结构来自抓包 airlandexplore.getUserInfo）=====
    local function airlandState(T)
      local st=T.state
      if type(st.zzAirland)~='table' or not tonumber(st.zzAirland.round) or not tonumber(st.zzAirland.cell) then
        st.zzAirland={round=1,cell=1,dice=5,shells=0,mileage=0,cells={}}
      end
      local a=st.zzAirland
      a.dice=tonumber(a.dice) or 5
      a.shells=tonumber(a.shells) or 0
      a.mileage=tonumber(a.mileage) or 0
      a.cells=a.cells or {}
      return a
    end

    T.handlers['airlandexplore.getUserInfo']=function()
      local a=airlandState(T)
      local cells={}
      for k,v in pairs(a.cells) do cells[tostring(k)]=v end
      return {err='ok',ret={
        basic={
          round_no=tostring(a.round), cell_no=tostring(a.cell),
          dice_cnt=tostring(a.dice), dice_buy_cnt='0',
          lucky_dice_cnt='0', lucky_dice_buy_cnt='0',
          mileage=tostring(a.mileage), rank='0',
        },
        cells=cells,
        round_reward={['1']='0'},
        buy_item={},
      }}
    end

    T.handlers['airlandexplore.getShellsInfo']=function()
      local a=airlandState(T)
      return {err='ok',ret={have={}, exchange={}, shell_buy_cnt=tostring(a.shells)}}
    end

    T.handlers['airlandexplore.getShopInfo']=function()
      return {err='ok',ret={}}
    end

    -- 掷骰子/探索：按 DB_Airland_cell 的 cell_type 与 drop_id 结算
    local function airlandRoll(T,steps)
      local a=airlandState(T)
      if a.dice<=0 then
        return {err='no_dice',notice='骰子不足'}
      end
      steps=tonumber(steps) or 1
      a.dice=a.dice-1
      local target=a.cell+steps
      local cellRow=dbRow('DB_Airland_cell',target)
      local ctype=cellRow and tostring(cellRow.cell_type) or '0'
      local dropId=cellRow and tonumber(cellRow.drop_id) or 0
      a.cells[target]={ctype,'1'}
      a.cell=target
      -- 按内嵌原表掉落组发奖
      local items={}
      local baked=ZZ_DROP and ZZ_DROP[tonumber(dropId)]
      if type(baked)=='table' then
        for i=1,#baked,3 do
          if baked[i]==7 then
            items[#items+1]={item_id=tostring(baked[i+1]),item_template_id=tostring(baked[i+1]),item_num=tostring(baked[i+2])}
          end
        end
      end
      if #items>0 then
        pcall(function()
          local X=require('original/exchanges')
          for _,it in ipairs(items) do
            X.apply(T.state,{{7,tonumber(it.item_id),tonumber(it.item_num)}},1,{})
          end
        end)
      end
      pcall(function() T.save() end)
      pcall(rlog,string.format('AIRLAND roll steps=%d -> cell=%d type=%s drop=%d dice=%d',
        steps,target,ctype,dropId,a.dice))
      return {err='ok',ret={
        cell_no=tostring(target), cell_type=ctype,
        dice_cnt=tostring(a.dice), drop_id=tostring(dropId),
        reward={exp='0',silver='0',soul='0',item=items,hero={}},
        err='ok',
      }}
    end
    T.handlers['airlandexplore.rollDice']=function(x) return airlandRoll(T,argN(x,1,1)) end
    T.handlers['airlandexplore.explore']=function(x) return airlandRoll(T,argN(x,1,1)) end
    T.handlers['airlandexplore.doEvent']=function(x) return airlandRoll(T,argN(x,1,1)) end
    plog('神秘空岛 已接入（读接口+掷骰子）')

    -- ===== 免费内购：所有充值类礼包点了就领，不扣真实货币，不扣游戏币 =====
    local function itemValid(tid)
      if not tid or tid<=0 then return false end
      for _,tbl in ipairs({'DB_Item_arm','DB_Item_normal','DB_Item'}) do
        if pcall(require,'db/'..tbl) then
          local mod=_G[tbl]
          if type(mod)=='table' and type(mod.getDataById)=='function' then
            local ok,r=pcall(mod.getDataById,tid)
            if ok and r then return true end
          end
        end
      end
      return false
    end

    -- reward 字段可能是 table（{item_id,num} 列表）或字符串
    -- ===== 战斗探索：DB_Combat_explore_level（62 关，stronghold_id + 三元组奖励）=====
    local function combatExploreState(T)
      local st=T.state
      st.zzCombatExplore=st.zzCombatExplore or {cleared={}}
      return st.zzCombatExplore
    end

    local function combatExploreRow(id)
      return dbRow('DB_Combat_explore_level',id)
    end

    T.handlers['combatexplore.getInfo']=function()
      local ce=combatExploreState(T)
      local list={}
      for id=1,80 do
        local r=combatExploreRow(id)
        if r then
          list[#list+1]={id=tostring(id), level=tostring(r.level or id),
            stronghold=tostring(r.stronghold_id or 0),
            difficulty=tostring(r.difficulty or 1),
            require=tostring(r.require_resistance or 0),
            cleared=(ce.cleared[id] and '1' or '0')}
        end
      end
      return {err='ok',ret={level_list=list, copy_list=list, err='ok'}}
    end

    local function combatExploreFight(T,args)
      local id=tonumber(argN(args,1,1)) or 1
      local r=combatExploreRow(id)
      if not r then return {err='no_level',notice='关卡不存在'} end
      local sh=tonumber(r.stronghold_id) or 0
      local ok,packed,won=withTrimmedFormation(T,function()
        return T.routeFight261(1,buildPeer(T,sh,'simple'))
      end,nil,false)
      if not (ok and type(packed)=='string') then
        pcall(rlog,'COMBATEXPLORE 战斗生成失败 id='..id..': '..tostring(packed):sub(1,100))
        return {err='battle_failed',notice='战斗生成失败'}
      end
      -- 奖励三元组解析
      local items={}
      local rw=r.reward
      if type(rw)=='table' then
        for _,e in ipairs(rw) do
          if type(e)=='table' and tonumber(e[2]) and tonumber(e[3]) then
            items[#items+1]={item_id=tostring(e[2]),item_template_id=tostring(e[2]),item_num=tostring(e[3])}
          end
        end
      end
      if won then
        local ce=combatExploreState(T)
        ce.cleared[id]=true
        pcall(function()
          local X=require('original/exchanges')
          for _,it in ipairs(items) do
            if pcall(X.apply,T.state,{{7,tonumber(it.item_id),tonumber(it.item_num)}},1,{}) then end
          end
          T.save()
        end)
      end
      pcall(rlog,string.format('COMBATEXPLORE id=%d fort=%d items=%d won=%s',id,sh,#items,tostring(won)))
      return {err='ok',ret={fightRet=packed, err='ok',
        appraisal=won and 'SSS' or 'F', getscore=won and '3' or '0', cd='0',
        reward={exp='0',silver='0',soul='0',item=items,hero={}},
        extra_reward={}, brid=tostring(300000+id)}}
    end
    T.handlers['combatexplore.atk']=function(a) return combatExploreFight(T,a) end
    T.handlers['combatexplore.doBattle']=function(a) return combatExploreFight(T,a) end
    T.handlers['combatexplore.atkLevel']=function(a) return combatExploreFight(T,a) end
    plog('战斗探索 已接入（DB_Combat_explore_level）')

    -- ===== 岛屿探索：DB_Island_explore_config（每日次数+4档终极宝箱）=====
    local function islandState(T)
      local st=T.state
      st.zzIsland=st.zzIsland or {exp=0, boxes={}, acts=0}
      return st.zzIsland
    end
    local function islandCfg()
      return dbRow('DB_Island_explore_config',1)
    end

    T.handlers['islandexplore.getInfo']=function()
      local cfg=islandCfg()
      local isl=islandState(T)
      local boxes={}
      for i=1,4 do
        boxes[tostring(i)]=(((isl.boxes or {})[tostring(i)]) or '0')
      end
      return {err='ok',ret={
        everyday_free_act_num=tostring(cfg and cfg.everyday_free_act_num or 2),
        gold_seckill_num=tostring(cfg and cfg.gold_seckill_num or 0),
        gold_privilege_num=tostring(cfg and cfg.gold_privilege_num or 0),
        adv_pass_num=tostring(cfg and cfg.adv_pass_num or 0),
        act_exp=tostring(isl.exp or 0),
        box_reward=boxes,
        box_state=boxes,
        stage='1',
        err='ok',
      }}
    end

    T.handlers['islandexplore.getAdvanceInfo']=function()
      local cfg=islandCfg()
      local isl=islandState(T)
      return {err='ok',ret={
        adv_pass_num=tostring(cfg and cfg.adv_pass_num or 0),
        act_exp=tostring(isl.exp or 0),
        buy_adv='0', err='ok',
      }}
    end

    -- 领取终极宝箱（1~4 档，奖励来自 ultimate_box_rewardN）
    local function islandBox(T,args)
      local raw=tonumber(argN(args,1,0))
      if not raw or raw~=math.floor(raw) or raw<1 or raw>4 then
        return {err='invalid_box',notice='宝箱编号无效'}
      end
      local idx=raw
      local cfg=islandCfg()
      local isl=islandState(T)
      if isl.boxes[tostring(idx)]=='1' then
        return {err='already',notice='已领取'}
      end
      local rw=cfg and cfg['ultimate_box_reward'..idx]
      local items={}
      if type(rw)=='table' then
        for _,e in ipairs(rw) do
          if type(e)=='table' and tonumber(e[2]) and tonumber(e[3]) then
            items[#items+1]={item_id=tostring(e[2]),item_template_id=tostring(e[2]),item_num=tostring(e[3])}
          end
        end
      end
      isl.boxes[tostring(idx)]='1'
      if #items>0 then
        pcall(function()
          local X=require('original/exchanges')
          for _,it in ipairs(items) do
            pcall(X.apply,T.state,{{7,tonumber(it.item_id),tonumber(it.item_num)}},1,{})
          end
          T.save()
        end)
      end
      pcall(rlog,string.format('ISLANDBOX idx=%d items=%d',idx,#items))
      return {err='ok',ret={
        reward={exp='0',silver='0',soul='0',item=items,hero={}},
        extra_reward={}, box_state=tostring(idx), err='ok',
      }}
    end
    T.handlers['islandexplore.fetchBoxReward']=function(a) return islandBox(T,a) end
    T.handlers['islandexplore.receiveBox']=function(a) return islandBox(T,a) end
    if not rawget(T.handlers,'islandexplore.buySeckill') then
      T.handlers['islandexplore.buySeckill']=function()return {err='local_product_unavailable',notice='该离线商品未开放，未扣款'}end
    end
    if not rawget(T.handlers,'islandexplore.buyPrivilege') then
      T.handlers['islandexplore.buyPrivilege']=function()return {err='local_product_unavailable',notice='该离线商品未开放，未扣款'}end
    end
    plog('岛屿探索 已接入（每日次数+4档宝箱原表）')

    -- ===== 丛林探索：DB_Jungle_explore_config(3) + Jungle_explore_task(8) =====
    local function jungleState(T)
      local st=T.state
      st.zzJungle=st.zzJungle or {poi=0, draws=0, tasks={}}
      return st.zzJungle
    end

    local function jungleRewardItems(rw)
      local items={}
      if type(rw)=='table' then
        for _,e in ipairs(rw) do
          if type(e)=='table' and tonumber(e[2]) and tonumber(e[3]) then
            items[#items+1]={item_id=tostring(e[2]),item_template_id=tostring(e[2]),item_num=tostring(e[3])}
          end
        end
      end
      return items
    end

    T.handlers['jungleexplore.getInfo']=function()
      local cfg=dbRow('DB_Jungle_explore_config',1)
      local jg=jungleState(T)
      return {err='ok',ret={
        poi=tostring(jg.poi or 0),
        draw_num=tostring(jg.draws or 0),
        difficulty_num=tostring(cfg and cfg.difficulty_num or 1),
        enemy_level=tostring(cfg and cfg.enemy_level or 1),
        consume_num=tostring(cfg and cfg.consume_num or 0),
        buy_draw_price=tostring(cfg and cfg.buy_draw_price or 0),
        win_poi=tostring(cfg and cfg.win_poi or 0),
        err='ok',
      }}
    end

    T.handlers['jungleexplore.getTaskInfo']=function()
      local jg=jungleState(T)
      local list={}
      for id=1,30 do
        local r=dbRow('DB_Jungle_explore_task',id)
        if r then
          list[#list+1]={
            id=tostring(id),
            desc=tostring(r.desc or ''),
            request=tostring(r.task_request or ''),
            claimed=(jg.tasks[tostring(id)] and '1' or '0'),
          }
        end
      end
      return {err='ok',ret={task_list=list, tasks=list, err='ok'}}
    end

    local function jungleFetchTask(T,args)
      local id=tonumber(argN(args,1,0))
      local r=id and dbRow('DB_Jungle_explore_task',id) or nil
      if not r then return {err='no_task',notice='任务不存在'} end
      local jg=jungleState(T)
      if jg.tasks[tostring(id)] then return {err='already',notice='已领取'} end
      local items=parseRewardAny(r.task_reward)
      jg.tasks[tostring(id)]='1'
      if #items>0 then
        pcall(function()
          local X=require('original/exchanges')
          for _,it in ipairs(items) do
            pcall(X.apply,T.state,{{7,tonumber(it.item_id),tonumber(it.item_num)}},1,{})
          end
          T.save()
        end)
      end
      pcall(rlog,string.format('JUNGLETASK id=%d items=%d',id,#items))
      return {err='ok',ret={reward={exp='0',silver='0',soul='0',item=items,hero={}},
        extra_reward={}, err='ok'}}
    end
    T.handlers['jungleexplore.fetchTaskReward']=function(a) return jungleFetchTask(T,a) end
    T.handlers['jungleexplore.receiveTask']=function(a) return jungleFetchTask(T,a) end
    T.handlers['jungleexplore.buyDraw']=function() return {err='ok',ret={err='ok'}} end
    plog('丛林探索 已接入（难度配置+8任务）')

    -- ===== 城堡探索：DB_Castle_explore（action_max / reward_battle / reward_floor / treasure_free）=====
    local function castleState(T,state)
      local st=state or T.state
      st.zzCastle=st.zzCastle or {floor=1, action=0, floors={}}
      return st.zzCastle
    end
    local function castleCfg()
      return dbRow('DB_Castle_explore',1)
    end

    T.handlers['castleexplore.getCastleInfo']=function()
      local cfg=castleCfg()
      local cs=castleState(T)
      local floorLv=tonumber(cfg and cfg.floor) or 1
      -- 以本账号**真实捕获的服务端响应**为骨架（含 16 格 positionInfo 的真实字段），
      -- 只覆盖动态字段。之前手写结构缺 positionInfo，客户端 CastleExploreMode:46 直接 pairs(nil)。
      local ret=capturedRet(T,'castleexplore.getCastleInfo') or {}
      ret.floor=tostring(cs.floor or ret.floor or 1)
      ret.lastTreasureStatus=cs.treasureClaimed and '1'or'0'
      local maxAct=tonumber(cfg and cfg.action_max) or 0
      if maxAct>0 then
        ret.actionNum=tostring(math.max(0,maxAct-(cs.action or 0)))
        ret.buyActionNum=tostring(math.max(0,(cs.buyAction or 0)))
      end
      ret.resetNum=tostring(cfg and cfg.collect_num or ret.resetNum or 0)
      if type(ret.positionInfo)~='table' or #ret.positionInfo==0 then
        ret.positionInfo={}
        for i=1,16 do
          ret.positionInfo[i]={gridId=tostring(i),eventType='0',exploreStatus='0',figure='0'}
        end
      end
      -- 已探索过的格子按本地进度回写
      local cells=cs.cells or {}
      for i=1,#ret.positionInfo do
        local c=ret.positionInfo[i]
        if type(c)=='table' and cells[tostring(c.gridId)] then c.exploreStatus='1' end
      end
      local floorList={}
      for i=1,math.max(1,floorLv) do
        floorList[#floorList+1]={floor=tostring(i), status=(i<=(cs.floor or 1) and '1' or '0'),
          reward='', cells={}}
      end
      ret.floor_list=floorList
      ret.floorList=floorList
      ret.floorLv=tostring(floorLv)
      ret.err=nil
      return {err='ok',ret=ret}
    end

    local function castleClaim(rpc,args,treasure)
      local E=require('original/economy');local X=require('original/exchanges')
      local ok,result=pcall(function()
        local cfg=assert(castleCfg(),'缺少城堡配置')
        local s=E.copy(T.state);local cs=castleState(T,s)
        cs.floors=cs.floors or {}
        local last=assert(tonumber(cfg.floor))
        local idx=treasure and last or E.int(argN(args,1),1,last)
        assert((tonumber(cs.floor)or 1)>idx,'该楼层尚未探索完成')
        local key=tostring(idx)
        if treasure then assert(not cs.treasureClaimed,'城堡宝箱已领取')
        else assert(not cs.floors[key],'该楼层奖励已领取')end
        local changes,points,items={},0,{}
        local values=X.parse(treasure and cfg.treasure_free or cfg.reward_floor)
        assert(#values>0,'原表没有该奖励')
        for _,v in ipairs(values)do
          if tonumber(v[1])==56 then points=points+tonumber(v[3])
          else
            X.apply(s,{v},1,changes)
            if tonumber(v[1])==7 then items[#items+1]={item_id=tostring(v[2]),item_template_id=tostring(v[2]),item_num=tostring(v[3])}end
          end
        end
        cs.points=(tonumber(cs.points)or 0)+points
        if treasure then cs.treasureClaimed=true else cs.floors[key]='1'end
        X.receipt(s,rpc,idx,1);E.commit(T,s,changes)
        return {reward={exp='0',silver='0',soul='0',item=items,hero={}},extra_reward={},err='ok',
          lastTreasureStatus=cs.treasureClaimed and '1'or'0'}
      end)
      if not ok then return {err='local_castle_reward',notice=tostring(result):match(':%d+: (.*)')or tostring(result)}end
      return {err='ok',ret=result},function()X.sync(T,true)end
    end
    T.handlers['castleexplore.fetchFloorReward']=function(args)return castleClaim('castleexplore.fetchFloorReward',args,false)end

    -- 探索一层（消耗行动力，推进层数）
    T.handlers['castleexplore.exploreFloor']=function()
      local cfg=castleCfg()
      local cs=castleState(T)
      local maxAct=tonumber(cfg and cfg.action_max) or 0
      if tonumber(cs.floor or 1)>(tonumber(cfg and cfg.floor)or 0)then return {err='castle_completed',notice='城堡已探索完毕'}end
      if (cs.action or 0)>=maxAct then return {err='no_action',notice='行动力不足'} end
      cs.action=(cs.action or 0)+1
      cs.floor=(cs.floor or 1)+1
      pcall(function() T.save() end)
      pcall(rlog,string.format('CASTLEEXPLORE action=%d floor=%d',cs.action,cs.floor))
      return {err='ok',ret={floor=tostring(cs.floor),
        actionNum=tostring(math.max(0,maxAct-cs.action)), err='ok'}}
    end
    if not rawget(T.handlers,'castleexplore.buyActionNum')then
      T.handlers['castleexplore.buyActionNum']=function()return {err='local_product_unavailable',notice='离线版尚未开放购买城堡行动力，未扣款'}end
    end
    T.handlers['castleexplore.fetchTreasure']=function(args)return castleClaim('castleexplore.fetchTreasure',args,true)end
    plog('城堡探索 已接入')

    -- ===== 史莱姆探索：config(3次/天) + reward(9档) + shop(9档) =====
    local function succState(T)
      local st=T.state
      st.zzSucc=st.zzSucc or {used=0, point=0}
      return st.zzSucc
    end

    T.handlers['zzoff.succiniteexplore.getInfo']=function()
      local cfg=dbRow('DB_Succinite_exploration_config',1)
      local su=succState(T)
      local free=tonumber(cfg and cfg.day_free) or 3
      return {err='ok',ret={
        explore_num=tostring(math.max(0,free-(su.used or 0))),
        buy_explore_num='0',
        point=tostring(su.point or 0),
        consume_num=tostring(cfg and cfg.consume_num or 1),
        err='ok',
      }}
    end

    T.handlers['succiniteexplore.explore']=function()
      local cfg=dbRow('DB_Succinite_exploration_config',1)
      local su=succState(T)
      local free=tonumber(cfg and cfg.day_free) or 3
      if (su.used or 0)>=free then return {err='no_num',notice='次数不足'} end
      su.used=(su.used or 0)+1
      -- 按 type_pro 权重选类型
      local types={}
      local pro=cfg and cfg.type_pro
      if type(pro)=='table' then
        for _,e in ipairs(pro) do
          if type(e)=='table' then
            for _=1,math.max(1,tonumber(e[2]) or 1) do types[#types+1]=tonumber(e[1]) end
          end
        end
      end
      if #types==0 then types={1} end
      local picked=types[math.random(#types)]
      -- 找对应 type 的奖励行
      local rowReward=nil
      for id=1,20 do
        local r=dbRow('DB_Succinite_exploration_reward',id)
        if r and tonumber(r.type)==picked then rowReward=r break end
      end
      local items=parseRewardAny(rowReward and rowReward.reward)
      local pts=0
      local rw=rowReward and rowReward.reward
      if type(rw)=='table' then
        for _,e in ipairs(rw) do
          if type(e)=='table' and tonumber(e[1])==112 and tonumber(e[3]) then pts=pts+tonumber(e[3]) end
        end
      end
      if #items>0 then
        pcall(function()
          local X=require('original/exchanges')
          for _,it in ipairs(items) do
            pcall(X.apply,T.state,{{7,tonumber(it.item_id),tonumber(it.item_num)}},1,{})
          end
        end)
      end
      su.point=(su.point or 0)+pts
      pcall(function() T.save() end)
      pcall(rlog,string.format('SUCCEXPLORE type=%d items=%d point=%d used=%d',picked,#items,pts,su.used))
      return {err='ok',ret={reward={exp='0',silver='0',soul='0',item=items,hero={}},
        extra_reward={}, explore_type=tostring(picked), err='ok'}}
    end

    T.handlers['succiniteexplore.getShopInfo']=function()
      local list={}
      for id=1,20 do
        local r=dbRow('DB_Succinite_exploration_shop',id)
        if r then list[#list+1]={id=tostring(id),items=tostring(r.items or ''),
          cost=tostring(r.costItms or ''),buy_num=tostring(r.buy_num or 0)} end
      end
      return {err='ok',ret={goods_list=list, err='ok'}}
    end

    -- succiniteexplore.buyGoods 由末尾正式修正区定义
    plog('史莱姆探索 已接入')

    local function playerLevel(T)
      return tonumber(T.responses['user.getUser'].ret.level)or 1
    end
    -- EverydayboxRequest forwards to its UI callback only if ret is exactly 'ok'.
    do
      local E=require('original/economy')local X=require('original/exchanges')
      local tiers={'a','b','c'}
      local function day()return os.date('!%Y-%m-%d',os.time()+28800)end
      local function rewardFor(cfg,slot,index)
        if index~=3 then return cfg[tiers[index]..'_reward'] end
        local row=tonumber(slot.id)and dbRow('DB_Sign_charge',tonumber(slot.id))
        return row and row.reward
      end
      local function todayClaims(state,saved)
        local now=day()
        local box=state.zzLevelBox
        local got=box and (not box.day or box.day==now) and box.got or {}
        local allowed={}
        -- Preserve any original claim authorization until this local day has changed.
        if not box or not box.day or box.day==now then
          for i=1,3 do allowed[i]=tonumber((saved[tostring(i)]or {}).canGet)==1 end
        end
        require('db/DB_Pay_list')
        require('script/module/wonderfulActivity/everydaybox/EverydayboxConst')
        local thresholds={}
        for i,ids in ipairs(EverydayboxConst._tChargeInfo)do
          thresholds[i]=assert(tonumber(DB_Pay_list.getDataById(ids[1]).consume_grade))
        end
        local cfg=assert(dbRow('DB_Everyday_box',1))
        local level=playerLevel(T)
        for _,order in ipairs(state.localRecharge and state.localRecharge.orders or {})do
          local when=tonumber(order.time)
          if when and os.date('!%Y-%m-%d',when+28800)==now and order.kind=='gold'
              and order.currency=='voucher' and (tonumber(order.voucherCost)or 0)>0 then
            local direct=tonumber(order.everydayTier)
            if direct and thresholds[direct]then allowed[direct]=true
            elseif not direct then
              for i=3,1,-1 do
                local need=math.max(tonumber(cfg.open_level)or 0,tonumber(cfg[tiers[i]..'_level'])or 0)
                if level>=need and (tonumber(order.amount)or 0)>=thresholds[i]then allowed[i]=true;break end
              end
            end
          end
        end
        return got,allowed
      end
      local function slotFor(state,saved,i)
        local value=type(saved[tostring(i)])=='table'and saved[tostring(i)]or {}
        if i~=3 or not T.__voucher then return value end
        local u=state.responses['user.getUser'].ret
        return {id=T.__voucher.rewardSlot(tonumber(u.level),u.uid,value.id)}
      end
      T.handlers['everydaybox.getInfo']=function()
        local cfg=assert(dbRow('DB_Everyday_box',1))
        local saved=capturedRet(T,'everydaybox.getInfo')or {}
        local got,allowed=todayClaims(T.state,saved)
        local ret={}
        for i,tier in ipairs(tiers)do
          local key=tostring(i)
          local cell=slotFor(T.state,saved,i)
          local claimed=got[tier]
          local ready=allowed[i] and rewardFor(cfg,cell,i) and playerLevel(T)>=math.max(tonumber(cfg.open_level)or 0,tonumber(cfg[tier..'_level'])or 0)
          ret[key]={id=cell.id,num=claimed and '1'or '0',canGet=ready and not claimed and '1'or '0'}
        end
        return {err='ok',ret=ret}
      end
      local function claim(args)
        local ok,err=pcall(function()
          local raw=argN(args,1,nil)
          local index=tonumber(raw)or ({a=1,b=2,c=3})[raw]
          local tier=assert(tiers[index],'宝箱档位无效')
          local cfg=assert(dbRow('DB_Everyday_box',1),'配置不存在')
          local state=E.copy(T.state)
          local info=X.read(state,'everydaybox.getInfo',{})
          local got,allowed=todayClaims(state,info)
          local key=tostring(index)
          local slot=slotFor(state,info,index)
          assert(not got[tier],'已领取')
          assert(allowed[index],'宝箱未达领取条件')
          assert(playerLevel(T)>=math.max(tonumber(cfg.open_level)or 0,tonumber(cfg[tier..'_level'])or 0),'等级不足')
          local reward=assert(rewardFor(cfg,slot,index),'宝箱未达领取条件')
          local changes={};X.apply(state,reward,1,changes)
          got[tier]='1';state.zzLevelBox={day=day(),got=got}
          X.receipt(state,'everydaybox.getReward',index,1);E.commit(T,state,changes)
        end)
        if not ok then return {err='local_everydaybox_rejected',notice=tostring(err):match(':%d+: (.*)')or tostring(err)}end
        return {err='ok',ret='ok'},function()X.sync(T);if updateInfoBar then updateInfoBar()end end
      end
      T.handlers['everydaybox.getReward']=claim
      T.handlers['everydaybox.fetchReward']=claim
      T.handlers['everydaybox.receiveBox']=claim
    end

    -- ===== 等级礼包：DB_Celebration_reward（55 档，reward_level=等级要求，reward_detail=奖励）=====
    local function giftState(T)
      local st=T.state
      st.zzLevelGift=st.zzLevelGift or {got={}}
      return st.zzLevelGift
    end

    T.handlers['celebration.getRewardInfo']=function()
      local lv=playerLevel(T)
      local gs=giftState(T)
      local list={}
      for id=1,80 do
        local r=dbRow('DB_Celebration_reward',id)
        if r then
          local needLv=tonumber(r.reward_level) or 0
          list[#list+1]={
            id=tostring(id),
            level=tostring(needLv),
            limit=tostring(r.reward_limit or 0),
            got=(gs.got[tostring(id)] and '1' or '0'),
            can_get=(lv>=needLv and not gs.got[tostring(id)]) and '1' or '0',
          }
        end
      end
      return {err='ok',ret={reward_list=list, player_level=tostring(lv), err='ok'}}
    end

    local function fetchLevelGift(T,args)
      local E=require('original/economy');local X=require('original/exchanges')
      local ok,result=pcall(function()
        local id=E.int(argN(args,1),1,999999)
        local row=assert(dbRow('DB_Celebration_reward',id),'礼包不存在')
        local s=E.copy(T.state)
        local u=s.responses['user.getUser'].ret
        assert((tonumber(u.level)or 1)>=(tonumber(row.reward_level)or 0),'等级不足')
        s.zzLevelGift=s.zzLevelGift or {};local gifts=s.zzLevelGift
        gifts.got=gifts.got or {};local key=tostring(id)
        assert(not gifts.got[key],'礼包已领取')
        local changes={}
        local values=X.parse(row.reward_detail);assert(#values>0,'礼包原表奖励为空')
        X.apply(s,values,1,changes)
        gifts.got[key]='1'
        X.receipt(s,'celebration.fetchReward',id,1);E.commit(T,s,changes)
        local items=parseRewardAny(row.reward_detail)
        local silver,gold=parseRewardCurrency(row.reward_detail)
        return {reward={exp='0',silver=tostring(silver),gold=tostring(gold),soul='0',item=items,hero={}},
          extra_reward={},err='ok'}
      end)
      if not ok then return {err='local_level_gift_rejected',notice=tostring(result):match(':%d+: (.*)')or tostring(result)}end
      return {err='ok',ret=result},function()X.sync(T,true)end
    end
    T.handlers['celebration.fetchReward']=function(a) return fetchLevelGift(T,a) end
    T.handlers['celebration.receiveReward']=function(a) return fetchLevelGift(T,a) end
    plog('等级礼包 已接入（Celebration_reward 55档）')

    -- ===== 周卡/基金礼包（免费内购）：Activity_plan_gift / Activity_plan_buy_gift =====
    local function planState(T)
      local st=T.state
      st.zzPlan=st.zzPlan or {got={}}
      return st.zzPlan
    end

    T.handlers['activityplan.getGiftInfo']=function()
      local ps=planState(T)
      local list={}
      for id=1,60 do
        local r=dbRow('DB_Activity_plan_gift',id)
        if r then
          list[#list+1]={id=tostring(id), name=tostring(r.gift_name or ''),
            price=tostring(r.gift_price or 0), limit=tostring(r.gift_limit or 0),
            got=(ps.got[tostring(id)] and '1' or '0')}
        end
      end
      return {err='ok',ret={gift_list=list, err='ok'}}
    end

    local function buyPlanGift(T,args)
      local id=tonumber(argN(args,1,0))
      local r=id and dbRow('DB_Activity_plan_gift',id) or nil
      if not r then return {err='no_gift',notice='礼包不存在'} end
      local ps=planState(T)
      if ps.got[tostring(id)] then return {err='already',notice='已领取'} end
      local items=parseRewardAny(r.reward_group)
      local silver,gold=parseRewardCurrency(r.reward_group)
      ps.got[tostring(id)]='1'
      pcall(function()
        local u=T.state.responses['user.getUser'].ret
        if silver>0 then u.silver_num=tostring((tonumber(u.silver_num) or 0)+silver) end
        if gold>0 then u.gold_num=tostring((tonumber(u.gold_num) or 0)+gold) end
        if #items>0 then
          local X=require('original/exchanges')
          for _,it in ipairs(items) do
            pcall(X.apply,T.state,{{7,tonumber(it.item_id),tonumber(it.item_num)}},1,{})
          end
        end
        T.save()
      end)
      pcall(rlog,string.format('PLANGIFT id=%d items=%d silver=%d gold=%d',id,#items,silver,gold))
      return {err='ok',ret={reward={exp='0',silver=tostring(silver),soul='0',item=items,hero={}},
        extra_reward={}, err='ok'}}
    end
    T.handlers['activityplan.buyGift']=function(a) return buyPlanGift(T,a) end
    T.handlers['activityplan.fetchGift']=function(a) return buyPlanGift(T,a) end
    T.handlers['weekcard.buy']=function(a) return buyPlanGift(T,a) end

    -- 周卡列表
    T.handlers['weekcard.getInfo']=function()
      local list={}
      for id=1,30 do
        local r=dbRow('DB_Activity_plan_buy_gift',id)
        if r then
          list[#list+1]={id=tostring(id), name=tostring(r.week_card_name or ''),
            price=tostring(r.week_card_price or 0)}
        end
      end
      return {err='ok',ret={card_list=list, err='ok'}}
    end
    plog('周卡/基金 已接入（免费内购）')

    -- ===== 伙伴养成：英雄升级（hero.enforce）=====
    -- 实测：客户端「伙伴的强化等级无法超过船长等级」→ hero.enforce 就是英雄升级；
    -- 材料是 DB_Item_feed（道具 50001~59999，已实测 50001~50005 存在）。
    -- 之前这里错写成了"贝壳强化"，导致升级永远失败。
    local function findHero(T,hid)
      local all=T.state.responses['hero.getAllHeroes'].ret
      if type(all)~='table' then return nil end
      local h=all[tostring(hid)]
      if h then return h end
      for _,v in pairs(all) do
        if type(v)=='table' and tostring(v.hid)==tostring(hid) then return v end
      end
      return nil
    end

    -- 升到 lv 级需要多少经验（DB_Level_up_exp id_2：列 [N+2] 是升到 N 级所需）
    local function heroNeedExp(lv)
      local need=0
      pcall(function()
        local db=require('db/DB_Level_up_exp')
        local row=db.getDataById(2)
        if row then
          local v=row[lv+2]
          need=tonumber(v) or 0
        end
      end)
      if need<=0 then need=(lv or 1)*40 end
      return need
    end

    local function feedExp(tid)
      local e=0
      pcall(function()
        local db=require('db/DB_Item_feed')
        local row=db.getDataById(tid)
        if row then
          for _,k in ipairs({'exp','item_exp','exp_num','add_exp','expNum','num'}) do
            local v=tonumber(row[k])
            if v and v>0 then e=v break end
          end
        end
      end)
      if e<=0 then e=100*(math.max(1,(tid or 50001)-50000)) end
      return e
    end

    T.handlers['hero.enforce']=function(args)
      local hid=argN(args,1,0)
      local h=findHero(T,hid)
      if not h then return {err='no_hero',notice='伙伴不存在'} end
      local st=T.state
      local u=st.responses['user.getUser'].ret
      local capLevel=tonumber(u.level) or 1
      local lv=tonumber(h.level) or 1
      if lv>=capLevel then
        return {err='level_limit',notice='伙伴强化等级不能超过船长等级'}
      end
      local bag=st.responses['bag.bagInfo'].ret
      local props=bag.props or {}
      -- 优先用客户端传来的背包格子 id；没传就自动挑背包里的饲料
      local gids={}
      for i=2,10 do
        local v=argN(args,i,nil)
        if v~=nil then gids[#gids+1]=tostring(v) end
      end
      if #gids==0 then
        for gid,it in pairs(props) do
          local tid=tonumber(it.item_template_id) or 0
          if tid>=50001 and tid<60000 then gids[#gids+1]=gid end
          if #gids>=20 then break end
        end
      end
      if #gids==0 then return {err='no_item',notice='没有可用的强化材料'} end
      local gain=0
      local used=0
      for _,gid in ipairs(gids) do
        local it=props[tostring(gid)]
        if it then
          local tid=tonumber(it.item_template_id) or 0
          local num=tonumber(it.item_num) or 0
          if tid>=50001 and tid<60000 and num>0 then
            it.item_num=tostring(num-1)
            if num-1<=0 then props[tostring(gid)]=nil end
            gain=gain+feedExp(tid)
            used=used+1
          end
        end
      end
      if used==0 then return {err='no_item',notice='没有可用的强化材料'} end
      local exp=(tonumber(h.exp) or 0)+gain
      local up=0
      while lv<capLevel do
        local need=heroNeedExp(lv)
        if exp<need then break end
        exp=exp-need
        lv=lv+1
        up=up+1
      end
      h.level=tostring(lv)
      h.exp=tostring(exp)
      pcall(function() T.save() end)
      pcall(rlog,string.format('HERO_ENFORCE hid=%s 材料=%d 经验+%d -> lv=%d exp=%d 升了%d级',
        tostring(hid),used,gain,lv,exp,up))
      return {err='ok',ret={err='ok',level=tostring(lv),exp=tostring(exp),add_exp=tostring(gain),
        reward={exp='0',silver='0',soul='0',item={},hero={}}}}
    end
    plog('伙伴养成 英雄升级(hero.enforce) 已接入')

    -- ===== 月卡领取（monthcard.getPrize / getReward）=====
    -- 抓包结构：monthcard.getInfo.ret = {due_time, prize_num, reward_num, reward_time, uid, buy_time}
    -- 客户端「领取」原本无 handler 无抓包 → 玩家点了必失败。这里按"每天一次"实现，真实加钻石。
    -- 注意：包里没有月卡配置表，每日钻石数取常见值 100，日志会写清楚。
    do
      local MC_DAILY_GOLD=100
      local function mcClaim()
        local st=T.state
        local resp=st.responses['monthcard.getInfo']
        if not (resp and type(resp.ret)=='table') then
          return {err='no_card',notice='没有月卡信息'}
        end
        local mc=resp.ret
        local now=os.time()
        local due=tonumber(mc.due_time) or 0
        if due>0 and now>due then
          return {err='expired',notice='月卡已到期'}
        end
        local last=tonumber(mc.reward_time) or 0
        if now-last<86400 then
          return {err='already',notice='今天已经领取过了'}
        end
        local u=st.responses['user.getUser'].ret
        local before=tonumber(u.gold_num) or 0
        u.gold_num=tostring(before+MC_DAILY_GOLD)
        mc.reward_time=tostring(now)..'.000000'
        mc.prize_num=tostring((tonumber(mc.prize_num) or 0)+1)
        local rn=tonumber(mc.reward_num)
        if rn and rn>0 then mc.reward_num=tostring(rn-1) end
        pcall(function() T.save() end)
        pcall(rlog,string.format('MONTHCARD 领取 钻石 %d -> %d',before,before+MC_DAILY_GOLD))
        return {err='ok',ret={
          err='ok',
          reward={exp='0',silver='0',soul='0',gold=tostring(MC_DAILY_GOLD),item={},hero={}},
          info=mc,
        }}
      end
      T.handlers['monthcard.getPrize']=function() return mcClaim() end
      T.handlers['monthcard.getReward']=function() return mcClaim() end
      plog('月卡领取 已接入')
    end

    -- Achievements and active.* daily tasks are independent systems.
    do
      local E=require('original/economy');local X=require('original/exchanges')
      local function overview(s)
        return X.read(s,'achieve.getInfo',{})
      end
      T.handlers['achieve.getInfo']=function()
        local r=T.responses['achieve.getInfo']
        return {err='ok',ret=E.copy(r and r.ret or {})}
      end
      T.handlers['achieve.obtainReward']=function(args)
        local ok,result,child=pcall(function()
          local id=E.int(argN(args,1),1,999999999)
          local row=assert(dbRow('DB_Achie_table',id),'不是有效成就')
          local s=E.copy(T.state);local group=tostring(row.child_type)
          local data=overview(s)
          local entry=assert(data[group]and data[group][tostring(id)],'尚无该成就进度')
          assert(tonumber(entry.s)==1,'该成就尚未完成或已领')
          local rewards=X.parse(row.achie_reward)
          assert(#rewards>0,'该成就没有可用的原表奖励')
          local changes={};X.apply(s,rewards,1,changes)
          entry.s='2'
          X.receipt(s,'achieve.obtainReward',id,1);E.commit(T,s,changes)
          return 'ok',group
        end)
        if not ok then return {err='local_achievement_reward',notice=tostring(result):match(':%d+: (.*)')or tostring(result)}end
        return {err='ok',ret=result},function()
          if AchieveModel and AchieveModel.setAchieve then AchieveModel.setAchieve(E.copy(T.responses['achieve.getInfo'].ret))end
          X.sync(T,true)
        end
      end
    end

    -- ===== 伙伴装备：穿装备到 equip.<类别> =====
    local function equipTo(T,args,category)
      local hid=argN(args,1,0)
      local pos=tonumber(argN(args,2,1)) or 1
      local itemId=tonumber(argN(args,3,0))
      local h=findHero(T,hid)
      if not h then return {err='no_hero',notice='伙伴不存在'} end
      h.equip=h.equip or {}
      h.equip[category]=h.equip[category] or {}
      if not itemId or itemId<=0 then
        return {err='no_item',notice='缺少装备 id'}
      end
      -- 位置从 1 开始，内部存字符串键
      local key=tostring(pos)
      h.equip[category][key]={id=tostring(itemId),item_id=tostring(itemId),
        level='0',exp='0',lock='0'}
      pcall(function() T.save() end)
      pcall(rlog,string.format('HERO_EQUIP cat=%s hid=%s pos=%s item=%s',
        category,tostring(hid),key,tostring(itemId)))
      return {err='ok',ret={err='ok',pos=key,category=category,item_id=tostring(itemId)}}
    end
    T.handlers['zzoff.hero.addArming']=function(a) return equipTo(T,a,'arming') end
    T.handlers['zzoff.hero.addConch']=function(a) return equipTo(T,a,'conch') end
    T.handlers['zzoff.hero.addEmblem']=function(a) return equipTo(T,a,'emblem') end
    T.handlers['zzoff.hero.addTreasure']=function(a) return equipTo(T,a,'treasure') end
    T.handlers['zzoff.hero.addPosture']=function(a) return equipTo(T,a,'posture') end
    T.handlers['zzoff.hero.addTalisman']=function(a) return equipTo(T,a,'talisman') end
    T.handlers['zzoff.hero.addSuccinite']=function(a) return equipTo(T,a,'succinite') end
    T.handlers['zzoff.hero.addTotem']=function(a) return equipTo(T,a,'totem') end
    plog('伙伴装备穿脱 已接入（arming/conch/emblem/treasure/posture/talisman/succinite/totem）')

    pcall(function()
      local fmt=T.responses['formation.getFormation']
      local empty=true
      if type(fmt)=='table' and type(fmt.ret)=='table' then
        for _,v in pairs(fmt.ret) do
          if v~=nil and tostring(v)~='0' then empty=false break end
        end
      end
      if empty then
        local hs=T.responses['hero.getAllHeroes']
        local best
        if type(hs)=='table' and type(hs.ret)=='table' then
          for hid,h in pairs(hs.ret) do
            if type(h)=='table' then
              local lv=tonumber(h.level) or 1
              if not best or lv>(best.lv or 0) then best={hid=tostring(hid),lv=lv} end
            end
          end
        end
        if best and type(T.handlers['formation.setFormation'])=='function' then
          local ok,r=pcall(T.handlers['formation.setFormation'],{plain=true,'1',best.hid})
          pcall(rlog,'ENSURE_FMT setFormation ok='..tostring(ok)..' hid='..best.hid)
          if ok and type(r)=='table' and T.loadRes then
            pcall(function() T.loadRes() end)
          end
        end
      else
        pcall(rlog,'ENSURE_FMT 阵容已有内容')
      end
    end)

    pcall(installDcFix)
    pcall(installMonsterHeroes)
    -- 觉醒副本和主线结构一致，直接复用同一套实现
        -- 其余玩法先装探针，抓真实参数

    pcall(installDcFix)
    -- 运行期导出所有已注册 handler（真实覆盖面）
    pcall(function()
      local keys={}
      for k in pairs(T.handlers) do keys[#keys+1]=tostring(k) end
      table.sort(keys)
      local f=io.open(wpath()..'handlers-dump.txt','w')
      if f then
        f:write(table.concat(keys,'\n'))
        f:close()
      end
      plog('handler 实际总数: '..#keys)
    end)

    -- 用调度器驱动自测，不依赖 RPC
    pcall(function()
      local director
      if cc and cc.Director and cc.Director.getInstance then
        director=cc.Director:getInstance()
      end
      if not director and CCDirector and CCDirector.sharedDirector then
        director=CCDirector:sharedDirector()
      end
      if not director then plog('调度器不可用'); return end
      local sch=director:getScheduler()
      if not sch then plog('scheduler 为空'); return end
      sch:scheduleScriptFunc(function()
        if _G.__zzBlockTick then pcall(_G.__zzBlockTick) end

        if selfTestDone then return end
        pcall(runSelfTest,T)
      end, 3, false)
      plog('已装自测调度器')
    end)

    -- 同步执行一次触发器（最确定的方式）
    pcall(function()
      local p2=wpath()..'zz-trigger.txt'
      local f2=io.open(p2,'r')
      if f2 then
        f2:close()
        plog('SELFTEST 同步触发')
        pcall(runSelfTest,T,true)
      else
        plog('SELFTEST 初始化时无触发器')
      end
    end)

    -- 把已被原 mod 完整实现的接口交还给它
    -- 依据（有证据，不是猜）：I1b 运行期快照证明原 mod 确实注册过这些名字，
    -- 而我手写的版本更差（复盘 §一.1：装备崩、强化无消耗）。热指令 restore: 已验证可来回切换。
    pcall(function()
      local DELEGATE={
        'hero.addArming','hero.addConch','hero.addEmblem','hero.addPosture',
        'hero.addSuccinite','hero.addTalisman','hero.addTotem','hero.addTreasure',
        'succiniteexplore.getInfo',
      }
      local oh=T.__origHandlers or {}
      local n=0
      for i=1,#DELEGATE do
        local k=DELEGATE[i]
        if type(oh[k])=='function' then T.handlers[k]=oh[k]; n=n+1 end
      end
      plog(string.format('已交还原 mod 实现 %d/%d 个（装备穿脱/贝类强化/史莱姆）',n,#DELEGATE))
    end)

    -- ===== 仪器区（调试用，量小、可随时删） =====

    -- I1：导出 731 个 handler 的来源文件，区分"我写的(boot.lua)"与"原 mod(original-*.lua)"
    pcall(function()
      local lines,n,mine,orig,unk={},0,0,0,0
      for k,v in pairs(T.handlers) do
        local src='?'
        if type(v)=='function' and debug and debug.getinfo then
          local ok,info=pcall(debug.getinfo,v,'S')
          if ok and type(info)=='table' then src=tostring(info.short_src or info.source or '?') end
        elseif type(v)~='function' then
          src='<'..type(v)..'>'
        end
        if src:find('boot%.lua') then mine=mine+1
        elseif src:find('original%-') then orig=orig+1
        else unk=unk+1 end
        lines[#lines+1]=k..'\t'..src
        -- 顺手留一份"我的实现"的引用，配合 restore/mine 热指令可随时来回切换
        if src:find('boot%.lua') then
          T.__bootHandlers=T.__bootHandlers or {}
          T.__bootHandlers[k]=v
        end
        n=n+1
      end
      table.sort(lines)
      local f=io.open(wpath()..'handlers-src.txt','w')
      if f then
        f:write(string.format('# total=%d boot=%d original=%d other=%d\n',n,mine,orig,unk))
        f:write(table.concat(lines,'\n')..'\n')
        f:close()
      end
      plog(string.format('I1 已导出 total=%d 我写的=%d 原mod=%d 其他=%d',n,mine,orig,unk))
    end)

    -- 屏蔽：这 12 个装备模板引用的图标不在 APK 内（绿装/紫装/紫金 T_2/T_3 变体），
    -- 选中后回收视图取图标得 nil 会崩在 MainRecoveryView:108。屏蔽它们的回收入口。
    pcall(function()
      local BLOCK={[101222]=true,[102222]=true,[103222]=true,[104222]=true,
                   [101432]=true,[102432]=true,[103432]=true,[104432]=true}
      local wrapped=false
      local FNS={'getAllAddDataByType','getAutoAddDataByType','getRecoveryList',
                 'getRecoveryListNew','getFilterPartnerList','getFilterHeroList',
                 'getFilterPetListData','getFilterPetFragListData'}
      local function filt(list)
        if type(list)~='table' then return list end
        local out={}
        for _,v in ipairs(list) do
          local tid=v and (v.tid or v.template_id or v.item_template_id)
          if not (tid and BLOCK[tonumber(tid)]) then out[#out+1]=v end
        end
        return out
      end
      _G.__zzBlockTick=function()
        local M=_G.ResolveModel
        if type(M)~='table' or wrapped then return end
        for _,name in ipairs(FNS) do
          local f=M[name]
          if type(f)=='function' then
            M[name]=function(...) return filt(f(...)) end
          end
        end
        wrapped=true
        pcall(rlog,'BLOCK 已屏蔽 8 个缺图装备模板的回收入口（帝君套已放出）')
      end
    end)
    -- I2：热执行。调度器每秒轮询 zz-cmd.txt，内容一变即执行，改完 push 即生效、不用重启。
    --   zz-cmd.txt 语法：每行一条，`rpc.name|arg1,arg2`；行首加 `dump:` 则把返回结构打到日志
    pcall(function()
      local function debugEnabled()
        local flag=io.open(wpath()..'zz-debug.flag','rb')
        if flag then flag:close();return true end
        return false
      end
      if not debugEnabled() then return end
      local director
      if cc and cc.Director and cc.Director.getInstance then director=cc.Director:getInstance() end
      if not director and CCDirector and CCDirector.sharedDirector then director=CCDirector:sharedDirector() end
      if not director then plog('I2 调度器不可用'); return end
      local sch=director:getScheduler()
      if not sch then plog('I2 scheduler 为空'); return end

      local function readCmd()
        local cands={wpath()..'fknipirate/Resources/patch/zz-cmd.txt', wpath()..'zz-cmd.txt'}
        for i=1,#cands do
          local f=io.open(cands[i],'r')
          if f then local b=f:read('*a') or '' f:close() return b,cands[i] end
        end
        return nil,nil
      end

      local function dump(v,out,depth,prefix,count)
        if depth>2 or count[1]>260 then return end
        count[1]=count[1]+1
        if type(v)~='table' then
          out[#out+1]=prefix..'='..tostring(v); return
        end
        local keys=0
        for k,x in pairs(v) do
          keys=keys+1
          if keys>60 then out[#out+1]=prefix..' ...(more)'; return end
          local kk=prefix..'.'..tostring(k)
          if type(x)=='table' then
            out[#out+1]=kk..'{'..tostring((function() local c=0 for _ in pairs(x) do c=c+1 end return c end)())..'}'
            dump(x,out,depth+1,kk,count)
          else
            out[#out+1]=kk..'='..tostring(x)
          end
        end
        if keys==0 then out[#out+1]=prefix..'={<空表>}' end
      end

      local lastBody=nil
      local debugTicket
      debugTicket=sch:scheduleScriptFunc(function()
        if not debugEnabled() then sch:unscheduleScriptEntry(debugTicket);return end
        pcall(function()
          local body,path=readCmd()
          if not body then return end
          if body==lastBody then return end
          lastBody=body
          local out=io.open(wpath()..'zz-hot.log','a')
          local function w(s)
            if out then out:write(os.date('%H:%M:%S ')..tostring(s)..'\n'); out:flush() end
          end
          w('--- 热执行开始 来自 '..tostring(path)..' ---')
          for line in body:gmatch('[^;\n]+') do
            local wantDump=false
            local mode='call'
            local l=line
            if l:match('^%s*dump%s*:') then wantDump=true; l=l:gsub('^%s*dump%s*:','')
            elseif l:match('^%s*restore%s*:') then mode='restore'; l=l:gsub('^%s*restore%s*:','')
            elseif l:match('^%s*mine%s*:') then mode='mine'; l=l:gsub('^%s*mine%s*:','')
            elseif l:match('^%s*del%s*:') then mode='del'; l=l:gsub('^%s*del%s*:','')
            elseif l:match('^%s*eval%s*:') then mode='eval'; l=l:gsub('^%s*eval%s*:','')
            end
            local rpc=l:match('^%s*([%w%._]+)')
            -- eval: 任意 Lua 片段（只用于排查，改完 push 即生效，不需要重启）
            if mode=='eval' then
              local chunk,cerr=loadstring(l)
              if not chunk then
                w('EVAL 语法错误: '..tostring(cerr))
              else
                local ok,r=pcall(chunk)
                w('EVAL ok='..tostring(ok)..' -> '..tostring(r))
                if ok and type(r)=='table' then
                  local o,c={},{0}
                  dump(r,o,0,'v',c)
                  for i=1,#o do w('  '..o[i]) end
                end
              end
              rpc=nil
            end
            if rpc and mode~='call' then
              -- 热切换：restore=用原 mod 的实现，mine=用我的实现，del=临时摘除
              if mode=='restore' then
                local f=T.__origHandlers and T.__origHandlers[rpc]
                if type(f)=='function' then T.handlers[rpc]=f
                  w('HOT restore '..rpc..' -> 原 mod 实现 已生效')
                else w('HOT restore '..rpc..' 原 mod 从未注册过（不能恢复）') end
              elseif mode=='mine' then
                local f=T.__bootHandlers and T.__bootHandlers[rpc]
                if type(f)=='function' then T.handlers[rpc]=f
                  w('HOT mine '..rpc..' -> 我的实现 已生效')
                else w('HOT mine '..rpc..' 我没有这个实现') end
              else
                T.handlers[rpc]=nil
                w('HOT del '..rpc..' 已摘除（下次热指令前一直生效，重启即恢复）')
              end
              rpc=nil
            end
            if rpc then
              local rest=l:match('|(.*)$')
              local vals={plain=true}
              if rest then
                for piece in rest:gmatch('[^,]+') do
                  local num=tonumber(piece)
                  vals[#vals+1]=num or piece
                end
              end
              local h=T.handlers[rpc]
              if type(h)=='function' then
                local ok,res=pcall(h,vals)
                if ok and type(res)=='table' then
                  w('HOT '..rpc..' err='..tostring(res.err)..' ok='..tostring(res.err==nil or res.err=='ok'))
                  if wantDump then
                    local o,c={},{0}
                    dump(res,o,0,'ret',c)
                    for i=1,#o do w('  '..o[i]) end
                  end
                else
                  w('HOT '..rpc..' 抛错 '..tostring(res):sub(1,220))
                end
              else
                w('HOT '..rpc..' 无此 handler（type='..type(h)..'）')
              end
            end
          end
          w('--- 热执行结束 ---')
          if out then out:close() end
        end)
      end, 1, false)
      plog('I2 热执行轮询已装（1 秒，读 zz-cmd.txt）')
    end)

    -- ===== 正式修正区（以下覆盖上方早期原型，不可删） =====

    -- 批测确认：恢复原 mod 已有的塔商店事务，不再扣币后返回空奖励。
    local originalTowerBuy=T.__origHandlers and T.__origHandlers['tower.buyTowerGood']
    if type(originalTowerBuy)=='function' then
      T.handlers['zzoff.tower.buyTowerGood']=function(args)
        -- 现有扫荡把塔币存在 zzTower.prison；桥接原实现的真实货币字段。
        local state=T.state
        local tower=state.zzTower or {layer=1,max=1}
        state.zzTower=tower
        local info=state.responses['tower.getTowerShopInfo']
        if info and type(info.ret)=='table' then info.ret.max_level=tostring(tower.max or 1)end
        if tower.prison~=nil then
          state.responses['user.getUser'].ret.prison_gold_num=tostring(tower.prison)
        end
        local result,after=originalTowerBuy(args)
        if result and result.err=='ok' then
          T.state.zzTower=T.state.zzTower or {layer=1,max=1}
          T.state.zzTower.prison=tonumber(T.responses['user.getUser'].ret.prison_gold_num)or 0
          T.save()
        end
        return result,after
      end
    end

    -- 原表 costItms 的 112 类是本玩法积分，不是免费商品。
    T.handlers['succiniteexplore.buyGoods']=function(args)
      local ok,result=pcall(function()
        local E=require('original/economy')
        local X=require('original/exchanges')
        require('db/DB_Succinite_exploration_shop')
        local id=E.int(argN(args,1),1,99999999)
        local count=E.int(argN(args,2,1),1,10000)
        local row=DB_Succinite_exploration_shop.getDataById(id)
        local state=E.copy(T.state)
        state.zzSucc=state.zzSucc or {used=0,point=0}
        local su=state.zzSucc
        su.shopBought=su.shopBought or {}
        local bought=tonumber(su.shopBought[tostring(id)])or 0
        assert(not row.buy_num or bought+count<=tonumber(row.buy_num),'该商品兑换次数不足')
        local changes={}
        for _,cost in ipairs(X.parse(row.costItms))do
          if tonumber(cost[1])==112 then
            local price=tonumber(cost[3])*count
            assert((tonumber(su.point)or 0)>=price,'探索积分不足')
            su.point=(tonumber(su.point)or 0)-price
          else X.apply(state,{cost},count,changes,true)end
        end
        X.apply(state,row.items,count,changes)
        su.shopBought[tostring(id)]=bought+count
        X.receipt(state,'succiniteexplore.buyGoods',id,count)
        E.commit(T,state,changes)
        local items={}
        for _,reward in ipairs(X.parse(row.items))do
          if tonumber(reward[1])==7 then items[#items+1]={item_id=tostring(reward[2]),item_template_id=tostring(reward[2]),item_num=tostring(tonumber(reward[3])*count)}end
        end
        return {err='ok',point=tostring(su.point),reward={exp='0',silver='0',soul='0',item=items,hero={}},extra_reward={}}
      end)
      if not ok then return {err='local_succinite_shop_rejected',notice=tostring(result):match(':%d+: (.*)')or tostring(result)}end
      return {err='ok',ret=result}
    end

    -- 主线重打不是退出类操作，必须走现有真实战斗和结算。
    T.handlers['ncopy.reFight']=function(args)return T.handlers['ncopy.doBattle'](args)end

    -- 依据客户端 ExplorData.getExploreProgress 和领奖回调恢复原表进度领奖。
    local function exploreState(state)
      local response=state.responses['explore.getExploreInfo']
      assert(response and type(response.ret)=='table','探索初始化数据缺失')
      local va=response.ret.va_explore
      assert(type(va)=='table','探索进度结构缺失')
      va.copy=va.copy or {}
      local data=va.copy['-1']
      if not data then
        data={0,0}
        for _,v in pairs(va.copy)do if type(v)=='table'then data[1]=data[1]+(tonumber(v[1])or 0)end end
        if (tonumber(va.award)or 0)<data[1] or (tonumber(va.award)or 0)==0 then data[2]=1 end
        va.copy['-1']=data
      end
      return va,data
    end
    local function exploreProgress(state)
      require('db/DB_Normal_config')
      local cfg=DB_Normal_config.getDataById(1)
      local va,data=exploreState(state)
      local progress=tonumber(data[1])or 0
      for text in tostring(cfg.explore_sure_reward):gmatch('[^,]+')do
        local values={}for n in text:gmatch('[^|]+')do values[#values+1]=assert(tonumber(n))end
        local threshold=values[1]
        if progress<threshold or (progress==threshold and tonumber(data[2])==1)then
          return progress,threshold,{values[2],values[3],values[4]},va,data
        end
        progress=progress-threshold
      end
      local threshold=assert(tonumber(cfg.explore_rank_reward))
      local current=progress%threshold
      if tonumber(data[2])==1 and progress>0 and current==0 then current=threshold end
      return current,threshold,nil,va,data
    end
    T.handlers['zzoff.explore.getExploreInfo']=function()
      return require('original/economy').copy(T.responses['explore.getExploreInfo'])
    end
    T.handlers['zzoff.explore.getReward']=function(args)
      local ok,result=pcall(function()
        local E=require('original/economy')local X=require('original/exchanges')
        local state=E.copy(T.state)
        local current,threshold,reward,va,data=exploreProgress(state)
        assert(current>=threshold,'探索进度尚未达到领奖条件')
        if not reward then
          require('db/DB_Copy')
          local copy=DB_Copy.getDataById(E.int(argN(args,1,1),1,99999999))
          reward={7,assert(tonumber(copy.supar_rewrd),'该章节没有探索进度奖励'),1}
        end
        local changes={}
        X.apply(state,{reward},1,changes)
        data[2]=0
        va.award=tostring(tonumber(data[1])or 0)
        X.receipt(state,'explore.getReward',tonumber(data[1])or 0,1)
        E.commit(T,state,changes)
        local packet={item={},silver='0',gold='0',reward={silver='0',gold='0',item={},hero={},exp='0',soul='0'}}
        local kind,id,count=tonumber(reward[1]),tonumber(reward[2]),tonumber(reward[3])
        if kind==1 then packet.silver=tostring(count)packet.reward.silver=packet.silver
        elseif kind==3 then packet.gold=tostring(count)packet.reward.gold=packet.gold
        else
          packet.item[tostring(id)]=tostring(count)
          packet.reward.item[1]={item_id=tostring(id),item_template_id=tostring(id),item_num=tostring(count)}
        end
        return packet
      end)
      if not ok then return {err='local_explore_reward_rejected',notice=tostring(result):match(':%d+: (.*)')or tostring(result)}end
      return {err='ok',ret=result},function()require('original/exchanges').sync(T)end
    end
    -- explore.cancelEvent 由下方正式实现覆盖

    -- Native daily task protocol; rewards and thresholds come from the shipped tables.
    do
      local E=require('original/economy')
      local X=require('original/exchanges')
      require('db/DB_Daytask')require('db/DB_Daytask_reward')
      local D={}
      local function rows(db,key)
        local out={}
        for k,v in pairs(db[key])do
          local id=tonumber(tostring(k):match('id_(%d+)'))or(type(v)=='table'and tonumber(v[1]))
          if id then out[#out+1]=db.getDataById(id)end
        end
        table.sort(out,function(a,b)return a.id<b.id end)
        return out
      end
      local tasks=rows(DB_Daytask,'Daytask')
      local boxes=rows(DB_Daytask_reward,'Daytask_reward')
      local function has(t,id)for _,v in pairs(t or {})do if tonumber(v)==tonumber(id)then return true end end return false end
      local function day()return os.date('!%Y-%m-%d',os.time()+28800)end
      local byTier,boxesByTier={},{}
      for _,r in ipairs(tasks)do
        local tier=tonumber(r.needLv)
        byTier[tier]=byTier[tier]or {};byTier[tier][#byTier[tier]+1]=r
      end
      for _,r in ipairs(boxes)do
        local tier=tonumber(r.needLv)
        boxesByTier[tier]=boxesByTier[tier]or {};boxesByTier[tier][#boxesByTier[tier]+1]=r
      end
      function D.prepare(s)
        local u=s.responses['user.getUser'].ret
        local level=tonumber(u.level)or 1
        local info=X.read(s,'active.getActiveInfo',{point='0',last_point='0',va_active={}})
        local today=day()
        local tier=1
        for gate in pairs(byTier)do if gate<=level and gate>tier then tier=gate end end
        local va=type(info.va_active)=='table'and info.va_active or {}
        local oldTier=tonumber(va.task_level)
        local dirty=s.localDailyDate~=today or oldTier~=tier or tonumber(va.level)~=level
        for _,key in ipairs({'task','task_prize','prize'})do
          if type(va[key])~='table'then va[key]={};dirty=true end
        end
        if s.localDailyDate~=today then
          info.last_point=info.point or '0';info.point='0'
          va.task,va.task_prize,va.prize={},{},{}
          u.today_vitality='0';s.localDailyDate=today
        elseif oldTier and oldTier~=tier then
          -- Migrate same-day progress by task meaning, not by tier-specific ID.
          local steps,claims,chests={},{},{}
          for _,row in ipairs(byTier[oldTier]or {})do
            local key=tostring(row.id)
            steps[row.type]=math.max(steps[row.type]or 0,tonumber(va.task[key])or 0)
            if has(va.task_prize,row.id)then claims[row.type]=true end
          end
          for _,row in ipairs(boxesByTier[oldTier]or {})do
            if has(va.prize,row.id)then chests[row.needScore]=true end
          end
          va.task,va.task_prize,va.prize={},{},{}
          for _,row in ipairs(byTier[tier]or {})do
            if steps[row.type]and steps[row.type]>0 then va.task[tostring(row.id)]=tostring(steps[row.type])end
            if claims[row.type]then va.task_prize[#va.task_prize+1]=tostring(row.id)end
          end
          for _,row in ipairs(boxesByTier[tier]or {})do
            if chests[row.needScore]then va.prize[#va.prize+1]=tostring(row.id)end
          end
        end
        va.level,va.task_level=tostring(level),tostring(tier)
        info.va_active=va
        return info,dirty
      end
      function D.record(typ,count,onlyWeekly)
        if not typ or not count or count<1 then return end
        local s=T.state local info,dirty=D.prepare(s)local va=info.va_active
        if not onlyWeekly then
          for _,r in ipairs(byTier[tonumber(va.task_level)]or {})do
            if tonumber(r.type)==typ and (not r.switch or T.localSwitchOpen(r.switch,tonumber(va.level))) then
              local key=tostring(r.id)
              va.task[key]=tostring((tonumber(va.task[key])or 0)+count)
              dirty=true
            end
          end
        end
        if T.__weekProgress and T.__weekProgress.record(s,typ,count)then dirty=true end
        if dirty then T.save()end
      end
      local function rewards(s,value,changes)
        for _,v in ipairs(X.parse(value))do
          if tonumber(v[1])==74 then
            local info=assert(s.responses['bountyorder.getInfo'],'missing bounty progress').ret
            info.exp=tostring((tonumber(info.exp)or 0)+tonumber(v[3]))
          else X.apply(s,{v},1,changes)end
        end
      end
      local function claimTask(s,info,r,changes)
        local va=info.va_active
        assert(tonumber(r.needLv)==tonumber(va.task_level),'任务不属于当前每日档位')
        assert(not r.switch or T.localSwitchOpen(r.switch,tonumber(va.level)),'任务玩法尚未开启')
        assert(not has(va.task_prize,r.id),'该任务已经领取')
        assert((tonumber(va.task[tostring(r.id)])or 0)>=tonumber(r.needNum),'任务尚未完成')
        local value=r.reward
        if r.newreward and r.starttime and tonumber(os.date('!%Y%m%d%H%M%S',os.time()+28800))>=tonumber(r.starttime)then value=r.newreward end
        rewards(s,value,changes)
        va.task_prize[#va.task_prize+1]=tostring(r.id)
        info.point=tostring((tonumber(info.point)or 0)+tonumber(r.score))
        s.responses['user.getUser'].ret.today_vitality=info.point
      end
      local function claimBox(s,info,r,changes)
        local va=info.va_active
        assert(tonumber(r.needLv)==tonumber(va.task_level),'宝箱不属于当前每日档位')
        assert(not has(va.prize,r.id),'该积分宝箱已经领取')
        assert((tonumber(info.point)or 0)>=tonumber(r.needScore),'每日积分不足')
        rewards(s,r.reward,changes)
        if r.limit_integral and BountyOrderDBUtil.isOpen()then rewards(s,{r.limit_integral[2]},changes)end
        if T.__voucher then
          for i,box in ipairs(boxesByTier[tonumber(va.task_level)]or {})do
            if box.id==r.id then T.__voucher.dailyBox(s,i,changes);break end
          end
        end
        va.prize[#va.prize+1]=tostring(r.id)
      end
      local function bind(name,fn)
        T.handlers[name]=function(args)
          local ok,result=pcall(function()
            local s=E.copy(T.state)local info=D.prepare(s)local changes={}
            local n=fn(s,info,changes,args)
            assert(n>0,'没有可领取的每日奖励')
            X.receipt(s,name,0,n)E.commit(T,s,changes)
            return 'ok'
          end)
          if not ok then return {err='local_daily_rejected',notice=tostring(result):match(':%d+: (.*)')or tostring(result)}end
          return {err='ok',ret=result},function()X.sync(T)end
        end
      end
      T.handlers['active.getActiveInfo']=function()
        local s=E.copy(T.state)local info,changed=D.prepare(s)
        if changed then E.commit(T,s)end
        return {err='ok',ret=E.copy(info)}
      end
      bind('active.getTaskPrize',function(s,info,c,a)
        claimTask(s,info,DB_Daytask.getDataById(tonumber(E.arg(a,1))),c)return 1
      end)
      bind('active.getPrize',function(s,info,c,a)
        claimBox(s,info,DB_Daytask_reward.getDataById(tonumber(E.arg(a,1))),c)return 1
      end)
      bind('active.getAllReward',function(s,info,c)
        local n=0 local va=info.va_active
        for _,r in ipairs(tasks)do
          if tonumber(r.needLv)==tonumber(va.task_level)and (not r.switch or T.localSwitchOpen(r.switch,tonumber(va.level)))
            and not has(va.task_prize,r.id)and(tonumber(va.task[tostring(r.id)])or 0)>=tonumber(r.needNum)then
            claimTask(s,info,r,c)n=n+1
          end
        end
        for _,r in ipairs(boxes)do
          if tonumber(r.needLv)==tonumber(va.task_level)and not has(va.prize,r.id)and(tonumber(info.point)or 0)>=tonumber(r.needScore)then
            claimBox(s,info,r,c)n=n+1
          end
        end
        return n
      end)
      -- Install wrappers after all native overrides (shop, tower and snake).
      function D.installHooks()
        local function hook(name,record)
          local previous=rawget(T.handlers,name)
          if not previous then return end
          T.handlers[name]=function(args,...)
            local state=T.state
            local depth=D.depth or 0;D.depth=depth+1
            local ok,reply,after=pcall(previous,args,...);D.depth=depth
            if not ok then error(reply,0)end
            if depth==0 and type(reply)=='table'and reply.err=='ok'then
              local tracked,err=pcall(record,args,type(reply.ret)=='table'and reply.ret or {},T.state~=state,reply.ret)
              if not tracked then plog('TASK_PROGRESS '..name..': '..tostring(err))end
            end
            return reply,after
          end
        end
        local function wins(typ)
          return function(args,ret)
            if ret.stage_complete~=false and tonumber(ret.getscore or '0')>0 then
              D.record(type(typ)=='function'and typ(args)or typ,tonumber(ret.sweep_times)or 1)
            end
          end
        end
        local function mainType(a)return tonumber(argN(a,3,1))==3 and 26 or 1 end
        for _,name in ipairs({'ncopy.doBattle','ncopy.reFight','ncopy.sweep'})do hook(name,wins(mainType))end
        for _,name in ipairs({'ecopy.doBattle','ecopy.reFight'})do
          hook(name,function(_,ret)
            if ret.stage_complete~=false and type(ret.fightRet)=='string'and #ret.fightRet>0 then
              D.record(2,1,not(tonumber(ret.getscore or '0')>0))
            end
          end)
        end
        hook('awakecopy.doBattle',wins(25));hook('awakecopy.sweep',wins(25))
        for _,name in ipairs({'acopy.atkACopy','acopy.atkGoldTree','acopy.atkGoldTreeByGold','acopy.atkExpTreasure'})do
          hook(name,function(a,ret,changed)
            if tonumber(argN(a,1,0))==300001 then
              if changed and ret.totalDamage then D.record(12,1)end
            elseif (tonumber(ret.getscore)or 0)>0 then D.record(11,1)end
          end)
        end
        hook('explore.explores',function(_,ret,changed)
          if not changed then return end
          local n=0;for _,hit in ipairs(ret)do if hit.ret=='ok'then n=n+1 end end
          D.record(8,n)
        end)
        hook('arena.challenge',function(_,ret,changed)
          if changed and ret.ret=='ok'and type(ret.atk)=='table'then D.record(5,#ret.atk)end
        end)
        local goodsTypes={[1]=22,[2]=23,[11]=19,[13]=24}
        hook('shop.buyGoods',function(a,_,changed)
          if changed then D.record(goodsTypes[tonumber(argN(a,1))],tonumber(argN(a,2,0)))end
        end)
        local function draws(a,_,changed,ret,use,extra)
          if not changed or type(ret)~='table'then return end
          D.record(15,use)
          if extra then D.record(39,use,true)end
        end
        hook('shop.bronzeRecruit',function(a,b,c,d)draws(a,b,c,d,1)end)
        for _,name in ipairs({'shop.goldRecruit','shop.strongerRecruit','shop.legendRecruit','shop.mysteryRecruit'})do
          local isMystery=name=='shop.mysteryRecruit'
          local extra=name=='shop.strongerRecruit'or name=='shop.legendRecruit'
          hook(name,function(a,b,c,d)draws(a,b,c,d,tonumber(argN(a,isMystery and 1 or 2,1)),extra)end)
        end
        for _,v in ipairs({{'forge.enchant',17},{'forge.upgrade',18},{'hero.foster',27},
            {'hero.randomFosterAttr',27},{'tower.resetTower',20},{'airlandexplore.reset',28}})do
          local typ=v[2]
          hook(v[1],function(_,_,changed)if changed then D.record(typ,1)end end)
        end
      end
      T.__dailyProgress=D
    end

    -- 修炼使用原生无参数突破协议；只消耗真实已获得的主线星数。
    do
      local E=require('original/economy')local X=require('original/exchanges')
      require('db/DB_Train')require('db/DB_Switch')require('script/module/Train/MainTrainModel')
      local function syncTrain()
        local reply=T.responses['train.getTrainInfo']
        if reply then MainTrainModel.setTrainData(E.copy(reply.ret))MainTrainModel.refreashBaseInfo()end
      end
      T.handlers['train.getTrainInfo']=function()
        return {err='ok',ret=E.copy(T.responses['train.getTrainInfo'].ret)},syncTrain
      end
      T.handlers['train.trainBreak']=function()
        local ok,result=pcall(function()
          local s=E.copy(T.state)local u=s.responses['user.getUser'].ret
          assert(tonumber(u.level)>=tonumber(DB_Switch.getDataById(22).level),'修炼尚未开放')
          local train=s.responses['train.getTrainInfo'].ret
          local nextId=(tonumber(train.train_id)or 0)+1
          assert(nextId<=DB_Train.getTotalNumber(),'修炼已全部完成')
          local row=DB_Train.getDataById(nextId)
          local need=assert(tonumber(row.costCopystar))local silver=assert(tonumber(row.silverCost))
          assert((tonumber(train.left_score)or 0)>=need,'副本星数不足')
          local changes={}
          if silver>0 then X.apply(s,{{1,0,silver}},1,changes,true)end
          if row.reward then X.apply(s,row.reward,1,changes)end
          train.left_score=tostring(tonumber(train.left_score)-need)train.train_id=tostring(nextId)
          X.receipt(s,'train.trainBreak',nextId,1)E.commit(T,s,changes)
          return 'ok'
        end)
        if not ok then return {err='local_train_rejected',notice=tostring(result):match(':%d+: (.*)')or tostring(result)}end
        return {err='ok',ret=result},function()syncTrain()X.sync(T)end
      end
      T.__trainProgress={sync=syncTrain}
      syncTrain()
    end

    -- Shared native item-rebirth transactions: nested ID array + optional preview=1.
    do
      local E=require('original/economy')local X=require('original/exchanges')
      for _,n in ipairs({'Switch','Normal_config','Vip','Item_arm','Item_normal','Item_treasure','Item_exclusive','Treasurerefine','Treasure_improve','Treasure_awaken','Exclusive_evolve','Exclusive_improve_quality'})do require('db/DB_'..n)end
      local R={}
      local specs={
        arm={rpc='mysteryshop.rebornItem',gate=53,count='arm_reborn_num',free='rebirth_arm_free_times',cost='rebirth_arm_cost'},
        treas={rpc='mysteryshop.rebornTreasure',gate=54,count='treasure_reborn_num',free='rebirth_treasure_free_times',cost='rebirth_treasure_cost'},
        excl={rpc='mysteryshop.rebornExclusive',gate=55,count='exclusive_reborn_num',free='rebirth_special_free_times',cost='rebirth_special_cost'},
      }
      local currency={[1]={'silver','silver_num'},[2]={'soul','soul_num'},[3]={'gold','gold_num'},[11]={'jewel','jewel_num'},[20]={'rime','rime_num'},[21]={'prison','prison_gold_num'},[22]={'awakeRime','awakerime_num'}}
      local function n(v)return tonumber(v)or 0 end
      local function week()
        local now=TimeUtil.getSvrTimeByOffset()local d=os.date('*t',now)
        return os.date('%Y-%m-%d',now-((d.wday+5)%7)*86400)
      end
      local function normalize(s)
        local shop=X.read(s,'mysteryshop.getMysteryShopInfo',{})
        if s.localItemRebirthWeek~=week()then
          local heroCurrent=s.rebirthWeek256==week()
          for kind,spec in pairs(specs)do if kind~='excl'or not heroCurrent then shop[spec.count]='0'end end
          if not heroCurrent then shop.reborn_num='0'end
          s.rebirthWeek256=week()
          s.localItemRebirthWeek=week()
        end
        return shop
      end
      function R.fee(s,kind)
        local spec=specs[kind]local shop=normalize(s)
        local used=n(shop[spec.count])local vip=DB_Vip.getDataById(n(s.responses['user.getUser'].ret.vip))
        local free=n(vip[spec.free])local fee=0
        if used>=free then
          for limit,gold in tostring(DB_Normal_config.getDataById(1)[spec.cost]):gmatch('(%d+)|(%d+)')do fee=n(gold)if used-free+1<=n(limit)then break end end
        end
        return fee,used
      end
      local function put(out,typ,id,amount)
        typ=n(typ)id=n(id)amount=n(amount)if amount<=0 then return end
        assert(typ==6 or typ==7 or typ==14 or currency[typ],'该返还类型尚待接入')
        local key=typ..':'..id
        if not out[key]then out[key]={typ,id,0}end out[key][3]=out[key][3]+amount
      end
      local function add(out,value,exclusivePieces)
        for _,v in ipairs(X.parse(value))do
          if exclusivePieces and (n(v[1])==6 or n(v[1])==7)and BagModel.getBagTypeByTid(n(v[2]))=='excl'then
            local r=DB_Item_exclusive.getDataById(n(v[2]))local id,count=tostring(r.fragment):match('^(%d+)|(%d+)$')
            assert(id and count,'缺少专属碎片换算配置')put(out,7,id,n(count)*n(v[3]))
          else put(out,v[1],v[2],v[3])end
        end
      end
      local function expItems(out,total,ids,db,field)
        if total<=0 then return end
        local options={}
        if type(ids)=='table'then for _,id in ipairs(ids)do local r=db.getDataById(n(id))options[#options+1]={id=n(id),exp=assert(tonumber(r[field]))}end
        else for id in tostring(ids):gmatch('%d+')do local r=db.getDataById(n(id))options[#options+1]={id=n(id),exp=assert(tonumber(r[field]))}end end
        table.sort(options,function(a,b)return a.exp>b.exp end)
        for _,p in ipairs(options)do assert(p.exp>0,'返还经验道具配置异常')local count=math.floor(total/p.exp)if count>0 then put(out,7,p.id,count)total=total-count*p.exp end end
        assert(total==0,'现有返还道具不能精确表示这份旧经验')
      end
      local function forbidPositive(va,fields)
        for _,key in ipairs(fields)do assert(n(va[key])==0,'该高阶养成的返还分支尚待接入：'..key)end
      end
      local function arm(item,out)
        local va=item.va_item_text local row=DB_Item_arm.getDataById(n(item.item_template_id))
        forbidPositive(va,{'armRise','armBreakId','armRuneLevel','armRuneExp'})
        assert(not row.before_id,'突破装备的还原分支尚待接入')
        for _,group in pairs(va.armRune or {})do if type(group)=='table'then assert(next(group)==nil,'符文装备的返还分支尚待接入')end end
        for _,id in pairs(va.armGemHole or {})do assert(n(id)==0,'请先卸下装备宝石')end
        assert(n(va.armReinforceLevel)>0 or n(va.armEnchantExp)>0,'没有可重生的装备养成')
        if n(va.armReinforceLevel)>0 then assert(n(va.armReinforceCost)>0,'旧强化记录缺少实际贝里消耗')put(out,1,0,va.armReinforceCost)end
        expItems(out,n(va.armEnchantExp),row.returnId,DB_Item_normal,'enhance_exp')
        for _,k in ipairs({'armReinforceLevel','armReinforceCost','armEnchantLevel','armEnchantExp'})do va[k]='0'end
      end
      local function treasure(item,out)
        local va=item.va_item_text local row=DB_Item_treasure.getDataById(n(item.item_template_id))
        local exp=n(va.treasureExp)
        assert(exp>0 or n(va.treasureEvolve)>0 or n(va.treasureImproveLevel)>0 or n(va.treasureAwakeLevel)>0,'没有可重生的饰品养成')
        assert(n(va.treasureLevel)==0 or exp>0,'旧饰品缺少强化经验记录')
        if exp>0 then
          expItems(out,exp,row.resolve_exp_item,DB_Item_treasure,'base_exp_arr')
          local rate
          for _,cost in tostring(row.upgrade_cost_arr):gmatch('(%d+)|(%d+)')do if rate then assert(rate==n(cost),'非定额强化费用需要实际消耗记录')else rate=n(cost)end end
          assert(rate,'缺少饰品强化贝里配置')put(out,1,0,exp*rate)
        end
        if n(va.treasureEvolve)>0 then
          local r=DB_Treasurerefine.getDataById(n(row.costId))
          for level=1,n(va.treasureEvolve)do
            for _,v in ipairs(X.parse(assert(r['cost_item_'..level])))do put(out,7,v[2],v[3])end
            for lv,cost in tostring(r.cost_belly):gmatch('(%d+)|(%d+)')do if n(lv)==level then put(out,1,0,cost)end end
          end
        end
        if n(va.treasureImproveLevel)>0 then local r=DB_Treasure_improve.getDataById(n(row.treasure_improve_id))for lv=1,n(va.treasureImproveLevel)do add(out,assert(r.consume[lv]))end end
        if n(va.treasureAwakeLevel)>0 then local r=DB_Treasure_awaken.getDataById(n(row.id))for lv=1,n(va.treasureAwakeLevel)do add(out,assert(r.awaken_material[lv]))end end
        for _,k in ipairs({'treasureLevel','treasureExp','treasureEvolve','treasureImproveLevel','treasureAwakeLevel'})do va[k]='0'end
      end
      local function exclusive(item,out)
        local va=item.va_item_text local row=DB_Item_exclusive.getDataById(n(item.item_template_id))local parts=0
        for _,lv in pairs(va.exclusivePart or {})do parts=parts+n(lv)end
        assert(n(va.exclusiveEvolve)>0 or n(va.exclusiveDevelop)>0 or parts>0,'没有可重生的专属养成')
        if n(va.exclusiveEvolve)>0 then local r=DB_Exclusive_evolve.getDataById(n(row.evolveid))for lv=1,n(va.exclusiveEvolve)do add(out,assert(r['consume'..lv]),true)end end
        if n(va.exclusiveDevelop)>0 then local r=DB_Exclusive_improve_quality.getDataById(n(row.improve_quality_id))for lv=1,n(va.exclusiveDevelop)do add(out,assert(r['consume'..lv]),true)end end
        if parts>0 then
          require('db/DB_Item_exclusiv_enhancement')require('db/DB_Item_exclusive_part')
          local r=DB_Item_exclusiv_enhancement.getDataById(n(row.id))
          for pos,lv in pairs(va.exclusivePart)do local part=DB_Item_exclusive_part.getDataById(n(r['part'..pos..'_id']))for i=1,n(lv)do add(out,assert(part['level'..i..'_consume']),true)end end
        end
        va.exclusiveEvolve='0'va.exclusiveDevelop='0'va.exclusivePart={}
      end
      local resetters={arm=arm,treas=treasure,excl=exclusive}
      local function packet(out,fee)
        local ret={item={},silver='0',fee=tostring(fee)}local values={}
        for _,v in pairs(out)do
          values[#values+1]=v
          if currency[v[1]]then local k=currency[v[1]][1]ret[k]=tostring(n(ret[k])+v[3])else ret.item[tostring(v[2])]=tostring(n(ret.item[tostring(v[2])])+v[3])end
        end
        return ret,values
      end
      function R.run(kind,args)
        assert(args and args:count()>0,'请选择重生物品')
        local ids=tolua.cast(args:objectAtIndex(0),'CCArray')assert(ids and ids:count()==1,'每次请选择一件重生物品')
        local id=n(E.arg(ids,1))local preview=n(E.arg(args,2,0))==1
        local s=E.copy(T.state)local bag=s.responses['bag.bagInfo'].ret
        assert(n(s.responses['user.getUser'].ret.level)>=n(DB_Switch.getDataById(specs[kind].gate).level),'该重生玩法尚未开放')
        local item,owner,key
        if kind=='excl'then item,owner,key=require('original/growth3').find(s,kind,id)else item,owner,key=require('original/gear_growth').find(s,kind,id)end
        if kind~='excl'then assert(owner==bag[kind],'请先卸下待重生的装备或饰品')end
        assert(n(item.item_num)==1,'请先分离这叠旧养成物品')
        local out={}resetters[kind](item,out)
        local fee,used=R.fee(s,kind)local ret,values=packet(out,fee)
        if preview then return ret end
        local changes={}
        if fee>0 then X.apply(s,{{3,0,fee}},1,changes,true)end
        if #values>0 then X.apply(s,values,1,changes)end
        if owner==bag[kind]then changes[key]=E.copy(item)end
        normalize(s)[specs[kind].count]=tostring(used+1)
        X.receipt(s,specs[kind].rpc,id,1)E.commit(T,s,changes)
        return ret
      end
      for kind,spec in pairs(specs)do local kind=kind
        T.handlers[spec.rpc]=function(args)
          local ok,result=pcall(R.run,kind,args)
          if not ok then return {err='local_item_rebirth',notice=tostring(result):match(':%d+: (.*)')or tostring(result)}end
          local preview=n(E.arg(args,2,0))==1
          return {err='ok',ret=result},not preview and function()
            if kind=='excl'then require('original/growth3').sync(T)else require('original/gear_growth').sync(T)end
            if ResolveModel and ResolveModel.setRebornCountInfo then ResolveModel.setRebornCountInfo(T.responses['mysteryshop.getMysteryShopInfo'].ret)end
          end or nil
        end
      end
      local oldShop=T.handlers['mysteryshop.getMysteryShopInfo']
      R.originalShop=oldShop
      T.handlers['zzoff.mysteryshop.getMysteryShopInfo']=function(args)
        local result,after=oldShop(args)local s=E.copy(T.state)local changed=s.localItemRebirthWeek~=week()local shop=normalize(s)
        if changed then E.commit(T,s)end
        for _,spec in pairs(specs)do result.ret[spec.count]=shop[spec.count]end
        return result,after
      end
      T.__itemRebirth=R
      if T.state.localItemRebirthWeek~=week()then
        local state=E.copy(T.state)normalize(state)E.commit(T,state)
      end
      if ResolveModel and ResolveModel.setRebornCountInfo then ResolveModel.setRebornCountInfo(T.responses['mysteryshop.getMysteryShopInfo'].ret)end
    end

-- 原生AdvQuestionCtrl发送[index, tbAnswerOrder[选择]]，1为原表正确答案A。
T.handlers['explore.doEvent']=function(args)
  local E=require('original/economy')local X=require('original/exchanges')
  local ok,result=pcall(function()
    local index=E.int(argN(args,1,-1),0,999999999)
    local answer=E.int(argN(args,2,0),1,3)
    local state=E.copy(T.state)
    local events=state.responses['explore.getExploreInfo'].ret.va_explore.event or {}
    local event
    for _,entry in pairs(events)do if tonumber(entry.index)==index then event=entry break end end
    assert(event,'该奇遇事件不存在')
    require('db/DB_Exploration_things')
    local cfg=DB_Exploration_things.getDataById(tonumber(event.etid))
    assert(cfg and tonumber(cfg.thingType)==9,'该类奇遇动作尚未完成本地结算')
    assert(not event.complete and (tonumber(event.answer)or 0)==0,'该答题已经完成')
    assert(os.time()<assert(tonumber(event.time),'奇遇缺少开始时间')+assert(tonumber(cfg.time)),'该奇遇已经结束')
    local reward=assert(answer==1 and cfg.questionReward or cfg.wrongReward,'该题缺少奖励原表')
    local changes={}
    X.apply(state,reward,1,changes)
    event.answer=tostring(answer)event.complete=true
    X.receipt(state,'explore.doEvent',index,1)
    E.commit(T,state,changes)
    return {answer=tostring(answer),complete=true}
  end)
  if not ok then return {err='local_explore_event_rejected',notice=tostring(result):match(':%d+: (.*)')or tostring(result)}end
  -- 原生回调自身根据同一原表展示并增加钱包，随后校准到已提交存档，避免叠加。
  return {err='ok',ret=result},function()
    X.sync(T)
    if DataCache then DataCache.setExploreInfo(E.copy(T.responses['explore.getExploreInfo'].ret))end
  end
end
T.handlers['explore.cancelEvent']=function(args)
  local E=require('original/economy')local index=tonumber(argN(args,1,-1))local state=E.copy(T.state)
  local events=state.responses['explore.getExploreInfo'].ret.va_explore.event or {}
  for key,event in pairs(events)do
    if tonumber(event.index)==index then
      if type(key)=='number'and key>=1 and key<=#events then table.remove(events,key)else events[key]=nil end
      E.commit(T,state)
      return {err='ok',ret='ok'}
    end
  end
  return {err='no_event',notice='该奇遇事件已经结束'}
end

-- 日常副本共享计数与原生单次购买：数据来自MainCopyModel、BuyBattleTimes、DB_Activitycopy/DB_Vip。
local A={}
local function num(v)return tonumber(v)or 0 end
local function acopyDay(t)return os.date('!%Y-%m-%d',(t or os.time())+28800)end
local function activityConfig(id)
  require('db/DB_Activitycopy')
  local ok,row=pcall(DB_Activitycopy.getDataById,id)
  assert(ok and row,'日常副本配置不存在')return row
end
function A.prepare(state)
  local response=state.responses['acopy.getCopyList']
  assert(response and type(response.ret)=='table','日常副本初始化数据缺失')
  local today=acopyDay()local previous=state.localAcopyDay local changed=false
  for key,entry in pairs(response.ret)do
    if type(entry)=='table'and tonumber(entry.copy_id)then
      local lastDay=previous or(num(entry.rfr_time)>0 and acopyDay(num(entry.rfr_time))or today)
      if lastDay~=today then
        entry.atk_num='0'entry.buy_atknum='0'entry.use_item_num='0'entry.rfr_time=tostring(os.time())changed=true
      end
    end
  end
  if previous~=today then state.localAcopyDay=today changed=true end
  return changed
end
function A.read(state)
  local result={}
  for key,entry in pairs(state.responses['acopy.getCopyList'].ret)do
    if type(entry)=='table'and tonumber(entry.copy_id)then result[tostring(entry.copy_id)]=require('original/economy').copy(entry)end
  end
  return result
end
function A.entry(state,id)
  local info=state.responses['acopy.getCopyList'].ret local key=tostring(id)
  if not info[key]then info[key]={copy_id=key,atk_num='0',buy_atknum='0',use_item_num='0',rfr_time=tostring(os.time()),va_copy_info={}}end
  return info[key]
end
function A.price(cfg,purchase)
  local cost
  for threshold,price in tostring(cfg.buy_gold or ''):gmatch('(%d+)|(%d+)')do
    if purchase>=tonumber(threshold)then cost=tonumber(price)end
  end
  return assert(cost,'该副本没有购买次数费用配置')
end
T.handlers['acopy.getCopyList']=function()
  if A.prepare(T.state)then T.save()end
  return {err='ok',ret=A.read(T.state)}
end
T.handlers['acopy.buyAtkNum']=function(args)
  local E=require('original/economy')local X=require('original/exchanges')
  local ok,result=pcall(function()
    local id=E.int(argN(args,1,0),1,999999999)local cfg=activityConfig(id)
    local state=E.copy(T.state)A.prepare(state)local u=state.responses['user.getUser'].ret
    local firstLevel=assert(tonumber(tostring(cfg.limit_lv):match('^%d+')),'缺少副本开放等级')
    assert(num(u.level)>=firstLevel,'等级不足')
    local entry=A.entry(state,id)local used=num(entry.buy_atknum)
    assert(num(cfg.times_num)+used-num(entry.atk_num)<=0,'仍有挑战次数，请先使用')
    require('db/DB_Vip')local vip=DB_Vip.getDataById(num(u.vip))local limit=0
    for copy,count in tostring(vip.acopy_buytimes or ''):gmatch('(%d+)|(%d+)')do if tonumber(copy)==id then limit=tonumber(count)break end end
    assert(used<limit,'今日可购买次数已用完')
    local cost=A.price(cfg,used+1)local changes={}
    if cost>0 then X.apply(state,{{3,0,cost}},1,changes,true)end
    entry.buy_atknum=tostring(used+1)
    X.receipt(state,'acopy.buyAtkNum',id,1)E.commit(T,state,changes)
    return {copy_id=tostring(id),buy_atknum=entry.buy_atknum,atk_num=entry.atk_num,cost=tostring(cost)}
  end)
  if not ok then return {err='local_acopy_purchase_rejected',notice=tostring(result):match(':%d+: (.*)')or tostring(result)}end
  return {err='ok',ret=result},function()
    X.sync(T)
    if DataCache then DataCache.setActiviyCopyInfo(A.read(T.state))end
  end
end
T.__acopyProgress=A

    -- Original tower request/model contract, not hellchallenge aliases.
    local towerModule=assert(loadfile(wpath()..'fknipirate/Resources/patch/native_pve_tower.lua'))()
    towerModule.install(T,{fight=function(stronghold,layer)
      local ok,packed,won=withTrimmedFormation(T,function()return T.routeFight261(1,buildPeer(T,stronghold,'simple',nil,nil,{kind='tower',layer=layer}))end,nil,false)
      if not ok then error(packed)end return packed,won
    end})
    local snakeModule=assert(loadfile(wpath()..'fknipirate/Resources/patch/native_pve_snake.lua'))()
    snakeModule.install(T,{hpScale=PvE.snakeHP,fight=function(fort,hp)
      local peer=buildPeer(T,fort,'simple',nil,nil,{kind='snake'})assert(#peer.observed.heroes==1,'巨蛇原表须为单目标')
      peer.observed.heroes[1].panel.max_hp=hp
      local ok,packed,won=withTrimmedFormation(T,function()return T.routeFight261(1,peer)end,nil,false)
      if not ok then error(packed)end
      local ADT=require('script/battle/data/battleRecordData/BattleDataADT')local env=getfenv(ADT.reset)
      return packed,won,env.amf3.decode(env.Base64.decodeWithZip(packed))
    end})
    assert(loadfile(wpath()..'fknipirate/Resources/patch/native_recovery_rules.lua'))().install(T)
    local welfare=assert(loadfile(wpath()..'fknipirate/Resources/patch/native_welfare_rules.lua'))()
    welfare.install(T)
    local patchDir=wpath()..'fknipirate/Resources/patch/'
    assert(loadfile(patchDir..'native_event_cycle.lua'))().install(T)
    assert(loadfile(patchDir..'native_voucher_economy.lua'))().install(T)
    local arenaLoadout
    local arenaOK,result=pcall(function()return assert(loadfile(patchDir..'native_arena_loadout.lua'))().install(T)end)
    if arenaOK then arenaLoadout=result else plog('竞技场原生养成接入失败：'..tostring(result))end
    assert(loadfile(patchDir..'native_arena_ladder.lua'))().install(T,PvE,arenaLoadout)
    T.__dailyProgress.installHooks()
    if T.installOpeningChallengeHooks then T.installOpeningChallengeHooks()end
    if T.installOpeningLevelWelfareHooks then T.installOpeningLevelWelfareHooks()end
    if T.installOpeningRouletteHooks then T.installOpeningRouletteHooks()end
    assert(loadfile(wpath()..'fknipirate/Resources/patch/native_vitality.lua'))().install(T)
    welfare.installProgressRules(T,{switches=buildSwitchList,arg=argN})
-- hero.resolve（分解武将）不在 native 的 40 个接口内，直接复用 native 的伙伴回收实现，
-- 避免用另一套“按等级×银币”的自造公式。native 未就绪时不注册，交由原 mod/抓包路径处理。
if T.handlers['mysteryshop.resolveHero'] then
  T.handlers['hero.resolve'] = T.handlers['mysteryshop.resolveHero']
  pcall(function() T.log('hero.resolve 已指向 native 伙伴回收实现') end)
end
-- 保护 orig/hero_growth.lua 中在 pcall 之前直接索引 hero(T.state,hid).htid 的接口，避免非法 hid 抛异常无回包
for _,hrpc in ipairs({'hero.evolve','hero.heroBreak','hero.heroUpdateRank','hero.physiqueAdvance','hero.arroganceUpgrade','hero.beliefAdvance','hero.willLvUp','hero.lifeCardLvUp','hero.superSkillStarLvUp','hero.transcendAdvance','hero.braveAdvance'}) do
  local prev=T.handlers[hrpc]
  if type(prev)=='function' then
    T.handlers[hrpc]=function(args)
      local hid=argN(args,1)
      local hm=T.state and T.state.responses and T.state.responses['hero.getAllHeroes'] and T.state.responses['hero.getAllHeroes'].ret
      if not hid or type(hm)~='table' or not hm[tostring(hid)] then
        return {err='local_hero_growth_rejected',notice='没有这个伙伴'}
      end
      return prev(args)
    end
  end
end
    T.__bootV11Installed=true
    plog('v11 就绪（奖励/星级/进度）')
    return a,b
  end
end)
plog('=== boot v11 安装完毕 ===')
