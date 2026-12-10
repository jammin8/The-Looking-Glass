.PHONY: setup hygiene test sim verify

setup:
	./tools/hooks/install.sh

hygiene:
	python3 tools/hygiene/check_repo.py --mode tracked

test:
	swift test --package-path Packages/PortraitCore
	swift test --package-path Packages/PortraitMotion

sim:
	swift run -c release --package-path Packages/PortraitCore PortraitSimCLI --days 365 --seeds 5 --verify

verify: hygiene test sim
