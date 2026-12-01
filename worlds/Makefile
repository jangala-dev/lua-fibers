SHELL := /bin/sh

# Preferred interpreter order: LuaJIT, generic Lua, versioned Lua, TexLua.
# Override explicitly with e.g. `make LUA=texlua test`.
LUA_CANDIDATES := luajit lua lua5.4 lua5.3 texlua
LUA ?= $(shell for c in $(LUA_CANDIDATES); do \
    if command -v $$c >/dev/null 2>&1; then printf '%s' $$c; break; fi; \
  done)

ifeq ($(strip $(LUA)),)
$(error No Lua interpreter found. Tried: $(LUA_CANDIDATES))
endif

.PHONY: test query closure closure-differential advance-differential construction presentation history trust adversarial work mechanical-work centre differential restricted partial nested branching laws shape check full-check bench close-bench stress live trust-bench

test:
	LUA_PATH='./src/?.lua;;' $(LUA) tests/run.lua

query:
	LUA_PATH='./src/?.lua;./src/?/init.lua;;' $(LUA) tests/query.lua

closure:
	LUA_PATH='./src/?.lua;./src/?/init.lua;;' $(LUA) tests/closure-query.lua

closure-differential:
	LUA_PATH='./src/?.lua;./src/?/init.lua;;' $(LUA) tests/closure-differential.lua

advance-differential:
	LUA_PATH='./src/?.lua;./src/?/init.lua;;' $(LUA) tests/advance-differential.lua

construction:
	LUA_PATH='./src/?.lua;./src/?/init.lua;;' $(LUA) tests/construction.lua

presentation:
	LUA_PATH='./src/?.lua;./src/?/init.lua;;' $(LUA) tests/presentation.lua

history:
	LUA_PATH='./src/?.lua;./src/?/init.lua;;' $(LUA) tests/history.lua

trust:
	LUA_PATH='./src/?.lua;./src/?/init.lua;;' $(LUA) tests/trust.lua

adversarial:
	LUA_PATH='./src/?.lua;;' $(LUA) tests/adversarial.lua

work:
	LUA_PATH='./src/?.lua;./src/?/init.lua;;' $(LUA) tests/work.lua

mechanical-work:
	LUA_PATH='./src/?.lua;./src/?/init.lua;;' $(LUA) tests/mechanical-work.lua

centre:
	LUA_PATH='./src/?.lua;./src/?/init.lua;;' $(LUA) tests/centre.lua

differential:
	LUA_PATH='./src/?.lua;./tests/laws/?.lua;;' $(LUA) tests/differential.lua
restricted:
	LUA_PATH='./src/?.lua;;' $(LUA) tests/restricted-differential.lua

partial:
	LUA_PATH='./src/?.lua;;' $(LUA) tests/partial-differential.lua

nested:
	LUA_PATH='./src/?.lua;;' $(LUA) tests/nested-differential.lua

branching:
	LUA_PATH='./src/?.lua;;' $(LUA) tests/branching-differential.lua

laws:
	@set -e; for f in tests/laws/*.lua; do \
	  case "$$f" in *support.lua|*prng.lua|*law_support.lua) continue;; esac; \
	  LUA_PATH='./src/?.lua;./src/?/init.lua;./tests/laws/?.lua;;' $(LUA) "$$f"; \
	done; echo 'PASS algebra laws 15 files'

shape:
	$(LUA) tools/check-shape.lua

check: test query closure construction presentation history trust adversarial work mechanical-work centre shape

full-check: check differential restricted partial nested branching closure-differential advance-differential laws

bench:
	LUA_PATH='./src/?.lua;;' $(LUA) bench/run.lua

close-bench:
	LUA_PATH='./src/?.lua;;' $(LUA) bench/close.lua

stress:
	LUA_PATH='./src/?.lua;;' $(LUA) bench/stress.lua

live:
	LUA_PATH='./src/?.lua;;' $(LUA) bench/live.lua 10000

.PHONY: speculation-check
speculation-check:
	@set -e; for f in $$(find speculation -name '*.lua' | sort); do \
	  printf 'speculation: %s\n' "$$f"; \
	  LUA_PATH='./src/?.lua;./?.lua;;' $(LUA) "$$f"; \
	done

trust-bench:
	LUA_PATH='./src/?.lua;./src/?/init.lua;;' $(LUA) bench/trust.lua
