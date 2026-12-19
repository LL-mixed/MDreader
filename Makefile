.PHONY: help install-macos

help:
	@echo "make install-macos    测试并构建 macOS Release，安装到 /Applications 后重启"

MAC_BUILD = xcodebuild -project macos/MDreader.xcodeproj -scheme MDreader \
	-destination 'platform=macOS' -derivedDataPath macos/build

install-macos:
	@mkdir -p macos/build
	@echo "▶ 生成 Xcode 工程并测试共享渲染器"
	@cd macos && xcodegen generate
	@node --test shared/render/render.test.js
	@echo "▶ 测试 macOS（日志见 macos/build/install-test.log）"
	@$(MAC_BUILD) -configuration Debug test > macos/build/install-test.log 2>&1 || \
		{ tail -n 40 macos/build/install-test.log; exit 1; }
	@echo "▶ 构建 Release（日志见 macos/build/install-release.log）"
	@$(MAC_BUILD) -configuration Release build > macos/build/install-release.log 2>&1 || \
		{ tail -n 40 macos/build/install-release.log; exit 1; }
	@xcrun swiftc -parse-as-library -D INSTALL_CLI macos/scripts/MacInstaller.swift \
		-o macos/build/install-macos
	@macos/build/install-macos
