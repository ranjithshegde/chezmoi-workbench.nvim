.PHONY: test format-check

test:
	NVIM_LOG_FILE=/dev/null nvim --headless --noplugin -u tests/minimal_init.lua -l tests/run.lua

format-check:
	stylua --check lua tests
