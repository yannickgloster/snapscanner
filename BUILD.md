# Building ScanSnapper

Use an Apple silicon Mac with macOS 26 or later, Xcode Command Line Tools, and Homebrew in its standard location.

```sh
brew install sane-backends
./build.sh
./test.sh
open build/ScanSnapper.app
```

The build signs the app locally. The tests create synthetic pages and use a temporary Keychain item with a unique account name. No scanner is required for the tests.

## Packaging

Run the following from the project root after building the app. For redistribution, match the driver source releases to the binaries installed by Homebrew. Place the SANE and libusb upstream source archives and the corresponding Homebrew formula files in `build/Driver Sources/` before packaging.

```sh
python3 -m venv build/packaging
build/packaging/bin/pip install dmgbuild Pillow
build/packaging/bin/python tools/dmg.py
```

## Drivers and credits

The USB helper uses [SANE](https://www.sane-project.org/) and [libusb](https://libusb.info/). The app bundles their licenses, the libpng and libjpeg-turbo notices, and the Independent JPEG Group acknowledgment in Contents/Resources. The disk image contains the driver sources in a hidden folder named Driver Sources.

The experimental wireless transport is adapted from [ScanSnack](https://github.com/elte0/scansnack/tree/cf3464f6eed8c9fdb43bb3286b44e10d95c0874b) by elte0 under its [MIT license](Resources/ScanSnack-LICENSE.txt). The scanner must already be configured for wireless use. The iX500 protocol is unencrypted. Use it only on a trusted network. The app stores custom scanner passwords in macOS Keychain by scanner IP address.

The original app identifier and drafts folder remain in use so existing iX500 Scan installations retain preferences and queued pages.
