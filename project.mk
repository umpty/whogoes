app := whogoes
binary := whogoes
COVERAGE := 80
VERSION ?= $(shell dist/bin/$(binary) --version)

.PHONY: bundle

bundle: contents := .build/bundle/$(app).app/Contents
bundle: build notices
	rm -rf .build/bundle
	mkdir -p "$(contents)/MacOS" "$(contents)/Resources" dist
	cp dist/bin/$(binary) dist/bin/$(binary)-helper "$(contents)/MacOS/"
	cp packaging/Info.plist "$(contents)/Info.plist"
	cp data/owners.xz packaging/icon.icns LICENSE NOTICES "$(contents)/Resources/"
	plutil -replace CFBundleShortVersionString -string "$(VERSION)" "$(contents)/Info.plist"
	plutil -replace CFBundleVersion -string "$(VERSION)" "$(contents)/Info.plist"
	plutil -lint "$(contents)/Info.plist"
	codesign --force --options runtime --sign - "$(contents)/MacOS/$(binary)-helper"
	codesign --force --options runtime --sign - ".build/bundle/$(app).app"
	codesign --verify --strict ".build/bundle/$(app).app"
	ln -s /Applications .build/bundle/Applications
	hdiutil create -volname "$(app)" -srcfolder .build/bundle -format ULFO -ov "dist/$(binary)-v$(VERSION)-macos-universal.dmg"
