package.path='src/?.lua;src/?/init.lua;'..package.path
local fibers=require('fibers')
local Perform=require('fibers.perform')
local Op=require('fibers.op')
local Channel=require('fibers.channel')
local Mailbox=require('fibers.mailbox')
local Runtime=require('fibers.runtime')
local case=arg[1]; local count=tonumber(arg[2]); arg=count
local function run()
 if case=='always' then
  fibers.run(function() local x=0 for i=1,arg do x=x+Perform(Op.always(1)) end assert(x==arg) end)
  return arg
 elseif case=='buffered' then
  fibers.run(function() local ch=Channel.new(1); local s=0 for i=1,arg do assert(Perform(ch:put_op(i))); s=s+Perform(ch:get_op()) end assert(s==arg*(arg+1)/2) end)
  return arg*2
 elseif case=='joint' then
  fibers.run(function() local ch=Channel.new(1); local s=0 for i=1,arg do local r=Perform(Op.together({ch:put_op(i),ch:get_op()})); s=s+r[2][1] end assert(s==arg*(arg+1)/2) end)
  return arg
 elseif case=='rendezvous' then
  local rt=Runtime.new(); local ch=Channel.new(0); local got=0
  rt:spawn_raw(function() for i=1,arg do assert(Perform(ch:put_op(i))) end end)
  rt:spawn_raw(function() for i=1,arg do got=got+Perform(ch:get_op()) end end)
  local n=0; while got~=arg*(arg+1)/2 do n=n+1; assert(n<arg*10+100); local st=rt:run(); assert(st.tag=='found' or st.tag=='pending') end
  return arg
 elseif case=='mailbox_block' then
  fibers.run(function() local tx,rx=Mailbox.new(1); local s=0 for i=1,arg do assert(Perform(tx:send_op(i))); s=s+Perform(rx:recv_op()) end assert(s==arg*(arg+1)/2) end)
  return arg*2
 elseif case=='mailbox_reject' then
  fibers.run(function() local tx,rx=Mailbox.new(1,{full='reject_newest'}); local rejected=0 for i=1,arg do assert(Perform(tx:send_op(i))); local ok,why=Perform(tx:send_op(-i)); if not ok then rejected=rejected+1; assert(why=='full') end; assert(Perform(rx:recv_op())==i) end assert(rejected==arg) end)
  return arg*3
 end
 error(case)
end
collectgarbage('collect')
local t=os.clock(); local ops=run(); local dt=os.clock()-t
print(case,ops,dt,ops/dt)
