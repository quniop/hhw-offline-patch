-- Native competition loadout bridge: the captured-opponent constructor
-- normally replaces ship and cannon replies with archival defaults.
local M={}
local function up(fn,key)
 if type(fn)~='function'then return end
 for i=1,90 do
  local n,v=debug.getupvalue(fn,i)
  if not n then break end
  if n==key then return i,v end
 end
end
local function finder(fn,key)
 local i,v=up(fn,key)
 assert(i and type(v)=='function','竞技场原生编队契约缺少 '..key)
 return i,v
end
function M.install(T)
 for _,name in ipairs({'Ship','Super_ship','Ship_cannon','Shell','Pet'})do require('db/DB_'..name)end
 local function exists(db,id)
  local ok,row=pcall(db.getDataById,id)
  return ok and row and tonumber(row.id)==id and row or nil
 end
 local fleets={}
 local specs={
  {ship=2043,pet=701,shells={30043,30075,30054,30041}},
  {ship=2075,pet=702,shells={30070,30043,30075,30054}},
  {ship=54,pet=703,shells={30041,30054,30043,30075}},
  {ship=2075,pet=705,shells={30054,30070,30075,30041}},
 }
 assert(exists(DB_Ship,1),'缺少初始主船模板')
 for theme,s in ipairs(specs)do
  local shells={}
  for _,id in ipairs(s.shells)do
   local r=exists(DB_Shell,id)
   if r and (tonumber(r.shell_skill)or 0)>0 then shells[#shells+1]=id end
  end
  fleets[theme]={ship=(exists(DB_Super_ship,s.ship)or exists(DB_Ship,s.ship))and s.ship or 1,pet=exists(DB_Pet,s.pet)and s.pet or nil,shells=shells}
 end
 local cannons={}
 for i=1,8 do
  local id=10000+i;local row=exists(DB_Ship_cannon,id)
  if row then cannons[#cannons+1]={id=id,level=assert(tonumber(row.need_lv))}end
 end
 local _,train=finder(T.routeFight261,'train')
 local _,opp=finder(train,'opponent')
 local obsIndex,observed=finder(opp,'observedOpponent')
 local teamIndex,team=finder(observed,'teamLoadout')
 local unitIndex,unit=finder(observed,'unit')
 local context
 debug.setupvalue(observed,teamIndex,function(side,replies,offset)
  if context and offset==2000 then
   for _,key in ipairs({'environcard.getInfo','environcard.getSubBarInfo','fiercecard.getAllFierceCard','weathersupport.getInfo'})do
    replies[key]=nil -- archival endgame inference is not part of this offline roster
   end
   for k,v in pairs(context.auxiliary)do replies[k]={ret=v}end
  end
  return team(side,replies,offset)
 end)
 debug.setupvalue(observed,unitIndex,function(id,htid,pos,level,hp,detail,...)
  if context and type(id)=='number'and id>=50000001 and id<=50000006 then
   local hero=context.heroes[pos+1]
   if hero and hero.id==htid then detail.break_num=hero.break_num end
  end
  return unit(id,htid,pos,level,hp,detail,...)
 end)
 debug.setupvalue(opp,obsIndex,function(peer,...)
  local before=context
  context=peer.observed and peer.observed.offlineArena and peer.observed or nil
  local ok,a,b,c=pcall(observed,peer,...);context=before
  if not ok then error(a,0)end
  return a,b,c
 end)
 local preview=T.routePublicFormation284
 T.routePublicFormation284=function(peer,...)
  local ret=preview(peer,...)
  if peer and peer.observed and peer.observed.offlineArena then ret.level=peer.observed.level end
  return ret
 end
 return function(theme,level,top)
  local f=fleets[theme]
  local ship=level>=40 and f.ship or 1
  local strengthen=math.min(level,100)
  local pet=f.pet and level>=40 and {f.pet,strengthen,math.min(10,math.floor((level-30)/6)+(top and 2 or 0)),0}or nil
  local a={
   ['mainship.getShipInfo']={main_ship=tostring(ship),ship={
    [tostring(ship)]={strengthen_level=tostring(strengthen),improve_level=tostring(level>=40 and math.floor((level-30)/10)or 0)}}},
   ['mainship.getGunBarInfo']={gun_bar_info={}},
   ['pet.getPetFormationInfo']={masterPet=pet and {pet_tmpl=tostring(pet[1]),level=tostring(pet[2]),evolve_level=tostring(pet[3])}or {},copyFormation={}},
  }
  if #f.shells>0 then
   local gunLevel=math.max(1,math.floor((level-50)*1.5)+(top and 10 or 0))
   for i,c in ipairs(cannons)do
    if level>=c.level then
     local main=f.shells[(i-1)%#f.shells+1]
     local secondary=level>=64 and #f.shells>1 and f.shells[i%#f.shells+1]or 0
     a['mainship.getGunBarInfo'].gun_bar_info[tostring(c.id)]={tostring(gunLevel),tostring(main),tostring(secondary),{}}
    end
   end
  end
  return ship,strengthen,pet,a
 end
end
return M
