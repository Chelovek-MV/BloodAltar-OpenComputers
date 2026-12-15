local c,ev,fs,sh=require("component"),require("event"),require("filesystem"),require("shell")
local gpu,u,clock=c.gpu,require("unicode"),require("computer").uptime
local dir="/BloodAltar"
local function path(n) return fs.concat(dir,n) end
local function read(n)
  local f=assert(io.open(path(n),"r"))
  local s=f:read("*a") or ""
  f:close()
  return s
end
local function recover(n)
  if not fs.exists(path(n)) and fs.exists(path(n..".bak")) then
    assert(fs.rename(path(n..".bak"),path(n)))
  end
end
local function save(n,s)
  local p=path(n)
  local f=assert(io.open(p..".tmp","w"))
  assert(f:write(s))
  f:close()
  assert(read(n..".tmp")==s,"Ошибка записи "..n)
  if fs.exists(p..".bak") then assert(fs.remove(p..".bak")) end
  if fs.exists(p) then assert(fs.rename(p,p..".bak")) end
  assert(fs.rename(p..".tmp",p))
end
recover("recipes.cfg")
recover("state.cfg")
local cfg={}
for k,v in read("settings.cfg"):gmatch("(%w+)%s*=%s*([%w.]+)") do cfg[k]=v end
local timeout,poll=tonumber(cfg.timeout),tonumber(cfg.poll)
local batch=tonumber(cfg.batch or "64")
assert(batch and batch>=1 and batch<=64 and batch==math.floor(batch),"batch 1..64")
assert(timeout>0 and poll>=0.05)
local function canonical(id)
  if not id then return nil end
  local base,meta=id:match("^([^:]+:[^:]+):(%d+)$")
  if not base and id:match("^[^:]+:[^:]+$") then base,meta=id,"0" end
  if not base then return nil end
  if base=="dreamcraft:item.ArcaneSlate" then base="dreamcraft:ArcaneSlate" end
  return base..":"..string.format("%.0f",tonumber(meta))
end
local function parse(s)
  local r,count,num={},0,0
  s=s:gsub("^\239\187\191",""):gsub("\r\n","\n")
  for line in (s.."\n"):gmatch("([^\n]*)\n") do
    num=num+1
    if not line:match("^%s*#") and line:match("%S") then
      local a,b,n=line:match("^%s*([^;%s]+)%s*;%s*([^;%s]+)%s*;%s*(%d+)%s*$")
      if not a then
        a,n=line:match("^%s*([^;%s]+)%s*;%s*(%d+)%s*$")
        b="*"
      end
      a=canonical(a)
      b=b=="*" and "*" or canonical(b)
      assert(a and b and a~=b and #n<=10 and tonumber(n)>0,"Ошибка recipes.cfg, строка "..num)
      local prev=r[a]
      if prev then
        assert(prev.out==b and prev.lp==tonumber(n),"Конфликт recipes.cfg, строка "..num.." "..a)
      else
        r[a]={out=b,lp=tonumber(n)}
        count=count+1
      end
    end
  end
  return r,count
end
local source=read("recipes.cfg")
local recipes,count=parse(source)
local tr
for addr in c.list("transposer",true) do
  assert(not tr,"Подключите один транспозер")
  tr=c.proxy(addr)
end
assert(tr,"Нет транспозера")
local used={}
local function side(key,pattern)
  local s
  for i=0,5 do
    if not used[i] and (cfg[key]=="auto" or require("sides")[cfg[key]]==i) then
      local name=tr.getInventoryName(i)
      if name and (cfg[key]~="auto" or name:lower():find(pattern,1,true)) then
        assert(not s,"Укажите сторону "..key)
        s=i
      end
    end
  end
  assert(s,"Проверьте сторону "..key.." в settings.cfg")
  used[s]=true
  return s
end
local O=side("orb","barrel")
local A=side("altar","bloodaltar")
local I=side("input","barrel")
local B=side("output","interface")
local size=tr.getInventorySize
assert(size(O)>=1)
local orbs={
  ["AWWayofTime:weakBloodOrb"]=true,
  ["AWWayofTime:apprenticeBloodOrb"]=true,
  ["AWWayofTime:magicianBloodOrb"]=true,
  ["AWWayofTime:masterBloodOrb"]=true,
  ["AWWayofTime:archmageBloodOrb"]=true,
  ["AWWayofTime:transcendentBloodOrb"]=true,
  ["ForbiddenMagic:EldrichOrb"]=true,
  ["Avaritia:Orb_Armok"]=true,
}
local function identify(x)
  if x and x.name then return assert(canonical(x.name..":"..string.format("%d",x.damage or 0)),x.name),x end
end
local function get(s,i)
  return identify(tr.getStackInSlot(s,i or 1))
end
local bulk=tr.getAllStacks~=nil
local function snapshot(slots)
  if bulk then
    local ok,data=pcall(function() return tr.getAllStacks(I).getAll() end)
    if ok and type(data)=="table" and data[0]==nil and #data==slots then
      return data
    end
    bulk=false
  end
end
local function move(a,b,i,j)
  if j then return tr.transferItem(a,b,1,i or 1,j)==1 end
  return tr.transferItem(a,b,1,i or 1)==1
end
local job,status,msg,last=nil,"Запуск","",""
local function state(a,b,n)
  n=n or 1
  save("state.cfg",a and (a..";"..b..";"..n.."\n") or "idle\n")
  job=a and {id=a,out=b,n=n,start=clock()} or nil
end
if fs.exists(path("state.cfg")) then
  local s=read("state.cfg")
  if s~="idle\n" then
    local a,b,n=s:match("^([^;]+);([^;\n]+);(%d+)\n$")
    if not a then a,b=s:match("^([^;]+);([^;\n]+)\n$") end
    n=tonumber(n) or 1
    a=canonical(a)
    b=b=="*" and "*" or canonical(b)
    assert(a and b,"Поврежден state.cfg")
    job={id=a,out=b,n=n,start=clock()}
  end
end
local function log(s)
  last=s
  local f=assert(io.open(path("errors.log"),"a"))
  assert(f:write(math.floor(clock()).." "..s.."\n"))
  f:close()
end
local lp,cap,nextScan,cursor=0,0,0,1
local pending,ignored=nil,{}
local function reload(force)
  local s=read("recipes.cfg")
  if force or s~=source then
    recipes,count=parse(s)
    source=s
    if pending and recipes[pending.key] then pending=nil end
    msg="Рецепты обновлены"
    nextScan=0
  end
end
local function confirm()
  local p=pending
  assert(p and (tonumber(p.lp) or 0)>0,"Введите целое число LP больше нуля")
  local old=read("recipes.cfg")
  assert(old==source,"Файл изменился. Нажмите R и проверьте рецепт")
  assert(get(I,p.slot)==p.key,"Предмет перемещен. Проверьте бочку")
  local s=old..(old:sub(-1)=="\n" and "" or "\n")..p.key:gsub(":0$","")..";"..p.lp.."\n"
  local r,n=parse(s)
  assert(n==count+1 and r[p.key],"Не удалось добавить рецепт")
  save("recipes.cfg",s)
  recipes,count,source=r,n,s
  pending=nil
  nextScan=0
  msg="Записано "..p.key.."    "..p.lp.." LP"
end
local labels,previous={},""
local function display(key)
  local short=key:gsub(":0$","")
  return labels[key] and (labels[key].." ("..short..")") or short
end
local limits={}
local function quantity(r,x,available)
  if r.out=="*" or orbs[r.out:match("^(.*):%d+$")] then return 1 end
  return math.min(batch,x.size or 1,x.maxSize or 1,limits[r.out] or 64,math.floor(available/r.lp))
end
local function crafting()
  if job.out=="*" then return "Определяю результат для "..display(job.id) end
  return "Крафт x"..job.n.."    "..display(job.out)
end
local function learn(key,out)
  local old=read("recipes.cfg")
  assert(old==source,"Файл изменился, результат не записан")
  assert(recipes[key] and recipes[key].out=="*","Рецепт уже изменен")
  local short=out:gsub(":0$","")
  local bom=old:match("^\239\187\191") or ""
  local body=old:sub(#bom+1):gsub("[^\r\n]+",function(line)
    local prefix,a,tail=line:match("^(%s*)([^;%s]+)%s*;%s*(.-)%s*$")
    if not a or a:sub(1,1)=="#" or canonical(a)~=key then return line end
    local cost=tail:match("^%*%s*;%s*(%d+)$") or tail:match("^(%d+)$")
    assert(cost,"Не удалось прочитать стоимость")
    return prefix..a..";"..short..";"..cost
  end)
  local updated=bom..body
  local r,n=parse(updated)
  assert(n==count and r[key] and r[key].out==out,"Ошибка проверки результата")
  save("recipes.cfg",updated)
  recipes,count,source=r,n,updated
  msg="Записан результат "..display(out)
end
local function step()
  local id,x=get(A)
  if job then
    if not id then
      assert(size(A),"Нет алтаря")
      log("Пустой алтарь "..job.id)
      state()
    elseif id~=job.id or clock()-job.start>=timeout*job.n then
      if orbs[x.name] and id~=job.out and job.out~="*" then return "Проверьте сферу в алтаре" end
      if id~=job.id then
        job.observed=job.observed or id
        if id~=job.observed then job.changed=true end
      end
      local remaining=x.size or 1
      local moved=tr.transferItem(A,B,remaining,1) or 0
      if moved<remaining then
        return "Выгрузка    Осталось "..(remaining-moved).." шт."
      end
      if id==job.id then log("Тайм-аут "..id)
      elseif job.out~="*" and job.out~=id then log("Получен "..id.." вместо "..job.out)
      else
        limits[id]=x.maxSize or 1
        labels[id]=x.label
        previous="x"..job.n.."    "..display(id)
        if job.out=="*" then
          if job.changed then
            log("Результат изменился при выгрузке, запись пропущена")
          else
            local ok,err=pcall(learn,job.id,id)
            if not ok then log(tostring(err):gsub("^.-:%d+: ","")) end
          end
        end
      end
      state()
    else return crafting() end
    nextScan=0
    return "Проверка очереди"
  end
  if id and not orbs[x.name] then return "Неизвестный предмет в алтаре "..id end
  local slots=assert(size(I))
  local stacks=snapshot(slots)
  local waiting,chosen,first
  local seen={}
  for offset=0,slots-1 do
    local i=(cursor+offset-1)%slots+1
    local key,stack
    if stacks then key,stack=identify(stacks[i]) else key,stack=get(I,i) end
    local r=recipes[key]
    if r then
      waiting=waiting or r.lp
      if not chosen and lp>=r.lp then chosen={slot=i,key=key,out=r.out} end
    elseif key then
      seen[key]=seen[key] or i
      if not ignored[key] and not first then
        first={key=key,slot=i,label=stack.label or stack.name,lp=""}
      end
    end
  end
  for k in pairs(ignored) do if not seen[k] then ignored[k]=nil end end
  if pending and seen[pending.key] then
    pending.slot=seen[pending.key]
  else
    pending=first
  end
  if chosen then
    if id then
      if get(O) or not move(A,O,1,1) then return "Освободите слот 1 бочки сферы" end
      nextScan=0
      return "Сфера убрана"
    end
    local key,stack=get(I,chosen.slot)
    if key~=chosen.key or get(A) then return "Проверка очереди" end
    local tank=tr.getFluidInTank(A,1)
    local r=recipes[key]
    if not tank or (tank.amount or 0)<r.lp then return "Ожидание крови" end
    local n=quantity(r,stack,tank.amount)
    if n<1 then return "Проверка очереди" end
    state(key,chosen.out,n)
    local moved=tr.transferItem(I,A,n,chosen.slot,1) or 0
    if moved==0 then
      state()
      return "Не удалось загрузить алтарь"
    end
    if moved~=n then state(key,chosen.out,moved) end
    cursor=chosen.slot%slots+1
    return crafting()
  end
  if waiting then
    if id and not get(O) then move(A,O,1,1) end
    return "Ожидание крови для рецепта "..waiting.." LP"
  end
  local _,orb=get(O)
  if not id and orb and orbs[orb.name] then
    if not move(O,A,1,1) then return "Не удалось вернуть сферу" end
  end
  return pending and "Новый предмет во входной бочке" or next(ignored) and "В бочке только пропущенные предметы" or "Входная бочка пуста"
end
local done=false
local cache={}
local function row(y,s)
  s=u.sub(s,1,78)
  if cache[y]~=s then
    gpu.set(2,y,s..string.rep(" ",78-u.len(s)))
    cache[y]=s
  end
end
local function draw()
  row(2,"BLOOD MAGIC    /    Алтарь крови                         Рецептов "..count)
  row(3,string.rep("-",78))
  row(5,"Запас LP    "..lp.." / "..cap)
  row(6,status)
  row(7,previous~="" and ("Последний результат    "..previous) or "")
  row(8,"Последняя ошибка    "..(last=="" and "нет" or last))
  row(10,string.rep("-",78))
  row(12,pending and ("Новый рецепт    Слот "..pending.slot.."    "..pending.label) or "Файл рецептов    /BloodAltar/recipes.cfg")
  row(13,pending and pending.key or "")
  row(14,pending and ("LP за один предмет    "..pending.lp.."_") or ("Сторона входа    "..I.."    /    Сторона выхода    "..B))
  row(16,pending and "[Enter] Записать      [C] Отменить      [Backspace] Стереть" or "")
  row(18,"[R] Обновить рецепты      [Q] Выход")
  row(20,next(ignored) and "[U] Снова показать пропущенные предметы" or "")
  row(22,msg)
end
local function attempt(fn,arg)
  local ok,err=pcall(fn,arg)
  if not ok then msg=tostring(err):gsub("^.-:%d+: ","") end
end
local typingUntil=0
local function handle(e,x,y)
  if e=="touch" then
    if y==16 and pending then
      if x>=2 and x<=17 then y=28 elseif x>=24 and x<=35 then y=46
      elseif x>=42 and x<=60 then y=14 else return end
    elseif y==18 and x<=21 then y=19
    elseif y==18 and x>=28 and x<=36 then y=16
    elseif y==20 and x<=39 then y=22
    else return end
    x=0
  end
  if y==16 then done=true
  elseif y==19 then attempt(reload,true)
  elseif y==22 then ignored={} nextScan=0 msg=""
  elseif pending then
    if y==46 then
      ignored[pending.key]=true
      pending=nil
      nextScan=0
      msg="Запись отменена. Предмет оставлен в бочке"
    elseif y==28 or y==156 then attempt(confirm)
    elseif y==14 then typingUntil=clock()+2 pending.lp=pending.lp:sub(1,-2) msg=""
    elseif x>=48 and x<=57 and #pending.lp<10 then
      typingUntil=clock()+2
      pending.lp=pending.lp..string.char(x)
      msg=""
    end
  end
end
local w,h=gpu.getResolution()
local bg,fg=gpu.getBackground(),gpu.getForeground()
local function run()
  gpu.setResolution(80,25)
  local width,height=gpu.getResolution()
  assert(width==80 and height==25,"Требуется экран 80x25")
  gpu.setBackground(0)
  gpu.setForeground(0xffffff)
  gpu.fill(1,1,80,25," ")
  local tick,refresh,checkFile=0,0,clock()+5
  while not done do
    local t=clock()
    local typing=pending and t<typingUntil
    if not job and not typing and t>=checkFile then
      checkFile=t+5
      attempt(reload,false)
    end
    if not typing and t>=refresh then
      local tank=tr.getFluidInTank(A,1)
      assert(tank,"Проверьте алтарь")
      lp,cap=math.floor(tank.amount or 0),math.floor(tank.capacity or 0)
      refresh=t+1
    end
    if t>=tick and (job or (not typing and t>=nextScan)) then
      nextScan=-1
      status=step()
      tick=t+poll
      if nextScan==-1 then nextScan=clock()+1 end
      if not job then refresh=0 end
    end
    draw()
    local deadline=job and tick or math.max(nextScan,tick,typing and typingUntil or 0)
    local wait=math.max(0.01,math.min(0.15,deadline-clock()+0.001))
    for k=1,24 do
      local e,_,x,y=ev.pull(wait)
      if not e then break end
      if e=="touch" or e=="key_down" then
        local editing=pending
        handle(e,x,y)
        if done or pending~=editing then break end
      end
      wait=0
    end
  end
end
local ok,err=pcall(run)
gpu.setBackground(bg)
gpu.setForeground(fg)
gpu.setResolution(w,h)
require("term").clear()
if not ok then error(err,0) end
