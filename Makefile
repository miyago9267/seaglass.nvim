test:
	nvim --headless -u NONE -c "luafile tests/seaglass_test.lua"

.PHONY: test
