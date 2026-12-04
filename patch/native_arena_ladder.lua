-- One ranked roster feeds the list, preview, challenge and sparring.
local M={size=1000}
local UID_BASE=1781000000
local INFO,RANKS='arena.getArenaInfo','arena.getRankList'
local themed={
 {'四皇','白胡子','红发','凯多','玲玲','黑胡子','马尔高','烬','卡塔库栗'},
 {'海军','战国','戈普','青雉','黄猿','赤犬','藤虎','荒牧','可比'},
 {'七武海','米霍克','汉库珂','克洛克达尔','多弗拉门戈','大熊','甚平','罗','莫利亚'},
 {'超新星','路飞','佐罗','罗','基德','霍金斯','卡彭','邦妮','阿普'},
 {'草帽','路飞','佐罗','山智','奈美','乔巴','罗宾','布鲁克','弗兰奇'},
 {'和之国','凯多','大和','御殿','烬','昆因','杰克','佐罗','犬岚'},
 {'奶盾反击','战国','巴尔托洛梅奥','卡彭','白星','乔巴','马尔高','克拉松'},
 {'控场爆发','青雉','雷利','红发','藤虎','巴雷特','乌塔','萨波'},
}
local nickA={'北海','深蓝','不眠','赤帆','旧岛','长潮','微光','凛风','黑礁','无名','惊涛','暮港','云帆','盐雾','月白','归航',
 '雾里','琥珀','鲸落','远岬','暖流','西岸','烈日','极夜','自由','漫游','浮木','黎明','松风','红月','雨燕','逆流'}
local nickB={'掌舵人','瞭望手','海猫','酒馆常客','拾贝人','探路者','吹笛人','夜行船','哨兵','收藏家','邮差','旅人','造船匠','灯塔主','游侠','沧浪',
 '风帆','铁锚','海星','浪尖','白鲸','听潮者','纸船','剑客','赏金客','老舵手','行商','向导','无灯岛','水手','遗迹客','霞影'}
local aliases={
 {'白胡子','白胡子','纽哥特','纽盖特'},{'红发','红发','香克斯','杰克斯'},
 {'凯多','凯多','盖德'},{'玲玲','大妈','玲玲'},{'黑胡子','黑胡子','提奇','蒂奇'},
 {'青雉','青雉','库赞'},{'赤犬','赤犬','萨卡斯基'},{'黄猿','黄猿','波尔萨利诺'},
 {'藤虎','藤虎','一笑'},{'荒牧','荒牧','绿牛'},{'戈普','戈普','卡普'},
 {'米霍克','米霍克','鹰眼'},{'克洛克达尔','克洛克达尔','鳄鱼'},
 {'汉库珂','汉库珂','汉库克','波尔·汉库'},{'大熊','巴索罗缪','大熊'},
 {'巴尔托洛梅奥','巴尔托洛梅奥','巴托洛米奥'},
 {'罗','特拉法尔加','外科医生·罗'},{'卡彭','卡彭','贝基'},
 {'路飞','路飞'},{'佐罗','佐罗','索隆'},{'山智','山智','山治'},
 {'奈美','奈美','娜美'},{'马尔高','马尔高','马尔科'},{'可比','可比','克比'},
 {'乔巴','乔巴'},{'罗宾','罗宾'},{'御殿','御殿','御田'},{'邦妮','邦妮','波妮'},
}
local supports={['白星']=true,['乔巴']=true,['克拉松']=true,['马尔高']=true,['乌塔']=true,['布玲']=true,['蔓谢丽']=true,['薇薇']=true,['可比']=true}
local function identity(name)
 for _,group in ipairs(aliases)do
  for i=2,#group do if name:find(group[i],1,true)then return group[1]end end
 end
 return name:gsub('^.-·',''):gsub('%s','')
end
local function nickname(slot,period)
 local perm=((slot-1)*339+period*79)%1024
 return nickA[math.floor(perm/32)+1]..nickB[perm%32+1]
end
local function rosterSource()
 local byId,groups,models,ids={}, {}, {},{}
 local files=CCFileUtils and CCFileUtils:sharedFileUtils()
 local function has(kind,asset)
  if type(asset)~='string' or asset=='' then return false end
  local path='images/base/hero/'..kind..'/'..asset
  local ok,x=pcall(function()return files:isFileExist(path)end)
  if ok and x then return true end
  local ok2,resolved=pcall(function()return files:fullPathForFilename(path)end)
  return ok2 and type(resolved)=='string'and resolved~=''and resolved~=path
 end
 local function usable(row)
  return has('head_icon',row.head_icon_id)
   and (has('action_module',row.action_module_id)or has('action_module_b',row.action_module_id))
 end
 -- The real resource API only: do not treat a DB name as proof of having pixel assets.
 for k,raw in pairs(DB_Heroes.Heroes)do
  local id=tonumber(tostring(k):match('^id_(%d+)$'))or (type(raw)=='table'and tonumber(raw[1]))
  if id then ids[#ids+1]=id end
 end
 table.sort(ids)
 local seen={}
 for _,id in ipairs(ids)do
  if not seen[id]then
   seen[id]=true
   local r=DB_Heroes.getDataById(id)
   local q=tonumber(r.star_lv)or 0
   local name=tostring(r.name or '')
   if q>=7 and (tonumber(r.is_monster)or 0)==0 and (tonumber(r.normal_attack)or 0)>0
     and (tonumber(r.rage_skill_attack)or 0)>0 and name~=''and not name:find('测试',1,true)
     and usable(r)then
    local ident=identity(name)
    local model=tonumber(r.model_id)
    if model and model>0 then ident=models[model]or ident;models[model]=ident end
    local atk=math.max(1,tonumber(r.base_physical_attack)or 0,tonumber(r.base_magic_attack)or 0)
    local def=(tonumber(r.base_physical_defend)or 0)+(tonumber(r.base_magic_defend)or 0)
    local h={id=id,quality=q,who=ident,cfg=r,front=math.floor((tonumber(r.base_hp)or 0)*2/atk+500*def/atk+.5),
       attack=math.floor(atk+10*math.max(0,tonumber(r.base_critical)or 0)),
       support=supports[ident] or name:find('蔓谢丽',1,true)~=nil or name:find('布玲',1,true)~=nil}
    byId[id]=h;groups[#groups+1]=h
   end
  end
 end
 assert(#groups>=18,'本机红金伙伴资源不足，已停止生成不完整的竞技场阵容')
 return groups,byId
end
local function createRosters(pool,period)
 local out,used={},{}
 local kits={}
 for i,role in ipairs({'front','front','attack','support','attack','attack'})do
  local by={}
  for _,h in ipairs(pool)do
   local score= role=='front' and h.front or role=='attack' and h.attack or (h.support and 1000000 or h.front)
   by[#by+1]={hero=h,score=score}
  end
  table.sort(by,function(a,b)return a.score==b.score and a.hero.id<b.hero.id or a.score>b.score end)
  kits[i]=by
 end
 for slot=1,M.size do
  local theme=1+((slot*11+period*3)%#themed)
  local useTheme=(slot%5==0 or slot%13==1)
  local themeOf={}
  if useTheme then for i=2,#themed[theme]do themeOf[themed[theme][i]]=true end end
  local seed=(slot*16381+period*131)%2147483646+1
  local function pick(list)
   seed=seed*16807%2147483647
   return list[1+seed%#list]
  end
  local function attempt()
   local team,who,ids={}, {},{}
   for pos, kit in ipairs(kits)do
    local choices,localTheme={},{}
    local min,max=7,8
    if slot<=20 then
     min=pos==1 and 9 or (pos==2 or pos==5 or pos==6)and 8 or 7;max=12
    elseif slot<=180 then min=(pos==2 or pos==6)and 8 or 7;max=10 end
    local function collect(onlyRole,quality)
     choices,localTheme={},{}
     for i,w in ipairs(kit)do
      local h=w.hero
      local roleOK=(pos==4 and h.support)or(pos~=4 and not h.support and i<=math.ceil(#kit*.68))
      if not who[h.who]and (not onlyRole or roleOK)and (not quality or (h.quality>=min and h.quality<=max))then
       choices[#choices+1]=h
       if themeOf[h.who]then localTheme[#localTheme+1]=h end
      end
     end
    end
    collect(true,true)
    if #choices==0 then collect(false,true)end
    if #choices==0 then collect(true,false)end
    if #choices==0 then collect(false,false)end
    assert(#choices>0,'红金角色池不够六个独立角色')
    local h=pick(#localTheme>0 and pos~=4 and localTheme or choices)
    team[pos]=h.id;who[h.who]=true;ids[pos]=h.who
   end
   table.sort(ids)
   local key=table.concat(ids,'/')
   if not used[key]then used[key]=true;return team end
  end
  local team
  for _=1,64 do team=attempt();if team then break end end
  assert(team,'竞技场阵容去重容量不足')
  out[slot]={theme=theme,ids=team}
 end
 return out
end

local roles={
 {weight=1.05,hp=.88,atk=.044,def=.060,speed=103},
 {weight=1.02,hp=.84,atk=.047,def=.055,speed=104},
 {weight=.96,hp=.77,atk=.052,def=.048,speed=105},
 {weight=.88,hp=.70,atk=.042,def=.038,speed=118},
 {weight=1.00,hp=.63,atk=.064,def=.042,speed=112},
 {weight=1.09,hp=.57,atk=.078,def=.037,speed=108},
}
local function round(v)return math.floor(v+.5)end
local function spread(slot,period)return ((slot*97+period*13)%101)/100 end
local function upvalue(fn,key)
 for i=1,60 do
  local name,value=debug.getupvalue(fn,i)
  if not name then break end
  if name==key then return i,value end
 end
end
local function shallow(t)
 local out={} for key,value in pairs(t)do out[key]=value end return out
end
local function info(r,k)return r[k] and r[k].ret or {}end
local function day()return math.floor((os.time()+28800)/86400)end

function M.install(T,pve,loadout)
 local E=require('original/economy')
 local rankHandler=assert(rawget(T.handlers,RANKS),'原竞技场排行榜未注册')
 local index,readOriginal=upvalue(rankHandler,'readRows')
 assert(index and type(readOriginal)=='function','缺少原竞技场共享榜单入口')
 require('db/DB_Heroes')
 local pool,byId=rosterSource()
 local rosterPeriod,rosters
 local function roster(slot,period)
  if rosterPeriod~=period then
   rosters=createRosters(pool,period);rosterPeriod=period
  end
  return rosters[slot]
 end
 T.__arenaRosterCatalog={pool=pool,byId=byId,roster=roster}
 if loadout then
  local challenge=assert(rawget(T.handlers,'arena.challenge'))
  local panelIdx,panelPeer=upvalue(challenge,'panelPeer')
  assert(panelIdx and type(panelPeer)=='function','缺少原竞技场编队入口')
  debug.setupvalue(challenge,panelIdx,function(row,profile)
   if profile and profile.offlineArena and tonumber(row.uid)==profile.pid then
    return {uname=row.uname,observed=E.copy(profile)}
   end
   return panelPeer(row,profile)
  end)
 end
 local function snapshot(u)
  local state=T.state
  local level=math.max(1,tonumber(u.level)or 1)
  local maxLevel=math.max(1,tonumber(u.max_level)or level)
  level=math.min(maxLevel,level)
  local period=day()
  local anchor=state.offlineArenaAnchor
  if anchor and anchor.owner==tostring(u.uid)and anchor.day==period and anchor.level==level and anchor.cap==maxLevel then return anchor end
  local live=UserModel and UserModel.getUserInfo and UserModel.getUserInfo()
  local measured=tonumber(live and live.fight_value)or 0
  if measured<=0 then measured=tonumber(u.fight_value)or tonumber(u.fight_force)or 0 end
  local hp,atk,def=pve.stats(level)
  local floor=math.max(3575,round(hp/16+atk*2+def*2))
  anchor={owner=tostring(u.uid),day=period,level=level,cap=maxLevel,force=math.max(floor,measured)}
  state.offlineArenaAnchor=anchor
  T.save()
  return anchor
 end
 local cached,profiles,boardRank,boardAnchor,boardOrigin,boardSlots=nil,{},nil,nil,nil,nil
 local function rival(slot,rank,mine,anchor)
  local drift=spread(slot,anchor.day)
  local top=rank<=20
  local choice=roster(slot,anchor.day)
  local theme=(choice.theme-1)%4+1
  local lv,base
  if top then
   local hp,atk,def=pve.stats(anchor.cap)
   lv=anchor.cap
   base=math.max((hp/16+2*atk+2*def)*6,anchor.force*(1.35+.4*(20-rank)/19))
  elseif rank<mine then
   local distance=mine-rank
   lv=math.min(anchor.cap,anchor.level+math.min(5,math.floor(distance/3)))
   base=anchor.force*(1.02+.23*math.min(10,distance)/10)
  else
   lv=math.max(1,anchor.level-math.floor(drift*4))
   base=anchor.force*(.80+.18*drift)
  end
  local uid=UID_BASE+slot
  local force=math.max(6,round(base))
  local squad,heroes={},{}
  local assigned=0
  local evolve=math.min(12,math.floor(lv/6)+(top and 1 or 0))
  local breakthrough=lv>=22 and math.min(5,math.floor((lv-12)/12))or 0
  local rankNum=lv>=67 and math.min(15,2+math.floor((lv-67)/3)+(top and 2 or 0))or 0
  local ship,shipLevel,pet,aux=1,0,nil,nil
  if loadout then ship,shipLevel,pet,aux=loadout(theme,lv,top)end
  for pos=1,6 do
   local id=choice.ids[pos]
   local job=roles[pos]
   local power=pos==6 and force-assigned or math.floor(force*job.weight/6)
   assigned=assigned+power
   local cfg=byId[id].cfg
   local physical=(tonumber(cfg.base_physical_attack)or 0)>=(tonumber(cfg.base_magic_attack)or 0)
   local panel={fight_force=power,max_hp=math.max(1,round(power*job.hp)),
    physical_atk=math.max(1,round(power*job.atk*(physical and 1 or .7))),
    magical_atk=math.max(1,round(power*job.atk*(physical and .7 or 1))),
    physical_def=math.max(1,round(power*job.def)),magical_def=math.max(1,round(power*job.def)),
    speed=job.speed+slot%3}
   local card={htid=tostring(id),skin=tostring(id),level=tostring(lv),evolve_level=tostring(evolve),rank_num=tostring(rankNum),break_num=tostring(breakthrough),
    star=tostring(cfg.star_lv),panel=panel,fight_force=tostring(power)}
   squad[pos]=card
   heroes[pos]={id=id,pos=pos-1,skin=id,level=lv,evolve=evolve,evolve_level=evolve,rank_num=rankNum,break_num=breakthrough,will_level=0,star=tonumber(cfg.star_lv),panel=panel}
  end
  local name=nickname(slot,anchor.day)
  local row={position=tostring(rank),uid=tostring(uid),uname=name,level=tostring(lv),
   figure=squad[1].htid,ship_figure=tostring(ship),pet=tostring(pet and pet[1]or 0),armyId='0',utid='1',luck='0',title='0',
   figure_frame='0',fight_force=tostring(force),squad=squad,bench={}}
  profiles[uid]={pid=uid,display_name=name,figure=tonumber(row.figure),level=lv,ship=ship,
   ship_level=shipLevel,mainPet=pet,auxiliary=aux,offlineArena=aux~=nil,fight_force=force,heroes=heroes,bench={}}
  return row
 end
 local function slotsKey(slots)
  local keys={}
  for uid,rank in pairs(slots)do
   local n=tonumber(uid)
   if n and n>UID_BASE and n<=UID_BASE+M.size then keys[#keys+1]=uid..':'..tostring(rank)end
  end
  table.sort(keys);return table.concat(keys,',')
 end
 local function rows(responses,progress)
  local u=info(responses,'user.getUser')
  local base=info(responses,INFO).res or {}
  local origin=math.max(1,math.min(M.size,tonumber(base.position)or 4))
  local mine=math.max(1,math.min(M.size,tonumber(progress.rank)or origin))
  local anchor=snapshot(u)
  local slots=progress.slots or {}
  local key=slotsKey(slots)
  if not cached or boardRank~=mine or boardAnchor~=anchor or boardOrigin~=origin or boardSlots~=key then
   cached,profiles={},{}
   local mapped={}
   for uid,rank in pairs(slots)do
    local slot=tonumber(uid) and tonumber(uid)-UID_BASE
    rank=tonumber(rank)
    if slot and slot>=1 and slot<=M.size and rank and rank>=1 and rank<=M.size then mapped[rank]=slot end
   end
   local used={}
   for rank=1,M.size do
    if rank~=mine then
     local slot=mapped[rank]or rank
     if (slots[tostring(UID_BASE+slot)]==nil or mapped[rank]) and not used[slot]then
      cached[tostring(rank)]=rival(slot,rank,mine,anchor)
      used[slot]=true
     end
    end
   end
   -- A pre-existing save may already have climbed from its captured position.
   -- Fill any holes without duplicating a displaced UID.
   local nextSlot=1
   for rank=1,M.size do
    if rank~=mine and not cached[tostring(rank)]then
     while used[nextSlot]or nextSlot==origin do nextSlot=nextSlot+1 end
     if nextSlot<=M.size then cached[tostring(rank)]=rival(nextSlot,rank,mine,anchor);used[nextSlot]=true end
    end
   end
   boardRank,boardAnchor,boardOrigin,boardSlots=mine,anchor,origin,key
  end
  local proxy=shallow(responses)
  local original=shallow(base);original.opponents={}
  proxy[INFO]={ret={res=original}};proxy[RANKS]={ret={}}
  local result={}
  for k,row in pairs(cached)do result[k]=row end
  -- Reuse the built-in local player's row (real live lineup and power).
  result[tostring(mine)]=readOriginal(proxy,progress)[tostring(progress.rank)]
  return result
 end
 -- All original arena entry points share this upvalue. This also updates
 -- lookups used by challenge, public formation details and friend.pk.
 assert(debug.setupvalue(rankHandler,index,rows)=='readRows')
 local priorPanel=T.arenaObservedPanel
 T.arenaObservedPanel=function(uid)
  uid=tonumber(uid)
  if uid and uid>UID_BASE and uid<=UID_BASE+M.size then return profiles[uid]end
  return priorPanel and priorPanel(uid)
 end
 T.handlers[RANKS]=function(...)
  local reply,after=rankHandler(...)
  local list={}
  for rank=1,100 do list[tostring(rank)]=reply.ret[tostring(rank)]end
  return {err=reply.err,ret=list},after
 end
end
return M
