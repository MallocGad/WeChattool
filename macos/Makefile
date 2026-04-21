# WechatTools macOS - dylib 构建
# 编译防撤回 dylib 并提供注入工具

CC = clang
CFLAGS = -arch arm64 -arch x86_64 \
         -mmacosx-version-min=11.0 \
         -fmodules -fobjc-arc \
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

SRCS = $(SRC_DIR)/tweak.m \
       $(SRC_DIR)/notify.m \
       $(SHARED_DIR)/db/storage.c

VIEWER_SRCS = $(SRC_DIR)/viewer.c

INCLUDES = -I$(SHARED_DIR)/model -I$(SHARED_DIR)/db -I$(SRC_DIR)

.PHONY: all clean sign viewer

all: $(BUILD_DIR) $(TARGET) $(VIEWER)

$(BUILD_DIR):
	mkdir -p $(BUILD_DIR)

$(TARGET): $(SRCS)
	$(CC) $(CFLAGS) $(INCLUDES) $(LDFLAGS) -o $@ $^
	@echo "✅ dylib 构建完成: $@"

$(VIEWER): $(VIEWER_SRCS)
	$(CC) -arch arm64 -arch x86_64 -mmacosx-version-min=11.0 -O2 -lsqlite3 -o $@ $^
	@echo "✅ 查看器构建完成: $@"

viewer: $(BUILD_DIR) $(VIEWER)

clean:
	rm -rf $(BUILD_DIR)

sign: $(TARGET)
	codesign --force --deep --sign - $(TARGET)
	@echo "✅ 签名完成"
