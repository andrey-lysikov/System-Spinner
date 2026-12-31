# Changelog

## 7.1

- Added compound expression calculations to Spotlight
- Improved Spotlight session cleanup, asynchronous actions, and focus handling
- OSD now stays on the active screen and has a glass-style slider
- Keyboard backlight controls now require a built-in Apple display
- Fixed reminder date testing across month boundaries

## 7.0

- Spotlight panel for apps, commands, and local tools with macOS spelling correction
- Sun & Moon spinner redraws with the time of day, moon phase, and local weather
- Menu optimisation
- Bugfix

## 6.5

- Replaced CGEventTap with HID UserKeyMapping and Carbon hotkeys to avoid TCC AX_TRANSPARENCY_INDICATOR on macOS 27.3
- Fixed the DDC Get VCP Feature request so external keyboards can show and adjust brightness and volume after current levels are read
- Removed smooth scrolling and Logitech mouse-button support, becase no CGEventTap support now
- Display brightness and volume are now read directly from monitors using current/max VCP values instead of being stored in UserDefaults
- Added a new Liquid Glass-style OSD and removed the custom adjustment-step setting
- Animations now respect the system Reduce Motion setting
- Charts use the selected system accent color, falling back to built-in colors when Multicolor is selected
- Added efficiency-core temperature sensor support for M3, M4, and M6
- Draggable OSD with hover support, set-level brightness and volume changes
- New snow weather condition and effect fallback for drawn spinner styles
- Dynamic keyboard remapping: HID services are tracked as they connect and disconnect, brightness keys are only intercepted with an external display online
- macOS 27.3 full support

## 6.2
- Add settings for fine change volume and brightnes
- Hide local osd wen device is changed
- Macos 27.2 support

## 6.1

- New spinners: Football, Wheel, Sun & Moon (uses real latitude and forecast)
- Bugfixes

## 6.0

- MacOS 27 support
- You can use system accent color
- Switching between desktops using buttons 3 and 4 on Logitech mice
- Bugfixes

## 5.5.4

- Use ALT key for fine controll in OSD
- Check version ready for 2 digit versions
- You can use system accent color
- Update code classes

## 5.5.3

- Fix CGKeyCode

## 5.5.2

- Remap 3/4 button on Logi mouse for spaces change

## 5.5.1

- Re check external ip adress in time

## 5.5.0

- Scan SMC data on startup, no more fixed sensors
- Add diagnostic tool (look troubleshooting)
- Update OSD level, it not shown when video plaeyd on fullscreen
- Fix power usage for Air.

## 5.1.2

- Add an option for SmoothScroll (like MOS, but self-implemented) for other mice (non-Apple).
- Check switches for applicability now; if they are not applicable, they are neither shown nor applied.
- Exclude localhost IPv4/IPv6 addresses.
- Fix power usage for Air.

## 5.1.1

- Fix power text in Russian
- Now we can use static icons
- Use for spinner cpu and gpu

## 5.1.0

- Fix mute audio bug
- Return keyboard backlight controll with OSD
- Update OSD position when screen cursor changes
- Update key by lastVersionCheckTime

## 5.0.2

- Fix bugs

## 5.0.1

- Fix bugs
- Update pictures
- Add test
- Update actions for build

## 5.0.0

- Custom level indicators instead of the system ones: GPU load with the stats
  window open dropped from 70% to 8%
- Migrated to Swift 6 with complete concurrency checking
- New "Show external ip address" option — the external address lookup can be
  turned off
- Sensors and GPU load are polled only while the stats window is open
- Fixed OSD placement on its first appearance
- Fixed the empty process list on the first chart open
- Manual update check is no longer blocked by the scheduled one

## 4.7.0

- Fan readings restored
