export THEOS_PACKAGE_SCHEME ?= roothide

TARGET := iphone:clang:latest:15.0
ARCHS := arm64 arm64e

include $(THEOS)/makefiles/common.mk

TWEAK_NAME := KeyboardFlowSpringBoard KeyboardFlowClient

KeyboardFlowSpringBoard_FILES := SpringBoard.xm KFCommon.m
KeyboardFlowSpringBoard_CFLAGS := -fobjc-arc -I.
KeyboardFlowSpringBoard_FRAMEWORKS := UIKit QuartzCore
KeyboardFlowSpringBoard_ARCHS := arm64 arm64e

KeyboardFlowClient_FILES := Client.xm KFCommon.m
KeyboardFlowClient_CFLAGS := -fobjc-arc -I.
KeyboardFlowClient_FRAMEWORKS := UIKit QuartzCore
KeyboardFlowClient_ARCHS := arm64 arm64e

include $(THEOS)/makefiles/tweak.mk

BUNDLE_NAME := KeyboardFlowPrefs
KeyboardFlowPrefs_FILES := Prefs/KFRootListController.m
KeyboardFlowPrefs_CFLAGS := -fobjc-arc -IPrefs
KeyboardFlowPrefs_FRAMEWORKS := UIKit
KeyboardFlowPrefs_EXTRA_FRAMEWORKS := Preferences
KeyboardFlowPrefs_LDFLAGS := -F$(THEOS_PROJECT_DIR)/Prefs/stubs
KeyboardFlowPrefs_INSTALL_PATH := /Library/PreferenceBundles
KeyboardFlowPrefs_RESOURCE_DIRS := Prefs/Resources
KeyboardFlowPrefs_INFOPLIST_FILE := Prefs/Resources/Info.plist
KeyboardFlowPrefs_ARCHS := arm64 arm64e

include $(THEOS)/makefiles/bundle.mk

before-package::
	@set -euo pipefail; \
	for BIN in .theos/obj/debug/KeyboardFlowSpringBoard.dylib \
	           .theos/obj/debug/KeyboardFlowClient.dylib \
	           .theos/obj/debug/KeyboardFlowPrefs.bundle/KeyboardFlowPrefs \
	           .theos/obj/KeyboardFlowSpringBoard.dylib \
	           .theos/obj/KeyboardFlowClient.dylib \
	           .theos/obj/KeyboardFlowPrefs.bundle/KeyboardFlowPrefs; do \
	  [ -f "$$BIN" ] || continue; \
	  INFO=$$(lipo -info "$$BIN"); echo "$$INFO"; \
	  case "$$INFO" in *arm64e*) ;; *) echo "!! $$BIN 缺 arm64e 切片"; exit 1;; esac; \
	done
