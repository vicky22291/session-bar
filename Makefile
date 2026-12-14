.PHONY: build test app install uninstall dump run

build:
	swift build

test:
	swift test
	scripts/test-statusline.sh

app:
	scripts/build-app.sh

install:
	scripts/install.sh

uninstall:
	scripts/uninstall.sh

# One poll printed as text, Codex usage read live.
dump: build
	.build/debug/SessionBar --dump --live

run: build
	.build/debug/SessionBar
