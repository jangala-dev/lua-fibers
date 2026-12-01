.PHONY: test work style size bench stream-bench shared-pump-bench examples release-check

test:
	@./tools/run-lua tests/run.lua

work:
	@./tools/run-lua tests/work.lua

style:
	@./tools/run-lua tests/style.lua

size:
	@find src/fibers -type f -name '*.lua' -print | sort | xargs wc -c

bench:
	@./tools/run-lua bench/run.lua always 1000
	@./tools/run-lua bench/run.lua buffered 500
	@./tools/run-lua bench/run.lua joint 500

stream-bench:
	@./tools/run-lua bench/streams.lua 50

shared-pump-bench:
	@./tools/run-lua bench/stream_lifecycle.lua 8
	@./tools/run-lua bench/stream_lifecycle.lua 16
	@./tools/run-lua bench/stream_lifecycle.lua 32
	@./tools/run-lua bench/stream_lifecycle.lua 64

examples:
	@./tools/check-examples.sh

release-check:
	@./tools/release-check.sh
