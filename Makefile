ARCHS = arm64 arm64e
TARGET = iphone:clang:16.5:16.0
THEOS_PACKAGE_SCHEME = roothide
FINALPACKAGE = 1
INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk
TWEAK_NAME = LockWallRotation
LockWallRotation_FILES = Tweak.xm Rotation.c
LockWallRotation_CFLAGS = -fobjc-arc -Wno-unused-function
LockWallRotation_FRAMEWORKS = UIKit Foundation ImageIO
include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += settings
include $(THEOS_MAKE_PATH)/aggregate.mk
