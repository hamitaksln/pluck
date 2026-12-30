# Convenience targets for Pluck. `make app` builds build/Pluck.app.
BLOOD := $(shell if [ -x "$(HOME)/.blood/bin/blood" ]; then echo "$(HOME)/.blood/bin/blood"; else command -v blood 2>/dev/null || echo blood; fi)
ifeq ($(BLOOD_CC),)
ifneq ($(wildcard $(HOME)/.local/bin/blood-cc/clang),)
BLOOD_CC := $(HOME)/.local/bin/blood-cc/clang
endif
endif
ifneq ($(BLOOD_CC),)
export BLOOD_CC
endif

BIN := build/Pluck
APP := build/Pluck.app

.PHONY: check test lint build icon app dmg run preview screenshots smoke overlay-smoke real-capture capture-probe clean

check:
	$(BLOOD) check

test:
	$(BLOOD) test

lint:
	$(BLOOD) lint

build:
	mkdir -p build
	$(BLOOD) build pluck.main -o $(BIN)

# Regenerate assets/AppIcon.icns and assets/AppIcon.png from tools/gen_icon.swift
icon:
	swift tools/gen_icon.swift

app:
	./scripts/build_app.sh

# Drag-to-Applications installer disk image: dist/Pluck-<version>.dmg
dmg: app
	./scripts/package_dmg.sh

run: build
	$(BIN)

# Render synthetic overlay frames to /tmp/pluck_preview/*.png (no display needed).
preview: build
	rm -rf /tmp/pluck_preview
	PLUCK_PREVIEW_DIR=/tmp/pluck_preview $(BIN)

# Refresh the README images in docs/images from the preview frames.
screenshots: preview
	mkdir -p docs/images
	cp /tmp/pluck_preview/01_selecting.png docs/images/select.png
	cp /tmp/pluck_preview/03_editing.png docs/images/annotate.png
	cp /tmp/pluck_preview/04_palette.png docs/images/colors.png
	cp /tmp/pluck_preview/05_full_area.png docs/images/full-area.png
	cp /tmp/pluck_preview/06_text_editing.png docs/images/text.png

# Env-gated self tests.
smoke: build
	PLUCK_SMOKE=1 $(BIN)

overlay-smoke: build
	PLUCK_OVERLAY_SMOKE=1 $(BIN)

real-capture: build
	PLUCK_REAL_CAPTURE=1 $(BIN)

capture-probe: build
	PLUCK_CAPTURE_PROBE=1 $(BIN)

clean:
	rm -rf build dist
