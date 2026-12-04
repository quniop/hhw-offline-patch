-- Offline PvE tuning. Original encounter roster, positions and skills stay untouched.
local M={difficulty=1,snakeHP=1}
local anchors={
 {1,320,55,12},{10,2500,400,100},{20,12000,1800,450},
 {30,55000,7500,2000},{40,200000,24000,6500},{50,580000,65000,18000},
 {60,1250000,130000,38000},{70,2400000,240000,72000},
 {85,6500000,600000,180000},{100,16000000,1400000,420000},
}
function M.stats(level)
 local lv=math.max(1,tonumber(level)or 1)
 for i=2,#anchors do
  local a,b=anchors[i-1],anchors[i]
  if lv<=b[1]then
   local t=(lv-a[1])/(b[1]-a[1])
   return a[2]+(b[2]-a[2])*t,a[3]+(b[3]-a[3])*t,a[4]+(b[4]-a[4])*t
  end
 end
 local a=anchors[#anchors];return a[2],a[3],a[4]
end
function M.panel(mon,suffix,mode)
 local lv=math.max(1,tonumber(mon.level)or 1)
 mode=mode or {}
 if mode.kind=='snake' then -- giant snake's independent score/HP contract
  return {max_hp=1200+lv*120,physical_atk=40+lv*8,magical_atk=30+lv*6,
   physical_def=15+lv*4,magical_def=15+lv*4,speed=80+lv,fight_force=500+lv*50}
 end
 local scale=({simple=1,normal=1.4,hard=2.2})[suffix]or 1
 if mode.kind=='elite'then scale=1.6
 elseif mode.kind=='awake'then scale=1.8
 elseif mode.kind=='daily'then
  scale=1.2+1.3*(math.max(1,mode.tier)-1)/math.max(1,mode.tiers-1)
 elseif mode.kind=='tower'then scale=1+0.05*mode.layer end
 local hp,atk,def=M.stats(lv)
 scale=scale*M.difficulty*(0.85+0.08*math.max(1,tonumber(mon.star)or 1))
 -- Keep the tutorial's opening enemy approachable; from the next stage
 -- onward the original boss position/flag receives its normal multiplier.
 local boss=mon.boss and not mode.tutorial
 hp,atk,def=hp*scale*(boss and 2 or 1),atk*scale*(boss and 1.3 or 1),def*scale*(boss and 1.2 or 1)
 local function round(v)return math.max(1,math.floor(v+0.5))end
 return {max_hp=round(hp),physical_atk=round(atk),magical_atk=round(atk*0.85),
  physical_def=round(def),magical_def=round(def),speed=tonumber(mon.speed)or (80+lv),
  fight_force=round(hp/16+atk*2+def*2)}
end
return M
