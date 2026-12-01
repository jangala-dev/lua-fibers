local M={}
local H={}
H.__index=H

function M.new(now) return setmetatable({time=now or 0,queued={}},H) end

function H:now() return self.time end

function H:push(observation) self.queued[#self.queued+1]=observation end

function H:wait(interests)
  local wanted={}
  for _,x in ipairs(interests) do wanted[x.token]=x end
  local chosen,rest=nil,{}
  for _,x in ipairs(self.queued) do
    if not chosen and wanted[x.token] then chosen=x else rest[#rest+1]=x end
  end
  self.queued=rest
  if chosen then return chosen end
  for _,x in ipairs(interests) do if x.kind=='now' then return {token=x.token,kind='now',at=self.time} end end
  local earliest
  for _,x in ipairs(interests) do if x.kind=='timer' and (not earliest or x.at<earliest) then earliest=x.at end end
  if earliest then
    if earliest>self.time then self.time=earliest end
    for _,x in ipairs(interests) do
      if x.kind=='timer' and x.at<=self.time then return {token=x.token,kind='timer',at=self.time} end
    end
  end
  return nil
end
return M
