-- FFTLIVE-MODULE protocol=1 version=1.23
local dir=(os.getenv('LOCALAPPDATA') or '') .. '/FastFoodTrainerLive/'
local function put(s)
  local f=io.open(dir..'status.txt','w'); if f then f:write(tostring(os.time())..'\nLIVE 1.23 | '..s); f:close() end
end
local function valid(o) return o and o:IsValid() end
local function read(o,k) local ok,v=pcall(function() return o[k] end); if ok and type(v)=='number' and v==v and math.abs(v)<math.huge then return v end end
local function command()
  local f=io.open(dir..'command.txt','r'); if not f then return {} end
  local s=f:read('*a'); f:close(); local stamp,m,money,x,xp,p,t,stock,diag,fast,noburn=s:match('^(%d+) ([01]) ([%d.]+) ([01]) (%d+) ([01]) ([01]) ([01]) (%d+) ([01]) ([01])%s*$')
  stamp=tonumber(stamp); money=tonumber(money); xp=tonumber(xp)
  if not stamp or math.abs(os.time()-stamp)>5 or not money or money<1 or money>100000000 or not xp or xp<1 or xp>100 then return {} end
  return {money=m=='1',moneyTarget=money,xp=x=='1',xpTarget=xp,pop=p=='1',freeze=t=='1',stock=stock=='1',diag=tonumber(diag),fast=fast=='1',noburn=noburn=='1'}
end
local function locate(o,names,lo,hi,integer)
  for _,k in ipairs(names) do local v=read(o,k); if v and v>=lo and v<=hi and (not integer or v%1==0) then return k,v end end
end
local specs={
  {label='Argent',flag='money',target='moneyTarget',names={'Money','RestaurantMoney','CurrentMoney','TotalMoney','CurrentRestaurantMoney'},lo=-100000000,hi=100000000,fmt='%.2f'},
}
-- Keep the original clock speed only for the same live object.
local clock=nil
local function clockId(o)
  local ok,v=pcall(function() return o:GetAddress() end)
  if ok and type(v)=='number' and v~=0 then return v end
end
local function freezeClock(gs,enabled,solo)
  local speed=read(gs,'GameTimeMultiplier'); local gameTime=read(gs,'GameTime')
  local id=clockId(gs)
  if clock and clock.id~=id then clock=nil end
  local state='OFF'
  if enabled then
    if not solo then state='BLOCKED'
    elseif not speed or not id then state='NON TROUVE'
    else
      if not clock then clock={id=id,original=speed} end
      if speed~=0 then pcall(function() gs.GameTimeMultiplier=0 end) end
      speed=read(gs,'GameTimeMultiplier')
      state=speed==0 and 'ACTIVE' or 'ERROR'
    end
  elseif clock then
    if not solo then state='RESTAURATION EN ATTENTE (solo)'
    elseif speed==0 then
      pcall(function() gs.GameTimeMultiplier=clock.original end)
      speed=read(gs,'GameTimeMultiplier')
      if speed==clock.original then clock=nil else state='ERROR RESTAURATION' end
    else clock=nil end
  end
  return 'Temps: '..state..' | vitesse='..tostring(speed)..' | horloge='..tostring(gameTime)
end
-- Reflect exact signatures only: do not invoke guessed Blueprint functions.
local function reflected(gs)
  local funcs={}
  local ok,err=pcall(function()
    local cl=gs:GetClass()
    for i=1,5 do
      if not valid(cl) then break end
      cl:ForEachFunction(function(fn)
        local n=fn:GetFName():ToString()
        if funcs[n] then return end
        local params={}
        local inspected,why=pcall(function()
          fn:ForEachProperty(function(p)
            local name=p:GetFName():ToString()
            local kind='?'
            pcall(function() kind=p:GetClass():GetFName():ToString() end)
            params[#params+1]={name=name,kind=kind}
          end)
        end)
        funcs[n]={params=params,ok=inspected,why=why}
      end)
      cl=cl:GetSuperStruct()
    end
  end)
  return funcs,ok and 'OK' or tostring(err)
end
local cache={}
local function functions(gs)
  local id=clockId(gs)
  if cache.id~=id or not cache.funcs or os.time()-(cache.at or 0)>=10 then
    local f,e=reflected(gs); cache={id=id,funcs=f,error=e,at=os.time()}
  end
  return cache.funcs,cache.error
end
local function signal(gs,key,event,value)
  local funcs=functions(gs)
  local sig=funcs[event..'__DelegateSignature']
  if sig and sig.ok then
    local args={}
    if #sig.params==1 then
      local p=sig.params[1]
      local name=p.name:lower()
      -- Only accept an unambiguous absolute value argument, never a delta.
      local expected=({RestaurantPopularity='popularity',RestaurantMoney='money',Money='money',CurrentMoney='money',TotalMoney='money',CurrentRestaurantMoney='money'})[key] or 'exp'
      if not (name==expected or name=='restaurant'..expected or name=='new'..expected or name=='newrestaurant'..expected or name=='value' or name=='newvalue') then return 'signature non reconnue' end
      if p.kind~='FloatProperty' and p.kind~='DoubleProperty' and p.kind~='IntProperty' then return 'type signature non reconnu' end
      if p.kind=='IntProperty' and value%1~=0 then return 'type incompatible' end
      args={value}
    elseif #sig.params~=0 then return 'signature non reconnue' end
    local ok=pcall(function() gs[event]:Broadcast(table.unpack(args)) end)
    if ok then return 'notification envoyee' end
  end
  local name='OnRep_'..key
  local f=funcs[name]
  if f and f.ok and #f.params==0 then
    local ok=pcall(function() gs[name](gs) end)
    if ok then return 'OnRep appele' end
  end
  return 'actualisation UI non confirmee'
end
-- Use the game's cumulative XP and its real award function, not the level threshold.
local xpBoost=nil
local function xpTotal(gs)
 local ok,v=pcall(function() return gs:GetTotalGainedExp() end)
 if ok and type(v)=='number' and v==v and v>=0 and v<=2147483647 and v%1==0 then return v end
end
local function boostXP(gs,c,solo)
 local id=clockId(gs)
 local v=read(gs,'ExpMultiplier')
 local state='OFF'; local note=''
 if not solo or not id then
  xpBoost=nil
  state=c.xp and 'BLOCKED' or 'OFF'
 else
  -- 1000 was observed in the user's unmodified GameState. Only undo values
  -- that match the old trainer's integer x2..x100 threshold writes.
  if v and v>=2000 and v<=100000 and v%1000==0 then
   local ok=pcall(function() gs.ExpMultiplier=1000 end)
   v=read(gs,'ExpMultiplier')
   if ok and v==1000 then note=' | seuil restaure'; xpBoost=nil
   else state='ERROR SEUIL'; xpBoost=nil end
  end
  if state~='ERROR SEUIL' then
   if not c.xp or c.xpTarget==1 then xpBoost=nil; state=c.xp and 'ACTIVE x1 (normal)' or 'OFF'
   elseif v~=1000 then xpBoost=nil; state='NON TROUVE | seuil inattendu'
   else
    local ok,e=pcall(function()
     local total=xpTotal(gs)
     local level=read(gs,'RestaurantLevel')
     local maxLevel=read(gs,'MaxRestaurantLevel')
     local factor=c.xpTarget
     if not total or not level or not maxLevel then xpBoost=nil; state='NON TROUVE | progression'; return end
     if not xpBoost or xpBoost.id~=id or xpBoost.factor~=factor then
      xpBoost={id=id,factor=factor,last=total,awards=0,bonus=0}
      state='ATTENTE GAINS x'..factor; return
     end
     local gain=total-xpBoost.last
     xpBoost.last=total
     state='ACTIVE x'..factor
     if level<maxLevel and gain>0 and gain<=10000 then
      local bonus=math.min(gain*(factor-1),2147483647-total)
      if bonus>0 then
       local success=pcall(function() gs:AddRestaurantExp(bonus) end)
       local after=xpTotal(gs)
       -- Never count our own bonus again or retry an uncertain award.
       if not after then xpBoost=nil; state='ERROR LECTURE'; return end
       xpBoost.last=after
       if success and after>total then
        xpBoost.awards=xpBoost.awards+1; xpBoost.bonus=xpBoost.bonus+(after-total)
       else state='ERROR AJOUT XP' end
      end
     elseif gain>10000 or gain<0 then state='ACTIVE x'..factor..' | resynchronise' end
    end)
    if not ok then xpBoost=nil; state='ERROR XP'; note=note..' | '..tostring(e) end
   end
  end
 end
 local details=xpBoost and (' | gains bonifies='..xpBoost.awards..' | bonus total='..xpBoost.bonus) or ''
 return 'XP gains: '..state..' | ExpMultiplier='..tostring(v)..' | XP='..tostring(read(gs,'RestaurantExp'))..details..note
end
local popCache={}
local function popularity(gs,c,solo)
  local id=clockId(gs)
  if popCache.id~=id then popCache={id=id} end
  local v=read(gs,'RestaurantPopularity'); local state='OFF'
  if c.pop then
    if not solo then state='BLOCKED'; popCache.enabled=false
    elseif not v or v<0 or v>1.00001 then state='NON TROUVE'
    else
      local changed=v<1
      if changed then pcall(function() gs.RestaurantPopularity=1 end); v=read(gs,'RestaurantPopularity') end
      if v==1 then
        state='INTERNE MAX'
        if changed or not popCache.enabled or (popCache.note=='actualisation UI non confirmee' and os.time()-(popCache.at or 0)>=10) then
          popCache.note=signal(gs,'RestaurantPopularity','OnRestaurantPopularityChanged',v)
          popCache.at=os.time()
        end
        popCache.enabled=true
        state=state..' | '..(popCache.note or 'actualisation UI non confirmee')
      else state='ERROR' end
    end
  else popCache.enabled=false end
  return 'Popularite: '..state..' | '..tostring(v)
end

-- UI may subscribe after the first write during loading. Retry briefly and on phase changes.
local moneyCache={}
local function moneyNotification(gs,key,value,enabled,changed)
  local id=clockId(gs)
  if moneyCache.id~=id or moneyCache.key~=key then moneyCache={id=id,key=key} end
  if not enabled then moneyCache.enabled=false; return '' end
  local now=os.time(); local phase=read(gs,'GamePhase')
  if not moneyCache.enabled or phase~=moneyCache.phase then
    moneyCache.enabled=true; moneyCache.phase=phase; moneyCache.start=now; moneyCache.at=nil
  end
  local retry=(not moneyCache.at or now-moneyCache.at>=2) and (now-moneyCache.start<=15 or (moneyCache.note~='notification envoyee' and moneyCache.note~='OnRep appele' and (not moneyCache.at or now-moneyCache.at>=10)))
  if changed or retry then
    moneyCache.note=signal(gs,key,'OnRestaurantMoneyChanged',value)
    moneyCache.at=now
  end
  return ' | UI: '..(moneyCache.note or 'actualisation UI non confirmee')
end
local lastDump=0
local function dump(gs)
  if os.time()-lastDump<10 then return end; lastDump=os.time()
  local lines={'GameState: BP_BakeryGameState_Ingame_C'}
  pcall(function() local c=gs:GetClass(); for i=1,5 do if not valid(c) then break end; c:ForEachProperty(function(p) local n=p:GetFName():ToString(); local v=read(gs,n); lines[#lines+1]=n..(v and (' = '..tostring(v)) or '') end); c=c:GetSuperStruct() end end)
  lines[#lines+1]='--- Fonctions du GameState (lecture seule) ---'
  local fs,why=functions(gs); lines[#lines+1]='Reflection: '..why
  local names={}; for n in pairs(fs) do names[#names+1]=n end; table.sort(names)
  for _,n in ipairs(names) do
    local f=fs[n]; lines[#lines+1]='Function: '..n..(f.ok and '' or ' | erreur: '..tostring(f.why))
    for _,p in ipairs(f.params) do lines[#lines+1]='  '..p.name..' : '..p.kind end
  end
  local f=io.open(dir..'properties.txt','w'); if f then f:write(table.concat(lines,'\n')); f:close() end
end
-- Save-derived class allowlist; save keys are not assumed to be runtime fields.
local stockClasses={
 BP_BurgerBunPacket_C='ItemStackCount', BP_BurgerBunPacketStack_C='ItemStackCount',
 BP_BurgerIngredientPan_C='ItemStackCount', BP_BurgerIngredientPanStack_C='ItemStackCount',
 BP_BurgerPattyPan_C='ItemStackCount', BP_BurgerPattyPanStack_C='ItemStackCount',
 BP_BurgerWrappingPaperStack_C='ItemStackCount', BP_DrinkCupStack_C='ItemStackCount',
 BP_PickleStack_C='ItemStackCount', BP_CrateStack_C='ItemStackCount',
 BP_PattyBox_C='ItemStackCount', BP_DrinkCupBox_C='ItemStackCount',
 BP_WrapperStackBox_C='ItemStackCount', BP_SauceBottle_C='SauceCount'
}
local kitchen={baseline={},at=nil,note='OFF',scanAt=nil,dumpRequest=false}
local function className(o)
 local ok,n=pcall(function() return o:GetClass():GetFName():ToString() end)
 if ok and type(n)=='string' then return n end
end
local function objName(o)
 local ok,n=pcall(function() return o:GetFullName() end)
 if ok and type(n)=='string' then return n end
end
-- Match only a real ice-cream cup supply, never a serving cup or machine.
local function iceCupSupply(o,cn)
 if type(cn)~='string' then return false end
 local n=cn:lower():gsub('[^%w]','')
 if not n:find('box',1,true) and not n:find('stack',1,true) and not n:find('carton',1,true) and not n:find('dispenser',1,true) then return false end
 if n:find('icecream',1,true) and n:find('cup',1,true) then return read(o,'ItemStackCount')~=nil end
 -- Generic stack/box actors may contain the ice-cream cup item class.
 if read(o,'ItemStackCount')==nil then return false end
 local ok,item=pcall(function()
  local cls=o.ItemStackClass
  if valid(cls) then return cls:GetFullName() end
 end)
 if not ok or type(item)~='string' then return false end
 item=item:lower():gsub('[^%w]','')
 return item:find('icecream',1,true)~=nil and item:find('cup',1,true)~=nil
end
local function stockKey(o,cn)
 local key=stockClasses[cn]
 if key then return key end
 if iceCupSupply(o,cn) then return 'ItemStackCount' end
end
local function getActors()
 local ok,list=pcall(function() return FindAllOf('Actor') end)
 if not ok then return nil,tostring(list) end
 if type(list)~='table' then return {},'aucun acteur' end
 return list
end
-- Stock logic: real capacity where the game exposes it, visual replication,
-- and a post-take hook on the actual reflected Blueprint function.
local stockHooks={}
local function stockCapacity(o,key,v,entry)
 if key=='SauceCount' then
  local max=read(o,'MaxSauceCount')
  if max and max>0 and max<=10000 and max%1==0 then return max end
 else
  local out={}
  local ok,result=pcall(function() return o:GetItemMaxStackCount(out) end)
  local max=out.MaxCount or result
  if ok and type(max)=='number' and max>0 and max<=10000 and max%1==0 then return max end
 end
 -- If the getter is unavailable, keep only a previously observed positive amount.
 return entry and entry.target or (v>0 and v or nil)
end
local function stockIdentity(o,key)
 local addr=clockId(o); local name=objName(o)
 if not addr or not name then return end
 local itemType=''
 if key=='ItemStackCount' then
  pcall(function() local cls=o.ItemStackClass; if valid(cls) then itemType=cls:GetFullName() end end)
 end
 return tostring(addr)..'|'..name..'|'..key..'|'..itemType
end
local function refreshStock(o,key)
 if key=='SauceCount' then return true end
 -- This zero-argument replication handler is present on every dumped stack class.
 local ok=pcall(function() o:OnRep_ItemStackCount() end)
 if not ok then ok=pcall(function() o:UpdateItemStack() end) end
 return ok
end
local function maintainStock(o,key,entry,force)
 local v=read(o,key)
 if not v or v<0 or v>10000 or v%1~=0 or read(o,'Role')~=3 then return entry,0,0,0,0 end
 -- Do not populate a never-filled or untyped empty container.
 if v==0 and not entry then return nil,0,0,0,0 end
 if not entry then entry={target=stockCapacity(o,key,v,nil)} end
 if not entry.target then return entry,0,0,0,0 end
 local restored,clamped,failed,visual=0,0,0,0
 if v~=entry.target then
  local ok=pcall(function() o[key]=entry.target end)
  if ok and read(o,key)==entry.target then
   if v<entry.target then restored=1 else clamped=1 end
   if refreshStock(o,key) then visual=1 else failed=1 end
  else failed=1 end
 elseif force and key=='ItemStackCount' then
  if refreshStock(o,key) then visual=1 else failed=1 end
 end
 return entry,restored,clamped,failed,visual
end
local function stockSolo(gs)
 local gm=FindFirstOf('GameModeBase'); local ok,count=pcall(function() return #gs.PlayerArray end)
 return valid(gm) and ok and count==1
end
local function onStockTaken(ctx)
 pcall(function()
  if not command().stock then return end
  local gs=FindFirstOf('BP_BakeryGameState_Ingame_C')
  if not valid(gs) or not stockSolo(gs) or kitchen.world~=clockId(gs) then return end
  local o=ctx:get(); if not valid(o) then return end
  local key=stockKey(o,className(o)); if key~='ItemStackCount' then return end
  local id=stockIdentity(o,key); if not id then return end
  local entry=kitchen.baseline[id]; if not entry then return end
  local _,r,c,f,v=maintainStock(o,key,entry,false)
  kitchen.hookHits=(kitchen.hookHits or 0)+r+c
 end)
 -- No return value: preserve the game's original returned item.
end
local function installTakeHook(o)
 if type(RegisterHook)~='function' then return end
 local cn=className(o); if stockHooks[cn] then return end
 local path
 pcall(function()
  local cl=o:GetClass()
  for i=1,8 do
   if not valid(cl) then break end
   cl:ForEachFunction(function(fn)
    if not path and fn:GetFName():ToString()=='TakeItemFromStack' then
     local full=fn:GetFullName(); local candidate=full:match('(/[^%s]+)$')
     if candidate and candidate:sub(1,8)~='/Script/' then path=candidate end
    end
   end)
   if path then break end
   cl=cl:GetSuperStruct()
  end
 end)
 if not path then return end
 if stockHooks[path] then stockHooks[cn]=true; return end
 local ok,pre,post=pcall(RegisterHook,path,onStockTaken)
 if ok then stockHooks[path]=true; stockHooks[cn]=true end
end
local function stockTick(gs,enabled,solo)
 if not enabled or not solo then kitchen.baseline={}; kitchen.at=nil; kitchen.note=enabled and 'BLOCKED' or 'OFF'; return 'Stocks: '..kitchen.note end
 local id=clockId(gs)
 if not id then return 'Stocks: NON TROUVE | monde non identifie' end
 if kitchen.world~=id then kitchen.baseline={}; kitchen.world=id; kitchen.hookHits=0 end
 local list,err=getActors()
 if not list then return 'Stocks: ERROR | '..err end
 local nextBase={}; local matched,restored,clamped,failed,visual=0,0,0,0,0
 local iceSupplies=0
 for _,o in ipairs(list) do
  if valid(o) then
   local cn=className(o); local key=stockKey(o,cn)
   if key and read(o,'Role')==3 then
    if not stockClasses[cn] then iceSupplies=iceSupplies+1 end
    local identity=stockIdentity(o,key)
    if identity then
     matched=matched+1
     local old=kitchen.baseline[identity]
     local entry,r,c,f,v=maintainStock(o,key,old,not old)
     nextBase[identity]=entry
     restored=restored+r; clamped=clamped+c; failed=failed+f; visual=visual+v
     if key=='ItemStackCount' then installTakeHook(o) end
    end
   end
  end
 end
 kitchen.baseline=nextBase
 return 'Stocks: '..(matched>0 and 'EXPERIMENTAL' or 'NON TROUVE')..' | '..matched..' compteurs suivis; '..restored..' retablis; '..clamped..' surplus corriges; '..visual..' visuels; '..failed..' erreurs; prises directes='..(kitchen.hookHits or 0)..' | pots glace='..iceSupplies
end
-- Food doneness is normalized; community documentation identifies 0.5 as
-- the target for these specific actors. Never pre-cook a raw side or empty basket.
local cookingFields={
 BP_BeefPatty_C={{'MeatTopDoneness','OnRep_MeatTopDoneness'},{'MeatBottomDoneness','OnRep_MeatBottomDoneness'}},
 BP_FryerBasket_C={{'Doneness','OnRep_Doneness',true}}
}
-- Clamp the actual update as it happens, with a lightweight cached fallback.
local cookActors,cookHooks,cookGuard={}, {}, false
local cookWorld=nil
local function cookClamp(o,fast,noburn)
 local found,changed,failed=0,0,0
 if not valid(o) or read(o,'Role')~=3 then return found,changed,failed end
 local cn=className(o); local fields=cookingFields[cn]; if not fields then return found,changed,failed end
 local count=read(o,'ItemStackCount'); if cn=='BP_FryerBasket_C' and (not count or count<=0) then return found,changed,failed end
 for _,spec in ipairs(fields) do
  local key,notify,setter=spec[1],spec[2],spec[3]; local v=read(o,key)
  if v and v>=0 and (cn=='BP_BeefPatty_C' or v<=1) then
   found=found+1
   if (fast and v>0 and v<0.5) or (noburn and v>0.5) then
    local ok=pcall(function() if setter then o:SetDoneness(0.5) else o[key]=0.5 end end)
    local actual=read(o,key)
    if ok and actual and math.abs(actual-0.5)<0.00001 then
     changed=changed+1
     if not pcall(function() o[notify](o) end) then failed=failed+1 end
    else failed=failed+1 end
   end
  end
 end
 return found,changed,failed
end
local function guardedClamp(o,fast,noburn)
 if cookGuard then return 0,0,0 end
 cookGuard=true
 local ok,a,b,c=pcall(cookClamp,o,fast,noburn)
 cookGuard=false
 if not ok then return 0,0,1 end
 return a,b,c
end
local function cookEvent(ctx)
 if cookGuard then return end
 pcall(function()
  local c=command(); if not c.fast and not c.noburn then return end
  local gs=FindFirstOf('BP_BakeryGameState_Ingame_C')
  if not valid(gs) or not stockSolo(gs) or clockId(gs)~=cookWorld then return end
  local o=ctx:get(); guardedClamp(o,c.fast,c.noburn)
 end)
end
local function installCookHooks(o)
 if type(RegisterHook)~='function' then return end
 local cn=className(o); if cookHooks[cn] then return end
 local desired=cn=='BP_FryerBasket_C' and {SetDoneness=true,OnRep_Doneness=true} or {OnRep_MeatTopDoneness=true,OnRep_MeatBottomDoneness=true}
 local registered=0
 pcall(function()
  local cl=o:GetClass()
  for i=1,8 do
   if not valid(cl) then break end
   cl:ForEachFunction(function(fn)
    local n=fn:GetFName():ToString()
    if desired[n] then
     local path=fn:GetFullName():match('(/[^%s]+)$')
     if path and path:sub(1,8)~='/Script/' then
      if not cookHooks[path] then
       local ok=pcall(RegisterHook,path,cookEvent)
       if ok then cookHooks[path]=true end
      end
      if cookHooks[path] then registered=registered+1; desired[n]=nil end
     end
    end
   end)
   cl=cl:GetSuperStruct()
  end
 end)
 if registered>=2 or (cn=='BP_FryerBasket_C' and registered>0) then cookHooks[cn]=registered end
end
local function cookTick(fast,noburn,solo,gs)
 if not fast and not noburn then cookActors={}; cookWorld=nil; return 'Cuisson: OFF' end
 if not solo then cookActors={}; cookWorld=nil; return 'Cuisson: BLOCKED' end
 cookWorld=clockId(gs)
 local list,err=getActors()
 if not list then cookActors={}; return 'Cuisson: recherche indisponible | '..tostring(err) end
 local found,changed,failed,hooks=0,0,0,0; local nextActors={}; local seen={}
 local pattyCount=0; local samples={}
 for _,o in ipairs(list) do
  if valid(o) and read(o,'Role')==3 then
   local cn=className(o)
   if cookingFields[cn] then
    nextActors[#nextActors+1]=o
    if not seen[cn] then installCookHooks(o); seen[cn]=true; hooks=hooks+(cookHooks[cn] or 0) end
    local a,b,c=guardedClamp(o,fast,noburn); found=found+a; changed=changed+b; failed=failed+c
    if cn=='BP_BeefPatty_C' then
     pattyCount=pattyCount+1
     if #samples<12 then samples[#samples+1]=tostring(read(o,'MeatTopDoneness'))..'/'..tostring(read(o,'MeatBottomDoneness')) end
    end
   end
  end
 end
 cookActors=nextActors
 return 'Cuisson: '..(found>0 and 'EXPERIMENTAL' or 'NON TROUVE')..' | '..found..' valeurs; '..changed..' corrigees; '..failed..' erreurs; hooks='..hooks..' | steaks='..pattyCount..' H/B='..table.concat(samples,',')
end
local function cookQuick()
 if #cookActors==0 then return end
 local c=command(); if not c.fast and not c.noburn then return end
 local gs=FindFirstOf('BP_BakeryGameState_Ingame_C')
 if not valid(gs) or clockId(gs)~=cookWorld or not stockSolo(gs) then cookActors={}; return end
 for _,o in ipairs(cookActors) do guardedClamp(o,c.fast,c.noburn) end
end
local function kitchenDump()
 local list,err=getActors(); local lines={'Diagnostic cuisine V1.9 (lecture seule)', 'Les noms et valeurs ci-dessous proviennent des acteurs charges.'}
 if not list then lines[#lines+1]='Erreur: '..err else
  local seen={}; local total=0
  for _,o in ipairs(list) do
   if valid(o) then
    local cn=className(o); local low=cn and cn:lower() or ''
    local relevant=stockKey(o,cn) or (low:sub(1,3)=='bp_' and (low:find('patty',1,true) or low:find('grill',1,true) or low:find('fry',1,true) or low:find('frier',1,true) or low:find('cook',1,true) or low:find('ingredient',1,true) or low:find('burger',1,true) or low:find('food',1,true) or low:find('customer',1,true) or low:find('sauce',1,true) or low:find('fries',1,true) or low:find('drink',1,true) or low:find('bib',1,true) or low:find('ice',1,true)))
    if relevant and not seen[cn] and total<60 then
     seen[cn]=true; total=total+1; lines[#lines+1]='\n=== '..cn..' ==='
     local ok,e=pcall(function()
      local cl=o:GetClass()
      for i=1,5 do
       if not valid(cl) then break end
       local cln=cl:GetFName():ToString()
       if cln=='Actor' or cln=='Object' then break end
       cl:ForEachProperty(function(p)
        local n=p:GetFName():ToString(); local v=read(o,n); local kind='?'
        pcall(function() kind=p:GetClass():GetFName():ToString() end)
        lines[#lines+1]=n..' : '..kind..(v~=nil and ' = '..tostring(v) or '')
       end)
       cl:ForEachFunction(function(fn)
        local n=fn:GetFName():ToString(); local params={}
        pcall(function() fn:ForEachProperty(function(p) local k='?'; pcall(function() k=p:GetClass():GetFName():ToString() end); params[#params+1]=p:GetFName():ToString()..':'..k end) end)
        lines[#lines+1]='Function: '..n..' ('..table.concat(params,', ')..')'
       end)
       cl=cl:GetSuperStruct()
      end
     end)
     if not ok then lines[#lines+1]='Reflection: '..tostring(e) end
    end
   end
  end
  lines[#lines+1]='\nClasses trouvees: '..total
 end
 local f=io.open(dir..'kitchen.txt','w'); if f then f:write(table.concat(lines,'\n')); f:close() end
end
local function kitchenDiagnostic(request)
 -- A single scan per request; the UI sets a unique timestamp on each click.
 if request and request>0 and kitchen.scanAt~=request then kitchen.scanAt=request; kitchenDump() end
end

-- Key callbacks only latch requests. All Unreal work runs in the existing game-thread tick.
local extra={patience=false,drinks=false,world=nil,machines={}}
local requests={patience=0,drinks=0}
local handled={patience=0,drinks=0}
local function extraConsent(c)
 return c.money or c.xp or c.pop or c.freeze or c.stock or c.fast or c.noburn
end
local function liveActor(o)
 if not valid(o) or read(o,'Role')~=3 then return false end
 local name=objName(o)
 return name and not name:find('Default__',1,true) and not name:find('SKEL_',1,true) and not name:find('REINST_',1,true)
end
-- Cold soda temperature only. No hot food or machine temperatures are changed.
local cold={enabled=false,world=nil,request=0,handled=0,bind='indisponible',actors={},corrected=0}
local function coldClamp(o)
 local ok,kind=pcall(function()
  if not liveActor(o) or className(o)~='BP_SingleDrinkCup_C' then return 'invalid' end
  local fill=read(o,'FillingPercentage')
  if not fill or fill<=0.01 or fill>1.01 then return 'empty' end
  local t=read(o,'Temperature')
  if not t or t< -10 or t>100 then return 'invalid' end
  if math.abs(t-5)>0.001 then
   pcall(function() o:SetTemperature(5.0) end)
   local after=read(o,'Temperature')
   if not after or math.abs(after-5)>0.001 then pcall(function() o.Temperature=5.0 end) end
   after=read(o,'Temperature')
   if not after or math.abs(after-5)>0.001 then return 'error' end
   cold.corrected=cold.corrected+1
  end
  return 'ok'
 end)
 return ok and kind or 'error'
end
-- Ice cream uses its own filled flag, native temperature setter and visual replication.
local function iceCreamClamp(o)
 local ok,kind=pcall(function()
  if not liveActor(o) or className(o)~='BP_IcecreamCup_C' then return 'invalid' end
  if o.bFilled~=true then return 'empty' end
  local t=read(o,'Temperature')
  if not t or t< -100 or t>100 then return 'invalid' end
  if math.abs(t+5)>0.001 then
   pcall(function() o:SetTemperature(-5.0) end)
   local after=read(o,'Temperature')
   if not after or math.abs(after+5)>0.001 then
    pcall(function() o.Temperature=-5.0 end)
    pcall(function() o:OnRep_Temperature() end)
   end
   after=read(o,'Temperature')
   if not after or math.abs(after+5)>0.001 then return 'error' end
   cold.corrected=cold.corrected+1
  end
  return 'ok'
 end)
 return ok and kind or 'error'
end
local function coldFoodClamp(o)
 local ok,cn=pcall(className,o)
 if not ok then return 'invalid' end
 if cn=='BP_IcecreamCup_C' then return iceCreamClamp(o) end
 return coldClamp(o)
end
local function coldTick(gs,c,solo)
 local id=clockId(gs)
 if cold.world~=id then cold.world=id; cold.enabled=false; cold.actors={}; cold.corrected=0 end
 local consent=solo and id and extraConsent(c)
 if cold.request~=cold.handled then
  if consent and (cold.request-cold.handled)%2==1 then cold.enabled=not cold.enabled end
  cold.handled=cold.request
 end
 if not consent then cold.enabled=false end
 if not cold.enabled then cold.actors={}; return 'F7 Sodas 5 C: OFF | touche='..cold.handled..' | bind='..cold.bind end
 local ok,list=pcall(FindAllOf,'BP_SingleDrinkCup_C')
 cold.actors={}
 if not ok or type(list)~='table' then list={} end
 local seen,counts={}, {ok=0,empty=0,invalid=0,error=0}
 for _,o in ipairs(list) do
  local good,addr=pcall(clockId,o)
  if good and addr and not seen[addr] then
   seen[addr]=true
   local kind=coldClamp(o)
   counts[kind]=(counts[kind] or 0)+1
   if kind=='ok' or kind=='empty' then cold.actors[#cold.actors+1]=o end
  end
 end
 local iceCounts={ok=0,empty=0,invalid=0,error=0}
 local iceOk,iceList=pcall(FindAllOf,'BP_IcecreamCup_C')
 if iceOk and type(iceList)=='table' then
  for _,o in ipairs(iceList) do
   local good,addr=pcall(clockId,o)
   if good and addr and not seen[addr] then
    seen[addr]=true
    local kind=iceCreamClamp(o)
    iceCounts[kind]=(iceCounts[kind] or 0)+1
    if kind=='ok' or kind=='empty' then cold.actors[#cold.actors+1]=o end
   end
  end
 end
 return 'F7 Sodas 5 C: ON | '..counts.ok..' gobelets; '..counts.empty..' vides; '..counts.invalid..' ignores; '..counts.error..' erreurs | corrections='..cold.corrected..' | touche='..cold.handled..' | bind='..cold.bind..' | Glaces -5 C: '..iceCounts.ok..' pleines; '..iceCounts.empty..' vides; '..iceCounts.invalid..' ignores; '..iceCounts.error..' erreurs'
end
local function coldQuick()
 if not cold.enabled or #cold.actors==0 then return end
 local c=command()
 if not extraConsent(c) then cold.enabled=false; cold.actors={}; return end
 local gs=FindFirstOf('BP_BakeryGameState_Ingame_C')
 if not valid(gs) or clockId(gs)~=cold.world or not stockSolo(gs) then cold.enabled=false; cold.actors={}; return end
 for _,o in ipairs(cold.actors) do coldFoodClamp(o) end
end
if type(RegisterKeyBind)=='function' and Key and Key.F7 then
 local ok,err=pcall(RegisterKeyBind,Key.F7,function() cold.request=cold.request+1 end)
 cold.bind=ok and 'OK' or tostring(err)
end

-- Optional solo-only perfect tray score.
local perfect={enabled=false,world=nil,request=0,handled=0,bind='indisponible',hooks={},hits=0}
local function perfectScore(ctx,tray)
 if not perfect.enabled then return end
 local ok,apply=pcall(function()
  local gs=FindFirstOf('BP_BakeryGameState_Ingame_C')
  if not valid(gs) or clockId(gs)~=perfect.world or not stockSolo(gs) or not extraConsent(command()) then return false end
  return liveActor(ctx:get()) and valid(tray:get())
 end)
 if ok and apply then perfect.hits=perfect.hits+1; return 1.0 end
end
local function installPerfectHook(o)
 if not liveActor(o) or type(RegisterHook)~='function' then return end
 local path
 pcall(function()
  local cl=o:GetClass()
  for i=1,8 do
   if not valid(cl) then break end
   cl:ForEachFunction(function(fn)
    if path or fn:GetFName():ToString()~='ScoreTray' then return end
    local candidate=fn:GetFullName():match('(/[^%s]+)
 local count=0
 local seen={}
 for _,cn in ipairs({'BP_Customer_C','BP_CustomerCompanion_C'}) do
  local ok,list=pcall(FindAllOf,cn)
  if ok and type(list)=='table' then
   for _,o in ipairs(list) do
    pcall(function()
     if not liveActor(o) then return end
     local id=clockId(o)
     if not id or seen[id] then return end
     seen[id]=true
     local v=read(o,'Patience')
     if v and v>0 and v<=1 then
      if v<1 then o.Patience=1.0 end
      if read(o,'Patience')==1 then count=count+1 end
     end
    end)
   end
  end
 end
 return count
end
local function bibFields(o)
 local fullness,used='Fullness','bUsed'
 pcall(function()
  o:GetClass():ForEachProperty(function(p)
   if p:GetFName():ToString()~='BibData' then return end
   local st=p:GetInner():GetStruct()
   st:ForEachProperty(function(f)
    local n=f:GetFName():ToString()
    local t=f:GetClass():GetFName():ToString()
    if (n=='Fullness' or n:match('^Fullness_')) and (t=='DoubleProperty' or t=='FloatProperty') then fullness=n end
    if (n=='bUsed' or n:match('^bUsed_')) and t=='BoolProperty' then used=n end
   end)
   return true
  end)
 end)
 return fullness,used
end
local function refillRack(o)
 local count,changed,n=0,0,0
 local ok,err=pcall(function()
  if not liveActor(o) then return end
  local a=o.BibData
  n=#a
  if n<1 or n>12 then return end
  local fk,uk=bibFields(o)
  for i=1,n do
   local e=a[i]
   if e and e:IsValid() then
    local v=read(e,fk)
    local usedOk,used=pcall(function() return e[uk] end)
    -- Only slots already containing syrup; never create a new drink in an empty slot.
    if v and v>=0 and v<=1 and (v>0 or (usedOk and used==true)) then
     if v<1 then
      e[fk]=1.0
      if read(e,fk)==1 then changed=changed+1 end
     end
     if read(e,fk)==1 then count=count+1 end
    end
   end
  end
  if changed>0 then pcall(function() o:OnRep_BibData() end) end
 end)
 if not ok then return count,changed,n,tostring(err) end
 return count,changed,n
end
local function extrasTick(gs,c,solo)
 local id=clockId(gs)
 if extra.world~=id then extra.world=id; extra.patience=false; extra.drinks=false; extra.machines={} end
 local consent=solo and extraConsent(c)
 for _,key in ipairs({'patience','drinks'}) do
  if requests[key]~=handled[key] then
   if consent and (requests[key]-handled[key])%2==1 then extra[key]=not extra[key] end
   handled[key]=requests[key]
  end
 end
 if not consent then extra.patience=false; extra.drinks=false end
 local pcount,dcount,changes,slots=0,0,0,0
 local note=''
 if extra.patience then pcount=maintainPatience() end
 if extra.drinks then
  local ok,list=pcall(FindAllOf,'BP_BibRack_C')
  if ok and type(list)=='table' then
   for _,o in ipairs(list) do
    local a,b,n,e=refillRack(o)
    dcount=dcount+a; changes=changes+b; slots=slots+n
    if e then note=' | '..e end
   end
  else note=' | rack introuvable' end
 end
 return 'F8 Patience: '..(extra.patience and ('ON ('..pcount..' clients)') or 'OFF')..' | F9 Reserves sirop: '..(extra.drinks and ('ON ('..dcount..' pleines; '..changes..' retablies; '..slots..' slots)') or 'OFF')..' | touches F8='..handled.patience..' F9='..handled.drinks..note
end
if type(RegisterKeyBind)=='function' and Key then
 pcall(RegisterKeyBind,Key.F8,function() requests.patience=requests.patience+1 end)
 pcall(RegisterKeyBind,Key.F9,function() requests.drinks=requests.drinks+1 end)
end

local function tick()
  local gs=FindFirstOf('BP_BakeryGameState_Ingame_C')
  if not valid(gs) then cold.world=nil; cold.enabled=false; cold.actors={}; cold.handled=cold.request; extra.world=nil; extra.patience=false; extra.drinks=false; extra.machines={}; cookActors={}; cookWorld=nil; clock=nil; xpBoost=nil; popCache={}; moneyCache={}; cache={}; kitchen.baseline={}; kitchen.at=nil; kitchen.world=nil; put('WAIT | Chargez votre restaurant en solo.'); return end
  local c=command(); local any=c.money or c.xp or c.pop or c.freeze or c.stock or c.fast or c.noburn
  local solo=false
  if any or clock or xpBoost or extra.patience or extra.drinks or next(extra.machines) then local gm=FindFirstOf('GameModeBase'); local ok,count=pcall(function() return #gs.PlayerArray end); solo=valid(gm) and ok and count==1 end
  local lines={any and (solo and 'Partie solo detectee' or 'BLOCKED | Partie solo non confirmee') or 'READY | Lecture seule'}
  for _,s in ipairs(specs) do
    local key,value=locate(gs,s.names,s.lo,s.hi,s.integer)
    local state='OFF'; local changed=false
    if not key then moneyCache={}; lines[#lines+1]=s.label..': NON TROUVE (voir diagnostic)'
    else
      if c[s.flag] then
        if not solo then state='BLOCKED'
        else
          local target=s.target and c[s.target] or 1
          if value<target then
            local ok=pcall(function() gs[key]=target end); local after=read(gs,key)
            if not ok or not after or math.abs(after-target)>0.02 then state='ERROR' else state='ACTIVE' end
            if after then changed=after~=value; value=after end
          else state='ACTIVE' end
        end
      end
      local note=moneyNotification(gs,key,value,state=='ACTIVE' and solo,changed)
      lines[#lines+1]=s.label..': '..state..' | '..key..' = '..string.format(s.fmt,value)..note
    end
  end
  lines[#lines+1]=boostXP(gs,c,solo)
  lines[#lines+1]=popularity(gs,c,solo)
  lines[#lines+1]=freezeClock(gs,c.freeze,solo)
  lines[#lines+1]='Niveau: '..tostring(read(gs,'RestaurantLevel'))..' | Multiplicateur XP: '..tostring(read(gs,'ExpMultiplier'))
  lines[#lines+1]=stockTick(gs,c.stock,solo)
  lines[#lines+1]=cookTick(c.fast,c.noburn,solo,gs)
  lines[#lines+1]=extrasTick(gs,c,solo)
  local tempOk,tempStatus=pcall(coldTick,gs,c,solo)
  lines[#lines+1]=tempOk and tempStatus or ('F7 Sodas: ERROR | '..tostring(tempStatus))
  put(table.concat(lines,'\n')); dump(gs); kitchenDiagnostic(c.diag)
end
put('START | Module Lua charge; attente du moteur.')
-- One persistent game-thread timer, with a single-queue fallback for older UE4SS.
local cycles=13
local function dispatch()
 cycles=cycles+1
 if cycles>=14 then
  cycles=0
  local ok,e=pcall(tick)
  if not ok then put('ERROR | '..tostring(e)) end
 end
 if #cookActors>0 then pcall(cookQuick) end
 if cycles%2==0 and cold.enabled then pcall(coldQuick) end
end
local installed=false
if type(LoopInGameThreadWithDelay)=='function' then
 local ok,handle=pcall(LoopInGameThreadWithDelay,50,dispatch)
 installed=ok and handle~=nil and handle~=false and handle~=0
end
if not installed then
 local pending=false
 LoopAsync(50,function()
  if not pending then
   pending=true
   ExecuteInGameThread(function() pcall(dispatch); pending=false end)
  end
  return false
 end)
end
)
    if candidate and candidate:sub(1,8)~='/Script/' then path=candidate end
   end)
   if path then break end
   cl=cl:GetSuperStruct()
  end
 end)
 if not path or perfect.hooks[path] then return end
 local ok,pre,post=pcall(RegisterHook,path,perfectScore)
 if ok and type(pre)=='number' and type(post)=='number' then perfect.hooks[path]=true end
end
local function perfectTick(gs,c,solo)
 local id=clockId(gs)
 if perfect.world~=id then perfect.world=id; perfect.enabled=false; perfect.hits=0 end
 local consent=solo and id and extraConsent(c)
 if perfect.request~=perfect.handled then
  if consent and (perfect.request-perfect.handled)%2==1 then perfect.enabled=not perfect.enabled end
  perfect.handled=perfect.request
 end
 if not consent then perfect.enabled=false end
 if perfect.enabled then
  for _,cn in ipairs({'BP_Customer_C','BP_CustomerCompanion_C'}) do
   local ok,list=pcall(FindAllOf,cn)
   if ok and type(list)=='table' then
    for _,o in ipairs(list) do
     if liveActor(o) then installPerfectHook(o); break end
    end
   end
  end
 end
 local n=0; for _ in pairs(perfect.hooks) do n=n+1 end
 local state=perfect.enabled and (n>0 and 'ON' or 'ATTENTE CLIENT') or 'OFF'
 return 'F6 Commandes parfaites: '..state..' | hooks='..n..' | notes forcees='..perfect.hits..' | touche='..perfect.handled..' | bind='..perfect.bind
end
if type(RegisterKeyBind)=='function' and Key and Key.F6 then
 local ok,err=pcall(RegisterKeyBind,Key.F6,function() perfect.request=perfect.request+1 end)
 perfect.bind=ok and 'OK' or tostring(err)
end

local function maintainPatience()
 local count=0
 local seen={}
 for _,cn in ipairs({'BP_Customer_C','BP_CustomerCompanion_C'}) do
  local ok,list=pcall(FindAllOf,cn)
  if ok and type(list)=='table' then
   for _,o in ipairs(list) do
    pcall(function()
     if not liveActor(o) then return end
     local id=clockId(o)
     if not id or seen[id] then return end
     seen[id]=true
     local v=read(o,'Patience')
     if v and v>0 and v<=1 then
      if v<1 then o.Patience=1.0 end
      if read(o,'Patience')==1 then count=count+1 end
     end
    end)
   end
  end
 end
 return count
end
local function bibFields(o)
 local fullness,used='Fullness','bUsed'
 pcall(function()
  o:GetClass():ForEachProperty(function(p)
   if p:GetFName():ToString()~='BibData' then return end
   local st=p:GetInner():GetStruct()
   st:ForEachProperty(function(f)
    local n=f:GetFName():ToString()
    local t=f:GetClass():GetFName():ToString()
    if (n=='Fullness' or n:match('^Fullness_')) and (t=='DoubleProperty' or t=='FloatProperty') then fullness=n end
    if (n=='bUsed' or n:match('^bUsed_')) and t=='BoolProperty' then used=n end
   end)
   return true
  end)
 end)
 return fullness,used
end
local function refillRack(o)
 local count,changed,n=0,0,0
 local ok,err=pcall(function()
  if not liveActor(o) then return end
  local a=o.BibData
  n=#a
  if n<1 or n>12 then return end
  local fk,uk=bibFields(o)
  for i=1,n do
   local e=a[i]
   if e and e:IsValid() then
    local v=read(e,fk)
    local usedOk,used=pcall(function() return e[uk] end)
    -- Only slots already containing syrup; never create a new drink in an empty slot.
    if v and v>=0 and v<=1 and (v>0 or (usedOk and used==true)) then
     if v<1 then
      e[fk]=1.0
      if read(e,fk)==1 then changed=changed+1 end
     end
     if read(e,fk)==1 then count=count+1 end
    end
   end
  end
  if changed>0 then pcall(function() o:OnRep_BibData() end) end
 end)
 if not ok then return count,changed,n,tostring(err) end
 return count,changed,n
end
local function extrasTick(gs,c,solo)
 local id=clockId(gs)
 if extra.world~=id then extra.world=id; extra.patience=false; extra.drinks=false; extra.machines={} end
 local consent=solo and extraConsent(c)
 for _,key in ipairs({'patience','drinks'}) do
  if requests[key]~=handled[key] then
   if consent and (requests[key]-handled[key])%2==1 then extra[key]=not extra[key] end
   handled[key]=requests[key]
  end
 end
 if not consent then extra.patience=false; extra.drinks=false end
 local pcount,dcount,changes,slots=0,0,0,0
 local note=''
 if extra.patience then pcount=maintainPatience() end
 if extra.drinks then
  local ok,list=pcall(FindAllOf,'BP_BibRack_C')
  if ok and type(list)=='table' then
   for _,o in ipairs(list) do
    local a,b,n,e=refillRack(o)
    dcount=dcount+a; changes=changes+b; slots=slots+n
    if e then note=' | '..e end
   end
  else note=' | rack introuvable' end
 end
 return 'F8 Patience: '..(extra.patience and ('ON ('..pcount..' clients)') or 'OFF')..' | F9 Reserves sirop: '..(extra.drinks and ('ON ('..dcount..' pleines; '..changes..' retablies; '..slots..' slots)') or 'OFF')..' | touches F8='..handled.patience..' F9='..handled.drinks..note
end
if type(RegisterKeyBind)=='function' and Key then
 pcall(RegisterKeyBind,Key.F8,function() requests.patience=requests.patience+1 end)
 pcall(RegisterKeyBind,Key.F9,function() requests.drinks=requests.drinks+1 end)
end

local function tick()
  local gs=FindFirstOf('BP_BakeryGameState_Ingame_C')
  if not valid(gs) then perfect.world=nil; perfect.enabled=false; perfect.handled=perfect.request; cold.world=nil; cold.enabled=false; cold.actors={}; cold.handled=cold.request; extra.world=nil; extra.patience=false; extra.drinks=false; extra.machines={}; cookActors={}; cookWorld=nil; clock=nil; xpBoost=nil; popCache={}; moneyCache={}; cache={}; kitchen.baseline={}; kitchen.at=nil; kitchen.world=nil; put('WAIT | Chargez votre restaurant en solo.'); return end
  local c=command(); local any=c.money or c.xp or c.pop or c.freeze or c.stock or c.fast or c.noburn
  local solo=false
  if any or clock or xpBoost or extra.patience or extra.drinks or next(extra.machines) then local gm=FindFirstOf('GameModeBase'); local ok,count=pcall(function() return #gs.PlayerArray end); solo=valid(gm) and ok and count==1 end
  local lines={any and (solo and 'Partie solo detectee' or 'BLOCKED | Partie solo non confirmee') or 'READY | Lecture seule'}
  for _,s in ipairs(specs) do
    local key,value=locate(gs,s.names,s.lo,s.hi,s.integer)
    local state='OFF'; local changed=false
    if not key then moneyCache={}; lines[#lines+1]=s.label..': NON TROUVE (voir diagnostic)'
    else
      if c[s.flag] then
        if not solo then state='BLOCKED'
        else
          local target=s.target and c[s.target] or 1
          if value<target then
            local ok=pcall(function() gs[key]=target end); local after=read(gs,key)
            if not ok or not after or math.abs(after-target)>0.02 then state='ERROR' else state='ACTIVE' end
            if after then changed=after~=value; value=after end
          else state='ACTIVE' end
        end
      end
      local note=moneyNotification(gs,key,value,state=='ACTIVE' and solo,changed)
      lines[#lines+1]=s.label..': '..state..' | '..key..' = '..string.format(s.fmt,value)..note
    end
  end
  lines[#lines+1]=boostXP(gs,c,solo)
  lines[#lines+1]=popularity(gs,c,solo)
  lines[#lines+1]=freezeClock(gs,c.freeze,solo)
  lines[#lines+1]='Niveau: '..tostring(read(gs,'RestaurantLevel'))..' | Multiplicateur XP: '..tostring(read(gs,'ExpMultiplier'))
  lines[#lines+1]=stockTick(gs,c.stock,solo)
  lines[#lines+1]=cookTick(c.fast,c.noburn,solo,gs)
  lines[#lines+1]=extrasTick(gs,c,solo)
  local tempOk,tempStatus=pcall(coldTick,gs,c,solo)
  lines[#lines+1]=tempOk and tempStatus or ('F7 Sodas: ERROR | '..tostring(tempStatus))
  local scoreOk,scoreStatus=pcall(perfectTick,gs,c,solo)
  lines[#lines+1]=scoreOk and scoreStatus or ('F6 Commandes: ERROR | '..tostring(scoreStatus))
  put(table.concat(lines,'\n')); dump(gs); kitchenDiagnostic(c.diag)
end
put('START | Module Lua charge; attente du moteur.')
-- One persistent game-thread timer, with a single-queue fallback for older UE4SS.
local cycles=13
local function dispatch()
 cycles=cycles+1
 if cycles>=14 then
  cycles=0
  local ok,e=pcall(tick)
  if not ok then put('ERROR | '..tostring(e)) end
 end
 if #cookActors>0 then pcall(cookQuick) end
 if cycles%2==0 and cold.enabled then pcall(coldQuick) end
end
local installed=false
if type(LoopInGameThreadWithDelay)=='function' then
 local ok,handle=pcall(LoopInGameThreadWithDelay,50,dispatch)
 installed=ok and handle~=nil and handle~=false and handle~=0
end
if not installed then
 local pending=false
 LoopAsync(50,function()
  if not pending then
   pending=true
   ExecuteInGameThread(function() pcall(dispatch); pending=false end)
  end
  return false
 end)
end
