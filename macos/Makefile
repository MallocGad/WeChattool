# WechatTools macOS - dylib 构建
# 编译防撤回 dylib 并提供注入工具

CC = clang
CFLAGS = -arch arm64 -arch x86_64 \
         -mmacosx-version-min=11.0 \
         -fmodules -fmodules-cache-path=$(BUILD_DIR)/module-cache -fobjc-arc \
         -Wall -Wextra -O2
LDFLAGS = -dynamiclib \
          -framework Foundation \
          -framework AppKit \
          -lsqlite3

SRC_DIR = src
SHARED_DIR = ../shared
BUILD_DIR = build
TARGET = $(BUILD_DIR)/WechatAntiRevoke.dylib
VIEWER = $(BUILD_DIR)/wechat-revoke-viewer
APP = $(BUILD_DIR)/WechatTools.app
APP_EXEC = $(APP)/Contents/MacOS/WechatToolsControl
PACKAGE = $(BUILD_DIR)/WechatTools-macos.zip
INSERT_DYLIB_REPO ?= https://github.com/tyilo/insert_dylib.git
INSERT_DYLIB_SRC_DIR = $(BUILD_DIR)/third_party/insert_dylib
INSERT_DYLIB_MAIN = $(INSERT_DYLIB_SRC_DIR)/insert_dylib/main.c
INSERT_DYLIB_HELPER = $(BUILD_DIR)/insert_dylib

SRCS = $(SRC_DIR)/tweak.m \
       $(SRC_DIR)/notify.m \
       $(SHARED_DIR)/db/storage.c

VIEWER_SRCS = $(SRC_DIR)/viewer.c
APP_SRCS = $(SRC_DIR)/control_app.m
APP_PLIST = Info.plist

INCLUDES = -I$(SHARED_DIR)/model -I$(SHARED_DIR)/db -I$(SRC_DIR)

.PHONY: all core clean sign viewer app package

all: $(BUILD_DIR) $(TARGET) $(VIEWER) $(APP)

core: $(BUILD_DIR) $(TARGET) $(VIEWER)

$(BUILD_DIR):
	mkdir -p $(BUILD_DIR)/module-cache

$(TARGET): $(SRCS) | $(BUILD_DIR)
	$(CC) $(CFLAGS) $(INCLUDES) $(LDFLAGS) -o $@ $^
	@echo "✅ dylib 构建完成: $@"

$(VIEWER): $(VIEWER_SRCS) | $(BUILD_DIR)
	$(CC) -arch arm64 -arch x86_64 -mmacosx-version-min=11.0 -O2 -lsqlite3 -o $@ $^
	@echo "✅ 查看器构建完成: $@"

$(INSERT_DYLIB_HELPER): | $(BUILD_DIR)
	@if [ -n "$(INSERT_DYLIB)" ]; then \
		echo "使用指定 insert_dylib: $(INSERT_DYLIB)"; \
		cp "$(INSERT_DYLIB)" $@; \
	else \
		if [ ! -f "$(INSERT_DYLIB_MAIN)" ]; then \
			mkdir -p $(BUILD_DIR)/third_party; \
			git clone --depth 1 $(INSERT_DYLIB_REPO) $(INSERT_DYLIB_SRC_DIR); \
		fi; \
		$(CC) -arch arm64 -arch x86_64 -mmacosx-version-min=11.0 \
		    -Wall -Wextra -O2 "$(INSERT_DYLIB_MAIN)" -o $@; \
	fi
	chmod +x $@
	@echo "✅ insert_dylib helper 构建完成: $@"

$(APP): $(APP_SRCS) $(APP_PLIST) $(TARGET) $(VIEWER) $(INSERT_DYLIB_HELPER) scripts/wechattools.sh | $(BUILD_DIR)
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	cp $(APP_PLIST) $(APP)/Contents/Info.plist
	$(CC) -arch arm64 -arch x86_64 -mmacosx-version-min=11.0 -fobjc-arc \
	    -framework Foundation -framework AppKit -Wall -Wextra -O2 \
	    -o $(APP_EXEC) $(APP_SRCS)
	cp scripts/wechattools.sh $(APP)/Contents/Resources/wechattools.sh
	cp $(TARGET) $(APP)/Contents/Resources/$(notdir $(TARGET))
	cp $(VIEWER) $(APP)/Contents/Resources/$(notdir $(VIEWER))
	cp $(INSERT_DYLIB_HELPER) $(APP)/Contents/Resources/insert_dylib
	chmod +x $(APP)/Contents/Resources/wechattools.sh \
	    $(APP)/Contents/Resources/$(notdir $(VIEWER)) \
	    $(APP)/Contents/Resources/insert_dylib
	codesign --force --deep --sign - $(APP)
	@echo "✅ 控制应用构建完成: $(APP)"

viewer: $(BUILD_DIR) $(VIEWER)

app: $(BUILD_DIR) $(APP)

package: all
	rm -f $(PACKAGE)
	cd $(BUILD_DIR) && ditto -c -k --keepParent WechatTools.app WechatTools-macos.zip
	@echo "✅ 下载包已生成: $(PACKAGE)"

clean:
	rm -rf $(BUILD_DIR)

sign: $(TARGET)
	codesign --force --deep --sign - $(TARGET)
	@echo "✅ 签名完成"
