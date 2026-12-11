.PHONY: setup hygiene test sim verify verify-pack pack-astc

setup:
	./tools/hooks/install.sh

hygiene:
	python3 tools/hygiene/check_repo.py --mode tracked

test:
	swift test --package-path Packages/PortraitCore
	swift test --package-path Packages/PortraitMotion

sim:
	swift run -c release --package-path Packages/PortraitCore PortraitSimCLI --days 365 --seeds 5 --verify

verify-pack:
	python3 tools/art/validate_room_pack.py $(PACK_DIR)

verify: hygiene test sim

# Mac only: compress a room pack's orientation folders to ASTC 4x4 .ktx (needs astcenc).
pack-astc:
	./tools/art/pack_astc.sh $(PACK_DIR)/portrait $(PACK_DIR)/landscape
