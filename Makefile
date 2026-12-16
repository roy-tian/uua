PREFIX ?= $(HOME)/.local
BINDIR := $(PREFIX)/bin
SCRIPT := $(CURDIR)/uua

SPEED ?= 1

.PHONY: check test demo demo-svg install link uninstall

# Syntax-check the script without running it.
check:
	zsh -n $(SCRIPT)
	sh -n install.sh
	sh -n tests/install.sh
	$(SCRIPT) --version

# Unit and command-line tests against stub commands; no network or sudo.
test: check
	zsh tests/test.zsh
	zsh tests/macos.zsh
	sh tests/install.sh

# A full run with the live board, against a fake system built by
# tests/fakesys.zsh in a temporary directory: nothing real is updated.
# SPEED=0.5 halves the pauses.
demo:
	@dir="$$(mktemp -d)" && zsh tests/fakesys.zsh "$$dir" && \
	  env -i $$(zsh tests/fakesys.zsh "$$dir" env) TERM="$$TERM" LANG="$${LANG:-C.UTF-8}" \
	    FAKE_SPEED=$(SPEED) zsh $(SCRIPT) --prune; \
	  rm -rf "$$dir"

# Re-record assets/demo.svg, the README's demo: the same run, on a pty,
# through a terminal emulator, with the font embedded. uv brings the
# Python packages; the font is downloaded once into ~/.cache/uua.
demo-svg:
	uv run --script tools/demo_svg.py

# Copy into $(BINDIR), independent of this checkout. The rm first keeps
# install from writing through a symlink left by `make link`.
install:
	mkdir -p $(BINDIR)
	rm -f $(BINDIR)/uua
	install -m 755 $(SCRIPT) $(BINDIR)/uua

# Symlink instead, so edits here take effect immediately (development).
link:
	mkdir -p $(BINDIR)
	ln -sfn $(SCRIPT) $(BINDIR)/uua

uninstall:
	rm -f $(BINDIR)/uua
