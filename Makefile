THEOS_PACKAGE_SCHEME = roothide
TARGET := iphone:clang:16.5:15.0
ARCHS = arm64 arm64e
INSTALL_TARGET_PROCESSES = SpringBoard audiomxd

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = AudioMxdProbe

AudioMxdProbe_FILES = Tweak.x
AudioMxdProbe_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-unused-function
AudioMxdProbe_FRAMEWORKS = Foundation CoreFoundation
AudioMxdProbe_EXTRA_FRAMEWORKS = CydiaSubstrate

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += AudioMxdProbeUI
include $(THEOS_MAKE_PATH)/aggregate.mk
