-- Stream:read(n) is bounded, not guaranteed to fill n bytes.
local M={}
function M.exactly(stream,n)
  local parts={}
  while n>0 do
    local data,err=stream:read(n)
    if not data then return nil,err end
    if data=='' then return nil,'unexpected end of stream' end
    parts[#parts+1]=data
    n=n-#data
  end
  return table.concat(parts)
end
function M.to_eof(stream)
  local parts={}
  while true do
    local data,err=stream:read(4096)
    if not data then return nil,err end
    if data=='' then return table.concat(parts) end
    parts[#parts+1]=data
  end
end
return M
