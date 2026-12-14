.PHONY: build test release ci-package release-validate release-verify release-publish
build:
	./scripts/build.sh
test:
	./scripts/test.sh
release:
	python3 scripts/release.py
ci-package:
	./scripts/test.sh --allow-headless
	./scripts/build.sh --universal
	./scripts/package.sh
	python3 Tests/release_test.py
release-validate:
	python3 scripts/release.py validate
release-verify: release-validate
	./scripts/verify-package.sh
release-publish: release-validate
	./scripts/publish-release.sh
