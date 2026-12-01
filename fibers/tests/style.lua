local function files()
  local pipe=assert(io.popen("find src/fibers -type f -name '*.lua' -print | sort",'r'))
  local out={}

  for path in pipe:lines() do
    out[#out+1]=path
  end

  assert(pipe:close())
  return out
end

local function read(path)
  local f=assert(io.open(path,'rb'))
  local text=f:read('*a')
  f:close()
  return text
end

local function long_bracket_open(text,i)
  if text:sub(i,i)~='[' then return nil end
  local j=i+1

  while text:sub(j,j)=='=' do
    j=j+1
  end

  if text:sub(j,j)=='[' then
    return j-i-1,j+1
  end
end

local function long_bracket_close(text,i,equals)
  if text:sub(i,i)~=']' then return nil end
  local j=i+1

  for _=1,equals do
    if text:sub(j,j)~='=' then return nil end
    j=j+1
  end

  if text:sub(j,j)==']' then
    return j+1
  end
end

local function statement_semicolon(text)
  local i=1
  local state='code'
  local quote
  local equals
  local line=1

  while i<=#text do
    local c=text:sub(i,i)

    if state=='code' then
      if c=="'" or c=='"' then
        state='quote'
        quote=c
        i=i+1
      elseif c=='-' and text:sub(i+1,i+1)=='-' then
        local eq,after=long_bracket_open(text,i+2)

        if eq then
          state='long_comment'
          equals=eq
          i=after
        else
          state='line_comment'
          i=i+2
        end
      elseif c=='[' then
        local eq,after=long_bracket_open(text,i)

        if eq then
          state='long_string'
          equals=eq
          i=after
        else
          i=i+1
        end
      elseif c==';' then
        return line
      else
        if c=='\n' then line=line+1 end
        i=i+1
      end
    elseif state=='quote' then
      if c=='\\' then
        i=i+2
      else
        if c==quote then state='code' end
        if c=='\n' then line=line+1 end
        i=i+1
      end
    elseif state=='line_comment' then
      if c=='\n' then
        line=line+1
        state='code'
      end
      i=i+1
    else
      local after=long_bracket_close(text,i,equals)

      if after then
        state='code'
        equals=nil
        i=after
      else
        if c=='\n' then line=line+1 end
        i=i+1
      end
    end
  end
end

local function named_function(line)
  return line:match('^%s*local%s+function%s+[%a_][%w_%.:]*%s*%(')
    or line:match('^%s*function%s+[%a_][%w_%.:]*%s*%(')
end

local failures={}

local function fail(path,line,message)
  failures[#failures+1]=string.format('%s:%d: %s',path,line,message)
end

for _,path in ipairs(files()) do
  local text=read(path)
  local semicolon_line=statement_semicolon(text)

  if semicolon_line then
    fail(path,semicolon_line,'Lua statement semicolons are not permitted')
  end

  local lines={}

  for line in (text..'\n'):gmatch('(.-)\n') do
    lines[#lines+1]=line
  end

  for i,line in ipairs(lines) do
    if #line>120 then
      fail(path,i,'line exceeds 120 characters ('..#line..')')
    end

    if named_function(line) and i>1 and lines[i-1]:match('%S') then
      fail(path,i,'function definition must be preceded by a blank line')
    end
  end
end

assert(#failures==0,'source style regressions:\n'..table.concat(failures,'\n'))
print('PASS style')
