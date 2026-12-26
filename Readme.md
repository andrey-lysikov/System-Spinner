<img src="Pictures/icon.ico" width="128" alt="icon">

# System Spinner

System Spinner brings system monitoring, everyday Mac controls, and quick search to your menu bar. Minimal, fast, and light.

[![Downloads](https://img.shields.io/github/downloads/andrey-lysikov/System-Spinner/total)](https://github.com/andrey-lysikov/System-Spinner/releases/latest)
[![Release](https://img.shields.io/github/v/release/andrey-lysikov/System-Spinner)](https://github.com/andrey-lysikov/System-Spinner/releases/latest)
[![Platform](https://img.shields.io/badge/platform-macOS-blue.svg?style=flat)](https://github.com/andrey-lysikov/System-Spinner/releases/latest)

This is the MacOS version, if you are looking for Windows go to [System Spinner x64](https://github.com/andrey-lysikov/System-Spinner-x64)

## Features

- Spinner speed follows the CPU and GPU load, whichever is higher
- Show the load in the status bar
- Animated and static spinners, with overlay effects
- Audio and brightness control for external monitors (over HDMI/DVI/USB-C with the standard media keys)
- Keyboard backlight control on F5/F6 (disables the light sensor when manual control is enabled)
- System-style OSD for brightness, volume, mute, and keyboard backlight
- Spotlight panel for apps, commands, and local tools with macOS spelling correction
- Top 10 CPU and memory processes in the popup and detail windows
- Network utilisation and external IP address (uses checkip.dyndns.org; external IP lookup can be disabled)
- SMC information for CPU temperature and fans (detected automatically)
- Full MacOS Liquid Glass support
- Localization (English, Arabic, Chinese, French, German, Italian, Japanese, Russian)


*WARNING: The application is not officially signed, you will need to allow it to run in "Settings" -> "Security" when you first launch it.*

## Screenshots

<p align="center">
  <img src="Pictures/main_window.jpg" height="380">
  <img src="Pictures/spin_menu.jpg" height="380">
  <img src="Pictures/main_detail_window.jpg" height="380">
</p>

## Tech
Written in Swift 6, Apple Silicon only, for MacOS 26 and newer

Thanks for language translate:
- Japanese by [@1024jp](https://github.com/1024jp)

Based on: [Menubar_runcat](https://github.com/Kyome22/menubar_runcat), [Stats](https://github.com/exelban/stats), [MonitorControl](https://github.com/MonitorControl/MonitorControl)[](https://github.com/Caldis/Mos)
