local Op={}
Op.__index=Op

local function new(k,t) t=t or {}
t.kind=k
return setmetatable(t,Op) end

local function is(x) return getmetatable(x)==Op end

local function dense(x) if type(x)~='table' then return false end
local n=#x
for k in pairs(x) do if type(k)~='number' or k<1 or k>n or k%1~=0 then return false end end
return true end

local function add(out,x,label,flatten)
  if is(x) then
    if flatten and x.kind=='choice' then for _,v in ipairs(x.items) do out[#out+1]=v end else out[#out+1]=x end
  elseif dense(x) then for _,v in ipairs(x) do add(out,v,label,flatten) end
  else error(label..' expects Ops or dense arrays of Ops',3) end
end


local function named(entries,label)
  if type(entries)~='table' then error(label..' expects a map of Ops',3) end
  local keys={}
  for key,value in pairs(entries) do
    if type(key)~='string' or not is(value) then
      error(label..' expects a map from string names to Ops',3)
    end
    keys[#keys+1]=key
  end
  table.sort(keys)
  return keys
end

local function row_value(row)
  if type(row)=='table' and row.n==1 then return row[1] end
  return row
end

local function has_wrap(x)
  if x.kind=='wrap' then return true end
  if x.kind=='map' then return has_wrap(x.p) end
  if x.kind=='and_then' or x.kind=='or_else' then return has_wrap(x.p) or has_wrap(x.q) end
  if x.kind=='choice' or x.kind=='product' then for _,v in ipairs(x.items) do if has_wrap(v) then return
    true end end end
  return false
end

function Op.always(...) return new('always',{values={n=select('#',...),...}}) end

function Op.never() return new('choice',{items={}}) end

function Op.guard(fn) assert(type(fn)=='function','guard expects a function')
return new('guard',{fn=fn}) end

function Op.choice(...) local a={}
for i=1,select('#',...) do add(a,select(i,...),'choice',true) end
if #a==1 then return a[1] end
return new('choice',{items=a}) end

function Op.named_choice(entries)
  local keys=named(entries,'named_choice')
  local branches={}
  for i,key in ipairs(keys) do
    branches[i]=entries[key]:map(function(...) return key,... end)
  end
  return Op.choice(branches)
end

function Op.prefer(...)
  local items={}
  for i=1,select('#',...) do add(items,select(i,...),'prefer',false) end
  local out=Op.never()
  for i=#items,1,-1 do out=items[i]:or_else(out) end
  return out
end

local function product(k,...) local a={}
for i=1,select('#',...) do add(a,select(i,...),k,false) end
return new('product',{mode=k,items=a}) end

function Op.each(...) return product('each',...) end

function Op.together(...) return product('together',...) end

local function named_product(entries,label,constructor)
  local keys=named(entries,label)
  local lanes={}
  for i,key in ipairs(keys) do lanes[i]=entries[key] end
  return constructor(lanes):map(function(rows)
    local out={_rows={}}
    for i,key in ipairs(keys) do
      local row=rows[i]
      out._rows[key]=row
      out[key]=row_value(row)
    end
    return out
  end)
end

function Op.named_each(entries)
  return named_product(entries,'named_each',Op.each)
end

function Op.named_together(entries)
  return named_product(entries,'named_together',Op.together)
end

function Op:map(fn) assert(type(fn)=='function','map expects a function')
if has_wrap(self) then error('map cannot be applied after wrap',2) end
return new('map',{p=self,fn=fn}) end

function Op:wrap(fn) assert(type(fn)=='function','wrap expects a function')
return new('wrap',{p=self,fn=fn}) end

function Op:and_then(q) assert(is(q),'and_then expects an Op')
if has_wrap(self) then error('and_then cannot be applied after wrap',2) end
return new('and_then',{p=self,q=q}) end

function Op:or_else(q) assert(is(q),'or_else expects an Op')
return new('or_else',{p=self,q=q}) end

function Op:label(s) assert(type(s)=='string' and s~='','label expects a non-empty string')
self.name=s
return self end

function Op._protocol(build,t) t=t or {}
t.build=build
return new('protocol',t) end
Op.is_op=is
return Op
