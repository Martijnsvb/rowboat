# Rowboat - native Jellyfin client for the Apple TV 3 (A1469, software 8.4.x, jailbroken).
# Built as a BackRow appliance (.frappliance) loaded into AppleTV.app by beigelist7.

# SDK 10.3: newest SDK with armv7 slices; its .tbd stubs link with the modern ld64
# (9.3's v1 stubs crash it). Deployment target stays 8.0 - use no API newer than iOS 8.
TARGET := iphone:clang:10.3:8.0
ARCHS := armv7

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = Rowboat
Rowboat_BUNDLE_EXTENSION = frappliance
Rowboat_INSTALL_PATH = /Applications/AppleTV.app/Appliances
Rowboat_FILES = $(wildcard src/*.m) $(wildcard src/*/*.m)
Rowboat_CFLAGS = -fobjc-arc -Isrc -Isrc/BackRow -Isrc/Core -Isrc/UI -Wall -Wno-unused-function -Wno-deprecated-module-dot-map
Rowboat_FRAMEWORKS = Foundation UIKit QuartzCore CoreGraphics AVFoundation CoreMedia

include $(THEOS_MAKE_PATH)/bundle.mk
