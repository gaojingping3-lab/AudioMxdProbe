THEOS_PACKAGE_SCHEME = roothide
TARGET := iphone:clang:16.5:15.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = AudioMxdProbeUI

AudioMxdProbeUI_FILES = Tweak.x
AudioMxdProbeUI_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-unused-function
AudioMxdProbeUI_FRAMEWORKS = UIKit Foundation CoreFoundation

include $(THEOS_MAKE_PATH)/tweak.mk
