-- Run from the BloodAltar directory. All component and file writes are simulated.
local files={["recipes.cfg"]="dreamcraft:item.ArcaneSlate:0;test:done;5\n",["settings.cfg"]="altar=auto input=auto orb=up output=auto timeout=180 poll=0.1"}
local function item(n) return {name="test:"..n,damage=0,label=n} end
local orb={name="AWWayofTime:weakBloodOrb",damage=0}
local inv={[1]={[26]=item("raw"),[27]=item("done")},[2]={[1]=orb},[3]={{name="dreamcraft:ArcaneSlate",damage=0}},[4]={}}
local scans=0
local tr={}
function tr.getAllStacks(i)
  scans=scans+1
  local a={}
  for j=1,27 do a[j]=inv[i][j] or {} end
  return {getAll=function() return a end}
end
function tr.getInventoryName(i)
  return ({"etfuturum:barrel","tile.bloodAltar","etfuturum:barrel","tile.BlockInterface"})[i]
end
function tr.getInventorySize(i) return 27 end
function tr.getStackInSlot(i,j) return inv[i][j] end
function tr.getFluidInTank() return {amount=5000,capacity=10000} end
function tr.transferItem(a,b,n,i,j)
  j=j or 1
  assert(i==1 and j==1 and inv[a][i] and not inv[b][j])
  inv[b][j],inv[a][i]=inv[a][i],nil
  return 1
end
local function noop() end
local shown=""
local gpu=setmetatable({set=function(_,y,v) if y==6 then shown=v end end,getResolution=function() return 80,25 end},{__index=function() return noop end})
local fs={path=noop,concat=function(_,n) return n end,exists=function(n) return files[n]~=nil end,
  rename=function(a,b) files[b],files[a]=files[a],nil return true end,
  remove=function(n) files[n]=nil return true end}
local t=0
local before
local savedScans
local queue={}
local function pull(wait)
  if wait==0 then
    if #queue>0 then return "key_down","",table.remove(queue,1),11 end
    return
  end
  t=t+1
  if t==1 then
    assert(inv[1][1]==orb)
    files["recipes.cfg"]="dreamcraft:ArcaneSlate;test:done:0;5\ndreamcraft:ArcaneSlate:0;test:done;5\n"
    return "key_down","",114,19
  elseif t==2 then
    assert(inv[2][1].name=="dreamcraft:ArcaneSlate")
    inv[2][1]=item("done")
  elseif t==4 then
    assert(inv[4][1].name=="test:done" and inv[2][1]==orb)
    assert(inv[1][26].name=="test:raw" and inv[1][27].name=="test:done")
    inv[3][1]={name="dreamcraft:item.ArcaneSlate",damage=0}
  elseif t==6 then
    assert(inv[2][1].name=="dreamcraft:item.ArcaneSlate")
    before=files["recipes.cfg"]
    inv[4][1]=nil
    inv[2][1]=item("done")
    inv[3][1]=item("new")
  elseif t==8 then
    return "key_down","",55,8
  elseif t==9 then
    return "key_down","",99,46
  elseif t==10 then
    assert(files["recipes.cfg"]==before and inv[3][1].name=="test:new")
    return "key_down","",117,22
  elseif t==11 then
    return "key_down","",13,28
  elseif t==12 then
    savedScans=scans
    queue={48,48}
    assert(files["recipes.cfg"]==before)
    return "key_down","",56,9
  elseif t==13 then
    assert(scans==savedScans and scans>0)
    return "key_down","",13,28
  elseif t==15 then
    assert(files["recipes.cfg"]==before.."test:new;800\n")
    assert(files["recipes.cfg.bak"]==before)
    assert(inv[2][1].name=="test:new")
    inv[4][1]=nil
    inv[2][1]=item("result")
    inv[2][1].damage=3
    inv[3][1]=item("new")
  elseif t==16 then
    assert(files["recipes.cfg"]==before.."test:new;test:result:3;800\n")
    assert(files["recipes.cfg.bak"]==before.."test:new;800\n")
    inv[4][1]=nil
  elseif t==17 then
    assert(shown:find("test:result:3",1,true))
    inv[2][1]=item("other")
  elseif t==18 then
    assert(files["recipes.cfg"]==before.."test:new;test:result:3;800\n")
    files["recipes.cfg"]="# keep\ntest:star:0;*;5\n"
    inv[4][1]=nil
    inv[3][1]=item("star")
    return "key_down","",114,19
  elseif t==19 then
    inv[2][1]=item("done")
  elseif t==20 then
    assert(files["recipes.cfg"]=="# keep\ntest:star:0;test:done;5\n")
    return "key_down","",113,16
  end
  assert(t<21)
end
local mods={component={gpu=gpu,list=function() return ipairs({"mock"}) end,proxy=function() return tr end},
  filesystem=fs,event={pull=pull},shell={getRunningProgram=function() return "altar.lua" end},
  process={info=function() return {} end},computer={uptime=function() return t end},
  unicode=require("unicode"),sides={up=1},term={clear=noop}}
local env=setmetatable({require=function(n) return assert(mods[n],n) end,io={open=function(n,mode)
  return {read=function() return files[n] end,write=function(_,s) files[n]=s return true end,close=noop}
end}},{__index=_G})
assert(loadfile("altar.lua","t",env))()
assert(t==20)
t=0
files["recipes.cfg"]="test:raw;test:done;2000\n"
files["state.cfg"]="idle\n"
inv[2],inv[3],inv[4]={},{{name="test:raw",size=64,maxSize=64}},{}
local total=0
function tr.transferItem(a,b,n,i,j)
  if a==3 then
    assert(b==2 and n==2)
    inv[3][1].size=64-n
    inv[2][1]={name="test:raw",size=n,maxSize=64}
    return n
  end
  assert(a==2 and b==4 and n==2-total)
  total=total+1
  inv[2][1].size=2-total
  if total==2 then inv[2][1]=nil end
  return 1
end
mods.event.pull=function(wait)
  if wait==0 then return end
  t=t+1
  if t==1 then
    assert(inv[3][1].size==62 and inv[2][1].size==2)
    inv[2][1].name="test:done"
  elseif t==2 then
    assert(total==1 and files["state.cfg"]~="idle\n")
  elseif t==3 then
    assert(total==2 and files["state.cfg"]=="idle\n")
    return "key_down","",113,16
  end
  assert(t<4)
end
assert(loadfile("altar.lua","t",env))()
assert(t==3)
print("OK")
